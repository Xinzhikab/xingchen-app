import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_service.dart';
import 'package:xingchen/decorations/decoration_store.dart';

/// 1×1 透明 PNG，满足头部、块表与尺寸校验。
final tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
);

String hex(List<int> bytes) => sha256.convert(bytes).toString();

/// 构造 PNG 头，宽高可自定义（只用于尺寸校验，不要求可解码）。
Uint8List fakePng(int width, int height, {bool animated = false}) {
  final out = BytesBuilder();
  void chunk(String type, List<int> data) {
    final length = ByteData(4)..setUint32(0, data.length);
    out
      ..add(length.buffer.asUint8List())
      ..add(type.codeUnits)
      ..add(data)
      ..add([0, 0, 0, 0]);
  }

  out.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  chunk('IHDR', ihdr.buffer.asUint8List());
  if (animated) chunk('acTL', List.filled(8, 0));
  chunk('IDAT', List.filled(16, 1));
  chunk('IEND', const []);
  return out.toBytes();
}

Map<String, dynamic> indexRow({
  String id = 'frame:test_ring',
  String category = 'avatarFrame',
  int price = 30,
  String? asset,
  String? sha,
  int? size,
  Map<String, dynamic>? style,
}) => {
  'id': id,
  'category': category,
  'name': '测试装扮',
  'author': '测试',
  'description': '说明',
  'price': price,
  'rarity': 'featured',
  'preview': 'previews/test.png',
  'asset': ?asset,
  'sha256': ?sha,
  'size': ?size,
  'style':
      style ??
      {
        'gradient': ['#FFB7D1', '#FF8FB8'],
        'glowColor': '#55FF8FB8',
        'textColor': '#5B1F3E',
      },
};

String indexJson(List<Map<String, dynamic>> rows) =>
    jsonEncode({'schemaVersion': 1, 'items': rows});

/// 内存版 NAS：实现装扮四个接口，并记录请求便于断言。
class FakeDecorationServer {
  FakeDecorationServer({this.stardust = 100});

  int stardust;
  bool checkedIn = false;
  int streak = 0, total = 0;
  final owned = <String>{};
  final equipped = <String, String?>{};
  final requests = <http.Request>[];
  bool offline = false;
  int? failStatus;
  String failCode = 'insufficient_stardust';

  Map<String, dynamic> get stateJson => {
    'stardust': stardust,
    'today': '2026-12-31',
    'checkedInToday': checkedIn,
    'checkInStreak': streak,
    'totalCheckIns': total,
    'nextReward': kDefaultCheckInRewards[streak % 7],
    'rewards': kDefaultCheckInRewards,
    'ownedItems': owned.toList(),
    'equipped': equipped,
  };

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    if (offline) throw const SocketException('offline');
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    if (failStatus != null) {
      return json({'success': false, 'error': failCode}, failStatus!);
    }
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    switch ('${request.method} ${request.url.path}') {
      case 'GET /xc/api/decorations/state':
        return json({'success': true, ...stateJson});
      case 'POST /xc/api/decorations/checkin':
        if (checkedIn) {
          return json({
            'success': true,
            'alreadyCheckedIn': true,
            'awarded': 0,
            ...stateJson,
          });
        }
        final reward = kDefaultCheckInRewards[streak % 7];
        stardust += reward;
        streak++;
        total++;
        checkedIn = true;
        return json({
          'success': true,
          'alreadyCheckedIn': false,
          'awarded': reward,
          ...stateJson,
        });
      case 'POST /xc/api/decorations/purchase':
        final price = body['price'] as int;
        if (stardust < price) {
          return json({
            'success': false,
            'error': 'insufficient_stardust',
          }, 400);
        }
        stardust -= price;
        owned.add(body['itemId'] as String);
        return json({'success': true, ...stateJson});
      case 'POST /xc/api/decorations/equip':
        equipped[body['category'] as String] = body['itemId'] as String?;
        return json({'success': true, ...stateJson});
    }
    return http.Response('not found', 404);
  });

  DecorationService service({String base = 'https://nas.example.org/xc/'}) =>
      DecorationService(
        baseUrlProvider: () => base,
        authHeadersProvider: () => {'Authorization': 'Bearer test-token'},
        client: client,
      );
}

/// 可控的商店：只写入测试临时目录，记录调用次数。
class FakeDecorationStore extends DecorationStore {
  final Directory root;
  FakeDecorationStore(this.root, {this.items, this.assetBytes})
    : super(
        root: root,
        indexUrl: Uri.parse('https://example.org/decorations/index.json'),
      );

  List<DecorationItem>? items;
  Uint8List? assetBytes;
  int fetchCount = 0, downloadCount = 0;
  bool failDownloads = false;
  final cached = <String, File>{};

  @override
  Future<List<DecorationItem>> fetchIndex() async {
    fetchCount++;
    final result = items;
    if (result == null) throw const SocketException('offline');
    return result;
  }

  @override
  Future<List<DecorationItem>?> readCachedIndex() async => null;

  @override
  Future<File?> cachedAsset(DecorationItem item) async => cached[item.id];

  @override
  Future<File> downloadAsset(DecorationItem item) async {
    downloadCount++;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (failDownloads) throw const SocketException('offline');
    final file = File('${root.path}/asset-$downloadCount.png');
    file.writeAsBytesSync(assetBytes ?? tinyPng);
    cached[item.id] = file;
    return file;
  }
}

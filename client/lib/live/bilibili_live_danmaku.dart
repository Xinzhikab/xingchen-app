import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;

import 'live_http.dart';
import 'live_models.dart';
import 'live_socket.dart';
export 'live_socket.dart' show LiveSocketFactory;

/// Bilibili WebSocket protocol (bilibili-API-collect, live message stream).
/// 16-byte big-endian header: size, header size, version, op, sequence.
/// Request version 2 (zlib), never advertise Brotli without a decoder.
abstract final class BilibiliFrames {
  static const _limit = 4 * 1024 * 1024;
  static const _chunkSize = 8 * 1024;

  static Uint8List packet(int op, List<int> body, {int version = 1}) {
    final bytes = Uint8List(16 + body.length);
    ByteData.sublistView(bytes)
      ..setUint32(0, bytes.length)
      ..setUint16(4, 16)
      ..setUint16(6, version)
      ..setUint32(8, op)
      ..setUint32(12, 1);
    bytes.setAll(16, body);
    return bytes;
  }

  static Uint8List auth(
    int roomId,
    String key, {
    required int uid,
    required String buvid,
  }) => packet(
    7,
    utf8.encode(
      jsonEncode({
        'uid': uid,
        'buvid': buvid,
        'roomid': roomId,
        'protover': 2,
        'platform': 'web',
        'type': 2,
        'key': key,
      }),
    ),
  );
  static Uint8List heartbeat() => packet(2, const []);

  static Iterable<LiveDanmakuMessage> decode(
    List<int> bytes, {
    void Function()? onRejected,
    void Function()? onAuthenticated,
    void Function()? onActivity,
  }) sync* {
    // Reject before copying even a non-typed list. All inner frames of this
    // WebSocket message share one output budget, including nested zlib.
    if (bytes.length > _limit) return;
    final budget = _InflateBudget(_limit);
    Iterable<LiveDanmakuMessage> parse(Uint8List data, int depth) sync* {
      final view = ByteData.sublistView(data);
      int start = 0;
      while (data.length - start >= 16) {
        final size = view.getUint32(start);
        final header = view.getUint16(start + 4);
        final version = view.getUint16(start + 6);
        final op = view.getUint32(start + 8);
        if (header < 16 || size < header || size > data.length - start) return;
        final body = Uint8List.sublistView(data, start + header, start + size);
        start += size;
        if (op == 3 && version <= 1 && body.length >= 4) {
          onActivity?.call();
          continue;
        }
        if (op != 5 && op != 8) continue;
        try {
          if (version == 2 && depth < 2) {
            if (budget.remaining <= 0) return;
            final output = _LimitedSink(budget);
            final decoder = zlib.decoder.startChunkedConversion(output);
            for (var offset = 0; offset < body.length; offset += _chunkSize) {
              final end = (offset + _chunkSize).clamp(0, body.length);
              decoder.addSlice(body, offset, end, false);
            }
            decoder.close();
            yield* parse(output.bytes.takeBytes(), depth + 1);
            if (budget.remaining < 0) return;
          } else if (version == 0 || version == 1) {
            final event = decodeObject(utf8.decode(body));
            if (op == 8) {
              if (str(event['code']) != '0') {
                onRejected?.call();
                return;
              }
              onAuthenticated?.call();
              continue;
            }
            final command = str(event['cmd']);
            if (command.isEmpty) continue;
            onActivity?.call();
            if (command.split(':').first != 'DANMU_MSG') continue;
            final info = array(event['info']);
            if (info.length < 2 || info[1] is! String || str(info[1]).isEmpty) {
              continue;
            }
            final meta = array(info[0]);
            final rgb = meta.length > 3 ? int.tryParse(str(meta[3])) : null;
            final mode = meta.length > 1 ? str(meta[1]) : '1';
            yield LiveDanmakuMessage(
              info[1] as String,
              color: 0xff000000 | ((rgb ?? 0xffffff) & 0xffffff),
              type: switch (mode) {
                '4' => LiveDanmakuType.bottom,
                '5' => LiveDanmakuType.top,
                _ => LiveDanmakuType.scroll,
              },
            );
          }
        } catch (_) {
          // Drop a corrupt payload, preserving later frames with valid bounds.
          if (budget.remaining <= 0) return;
        }
      }
    }

    yield* parse(bytes is Uint8List ? bytes : Uint8List.fromList(bytes), 0);
  }
}

class _InflateBudget {
  _InflateBudget(this.remaining);
  int remaining;
}

class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this.budget);
  final _InflateBudget budget;
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    // Throw synchronously from the output sink before retaining excess bytes.
    // This interrupts the decoder even in the middle of an input slice.
    budget.remaining -= data.length;
    if (budget.remaining < 0) throw const FormatException();
    bytes.add(data);
  }

  @override
  void close() {}
}

class BilibiliLiveDanmaku extends LiveSocket {
  BilibiliLiveDanmaku(this._http, this.roomId, {super.socketFactory});
  final LiveHttp _http;
  final String roomId;

  @override
  String get origin => 'https://live.bilibili.com';
  @override
  int get maxFrame => BilibiliFrames._limit;
  @override
  Duration get heartbeatInterval => const Duration(seconds: 30);
  @override
  List<int> heartbeat() => BilibiliFrames.heartbeat();
  @override
  Iterable<LiveDanmakuMessage> decode(List<int> data) => BilibiliFrames.decode(
    data,
    onAuthenticated: acknowledge,
    onRejected: reject,
    onActivity: activity,
  );

  @override
  Future<LiveHandshake> prepare() async {
    final id = int.tryParse(numericId(roomId));
    if (id == null) throw const LiveException(LiveError.notFound);
    final query = await _danmuQuery(_http, roomId, cancelToken);
    String local() =>
        _http.localHeaders?.call(Uri.parse(danmuInfoUrl))['Cookie'] ?? '';
    final cookie = local();
    final parts = cookie
        .split(';')
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty);
    String field(String name) =>
        parts
            .where((v) => v.startsWith('$name='))
            .firstOrNull
            ?.substring(name.length + 1) ??
        '';
    final uid = int.tryParse(field('DedeUserID')) ?? 0;
    final valid = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
    var buvid = field('buvid3');
    if (!valid.hasMatch(buvid)) {
      final spi = await _http.json(
        'https://api.bilibili.com/x/frontend/finger/spi',
        cancelToken: cancelToken,
      );
      buvid = str(object(spi['data'])['b_3']);
    }
    if (!valid.hasMatch(buvid) || local() != cookie || closed || uid < 0) {
      throw const LiveException(LiveError.verification);
    }
    final root = await _http.json(
      danmuInfoUrl,
      query: query,
      cancelToken: cancelToken,
      requestCookie: [
        ...parts.where((v) => !v.startsWith('buvid3=')),
        'buvid3=$buvid',
      ].join('; '),
    );
    if (closed || local() != cookie)
      throw const LiveException(LiveError.verification);
    final data = object(root['data']);
    final key = str(data['token']);
    final host = array(data['host_list']).whereType<Json>().where((row) {
      final name = str(row['host']).toLowerCase();
      return RegExp(
        r'^[a-z0-9.-]+\.(bilibili\.com|bilivideo\.com|chat\.bilibili\.com)$',
      ).hasMatch(name);
    }).firstOrNull;
    if (host == null || key.isEmpty) {
      throw const LiveException(LiveError.verification);
    }
    final port = int.tryParse(str(host['wss_port'])) ?? 443;
    if (port < 1 || port > 65535) throw const LiveException(LiveError.format);

    return (
      uri: Uri(
        scheme: 'wss',
        host: str(host['host']),
        port: port,
        path: '/sub',
      ),
      registration: BilibiliFrames.auth(id, key, uid: uid, buvid: buvid),
    );
  }
}

/// Public WBI request format documented by bilibili-API-collect (WBI).
/// The guest nav response (-101) still includes the rotating asset names.
/// No login cookies or persistent identifiers are read or stored.
Future<Json> _danmuQuery(LiveHttp http, String id, CancelToken cancel) async {
  final nav = decodeObject(
    await http.read(
      'https://api.bilibili.com/x/web-interface/nav',
      cancelToken: cancel,
    ),
  );
  final images = object(object(nav['data'])['wbi_img']);
  String basename(String field) =>
      str(images[field]).split('/').last.split('.').first;
  final assets = basename('img_url') + basename('sub_url');
  final query = {'id': id, 'type': '0'};
  if (assets.length != 64) return query;
  const positions = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
  ];
  final mix = positions.map((i) => assets[i]).join();
  query['wts'] = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
  final encoded = Uri(queryParameters: query).query;
  query['w_rid'] = md5.convert(utf8.encode(encoded + mix)).toString();
  return query;
}

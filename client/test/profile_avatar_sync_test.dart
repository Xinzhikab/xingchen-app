import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart'
    as expressive;
import 'package:xingchen/kazumi/pages/player/room_chat_panel.dart';
import 'package:xingchen/profile/profile_components.dart';
import 'package:xingchen/profile/profile_sheets.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/profile_store.dart';
import 'package:xingchen/profile_sync_service.dart';
import 'package:xingchen/room.dart';

const _path = '/api/avatars/01234567-1234-abcd-1234-0123456789ab.png';
final _server = Uri.parse('https://example.test:8443/admin');

class _Picker extends FilePicker {
  _Picker(this.bytes);
  final Uint8List bytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(type, FileType.image);
    expect(allowMultiple, isFalse);
    return FilePickerResult([
      PlatformFile(name: 'test.png', size: bytes.length, bytes: bytes),
    ]);
  }
}

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('test/profile-sync')) {
    signedIn.value = true;
    sessionToken = 'fixture';
  }

  @override
  String username = 'alice';
  @override
  Uri adminPage = _server;
  @override
  String get accountScope => jsonEncode([adminPage.origin, username]);
}

class _Cloud extends Fake implements ProfileSyncService {
  Future<UserProfile> Function() fetch = () async =>
      const UserProfile(synced: true);
  bool offline = false;
  final updates = <UserProfile>[];
  late final clearing = Completer<UserProfile>();
  late final uploading = Completer<UserProfile>();

  @override
  Future<UserProfile> uploadAvatar(Uint8List bytes, String contentType) =>
      uploading.future;

  @override
  Future<UserProfile> fetchProfile() => fetch();

  @override
  Future<UserProfile> updateProfile(UserProfile profile) async {
    updates.add(profile);
    if (offline) throw const SocketException('offline');
    return UserProfile.fromJson({
      ...profile.toJson(),
      'synced': true,
      'pendingFields': [],
    });
  }

  @override
  Future<UserProfile> clearAvatar() => clearing.future;
}

class _Headers extends Fake implements HttpHeaders {
  bool authenticated = false;
  @override
  set contentType(ContentType? value) => expect(value, ContentType.json);
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    authenticated =
        name == HttpHeaders.authorizationHeader && value == 'Bearer fixture';
  }
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.data);
  @override
  final int statusCode;
  final List<int> data;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(data).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.method, this.uri, this.response);
  @override
  final String method;
  @override
  final Uri uri;
  final _Response response;
  final bytes = <int>[];
  Map get body => jsonDecode(utf8.decode(bytes)) as Map;
  @override
  final _Headers headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async => response;
}

class _AvatarHttp extends HttpOverrides {
  _AvatarHttp(this.client);
  final _Client client;
  @override
  HttpClient createHttpClient(SecurityContext? context) => client;
}

class _Client extends Fake implements HttpClient {
  final requests = <_Request>[];
  int status = 200;
  String username = 'alice';
  @override
  set connectionTimeout(Duration? value) {}
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final data = utf8.encode(
      jsonEncode({
        'success': true,
        if (method == 'POST') 'avatarUrl': _path,
        'profile': {
          'username': username,
          'nickname': '小月',
          'bio': '看电影',
          'status': 'away',
          'avatarPalette': 2,
          'avatarGlyph': 3,
          'avatarUrl': method == 'PATCH' ? null : _path,
          'updatedAt': '2026-12-31T00:00:00Z',
        },
      }),
    );
    final request = _Request(method, url, _Response(status, data));
    requests.add(request);
    return request;
  }
}

Widget _page(_Auth auth, _Cloud cloud) => MaterialApp(
  home: Scaffold(
    body: ProfilePage(
      auth: auth,
      syncService: cloud,
      room: null,
      join: () {},
      activity: (_) {},
    ),
  ),
);

Future<void> _edit(WidgetTester tester) async {
  await tester.tap(find.byTooltip('编辑资料'));
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  final save = find.text('保存资料');
await tester.pumpAndSettle();
  await tester.ensureVisible(save);
  await tester.pumpAndSettle();
  await tester.tap(save);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Auth auth;
  late _Cloud cloud;
  late LocalProfileRepository repository;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    cloud = _Cloud();
    repository = LocalProfileRepository(auth: auth);
  });

  test('头像只接受当前 HTTPS 源上的规范路径', () {
    for (final ext in ['png', 'jpg', 'webp']) {
      final path = _path.replaceFirst('png', ext);
      final url = _server.resolve(path);
      expect(resolveAvatarUrl(path, _server), url);
      expect(resolveAvatarUrl(url.toString(), _server), url);
    }
    for (final invalid in [
      null,
      123,
      '//other.test$_path',
      'https://example.test$_path',
      'https://other.test$_path',
      'https://user@example.test:8443$_path',
      '$_path?x=1',
      '$_path#x',
      '/api/avatars/x.png',
      '/..$_path',
      '$_path.exe',
      _path.replaceFirst('png', 'gif'),
    ]) {
      expect(resolveAvatarUrl(invalid, _server), isNull);
    }
    expect(resolveAvatarUrl(_path, Uri.http('example.test')), isNull);
    expect(resolveAvatarUrl(_path, null), isNull);
  });

  test('资料协议映射、鉴权、清空头像、拒绝重定向与错误账号', () async {
    final http = _Client();
    final service = ProfileSyncService(auth: auth);
    await HttpOverrides.runZoned(() async {
      final profile = await service.fetchProfile();
      expect(profile.displayName, '小月');
      expect(profile.statusTag, ProfileStatus.away);
      expect(profile.synced, isTrue);
      expect(profile.updatedAt?.isUtc, isTrue);
      expect(profile.avatarUrl, _path);
      expect(await service.updateProfile(profile), same(profile));
      await service.updateProfile(
        const UserProfile(
          displayName: '新昵称',
          pendingFields: {'displayName', 'bio'},
        ),
      );
      final bytes = Uint8List.fromList([1, 2, 3]);
      await service.uploadAvatar(bytes, 'image/webp');
      expect((await service.clearAvatar()).avatarUrl, isNull);
      expect(http.requests.map((r) => r.method), [
        'GET',
        'PATCH',
        'POST',
        'PATCH',
      ]);
      expect(http.requests.map((r) => r.uri.path), [
        '/api/profile',
        '/api/profile',
        '/api/profile/avatar',
        '/api/profile',
      ]);
      expect(
        http.requests.every(
          (r) =>
              r.uri.origin == _server.origin &&
              !r.followRedirects &&
              r.headers.authenticated,
        ),
        isTrue,
      );
      expect(http.requests[1].body, {'nickname': '新昵称', 'bio': ''});
      expect(http.requests[2].body, {
        'contentType': 'image/webp',
        'dataBase64': base64Encode(bytes),
      });
      expect(http.requests.last.body, {'avatarUrl': null});
      await expectLater(
        service.uploadAvatar(Uint8List(262145), 'image/png'),
        throwsFormatException,
      );
      await expectLater(
        service.uploadAvatar(bytes, 'image/gif'),
        throwsFormatException,
      );
      expect(http.requests, hasLength(4));
      http.username = 'bob';
      await expectLater(service.fetchProfile(), throwsFormatException);
      http.status = 302;
      await expectLater(service.fetchProfile(), throwsA(isA<HttpException>()));
      await expectLater(
        downloadAvatar(_server.resolve(_path), _server),
        throwsA(isA<HttpException>()),
      );
      expect(http.requests.last.headers.authenticated, isFalse);
      expect(http.requests.last.followRedirects, isFalse);
      auth.adminPage = Uri.http('example.test');
      await expectLater(service.fetchProfile(), throwsStateError);
      expect(http.requests, hasLength(7));
    }, createHttpClient: (_) => http);
  });

  test('超长边和超总像素图片在解码首帧前被拒绝', () async {
    List<int> uint32(int value) =>
        (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
    List<int> chunk(String tag, List<int> data) {
      final payload = [...ascii.encode(tag), ...data];
      var crc = 0xffffffff;
      for (final byte in payload) {
        crc ^= byte;
        for (var bit = 0; bit < 8; bit++) {
          crc = (crc >> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb88320);
        }
      }
      return [...uint32(data.length), ...payload, ...uint32(crc ^ 0xffffffff)];
    }

    for (final (width, height) in [(8193, 1), (5001, 5000)]) {
      final png = Uint8List.fromList([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        ...chunk('IHDR', [...uint32(width), ...uint32(height), 8, 0, 0, 0, 0]),
        ...chunk('IDAT', zlib.encode([0, 0])),
        ...chunk('IEND', []),
      ]);
      await expectLater(
        prepareAvatar(png),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Avatar dimensions are too large',
          ),
        ),
      );
    }
  });

  test('超过 5 MB 的横图裁为居中方形 PNG，输出不超过 256 KB', () async {
    const w = 2048, h = 1024;
    final random = Random(4);
    final pixels = Uint8List(w * h * 4);
    for (var i = 0; i < pixels.length; i += 4) {
      pixels[i] = random.nextInt(256);
      pixels[i + 1] = random.nextInt(256);
      pixels[i + 2] = random.nextInt(256);
      pixels[i + 3] = 255;
    }
    final frame = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      frame.complete,
    );
    final image = await frame.future;
    final raw = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    expect(raw!.lengthInBytes, greaterThan(5 * 1024 * 1024));
    FilePicker.platform = _Picker(Uint8List.sublistView(raw));
    final png = (await pickAvatar())!;
    expect(png.length, lessThanOrEqualTo(256 * 1024));
    expect(png.take(4), [137, 80, 78, 71]);
    final codec = await ui.instantiateImageCodec(png);
    final avatar = (await codec.getNextFrame()).image;
    expect((avatar.width, avatar.height), (192, 192));
    avatar.dispose();
    codec.dispose();
  });

  testWidgets('首屏显示缓存，切号及登出后丢弃延迟回包', (t) async {
    final old = auth.accountScope;
    await repository.save(
      old,
      const UserProfile(displayName: '缓存甲', synced: true),
    );
    final first = Completer<UserProfile>();
    cloud.fetch = () => first.future;
    await t.pumpWidget(_page(auth, cloud));
    expect(find.text('缓存甲'), findsOneWidget);
    await t.pumpAndSettle();
    cloud.fetch = () async =>
        const UserProfile(displayName: '云端乙', synced: true);
    auth.username = 'bob';
    auth.recovering.value = true;
    first.complete(const UserProfile(displayName: '迟到甲', synced: true));
    await t.pumpAndSettle();
    expect(find.text('云端乙'), findsOneWidget);
    expect(find.text('迟到甲'), findsNothing);
    expect((await repository.load(old))?.displayName, '缓存甲');
    expect((await repository.load(auth.accountScope))?.displayName, '云端乙');
    auth.signedIn.value = false;
    await t.pumpAndSettle();
    expect(find.text('云端乙'), findsNothing);
  });

  testWidgets('离线保存后重进重试，仅覆盖改动字段，保留其他设备的新签名', (t) async {
    cloud.offline = true;
    cloud.fetch = () async =>
        const UserProfile(displayName: '原昵称', bio: '原签名', synced: true);
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    await _edit(t);
    expect(find.text('从相册选择头像'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '新昵称');
    await _save(t);
    expect(find.byTooltip('本机已保存 · 稍后同步'), findsOneWidget);
    expect((await repository.load(auth.accountScope))?.pendingFields, {
      'displayName',
    });
    await t.pumpWidget(const SizedBox());
    cloud.offline = false;
    cloud.fetch = () async =>
        const UserProfile(displayName: '原昵称', bio: '新签名', synced: true);
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    expect(find.text('新昵称'), findsOneWidget);
    expect(find.text('新签名'), findsOneWidget);
    expect(find.byTooltip('已云端同步'), findsOneWidget);
    expect(cloud.updates.last.bio, '新签名');
    expect((await repository.load(auth.accountScope))?.pendingFields, isEmpty);
  });

  testWidgets('重连时 PATCH 再次失败，保留新云端字段和待提交本机修改', (t) async {
    await repository.save(
      auth.accountScope,
      const UserProfile(
        displayName: '本机昵称',
        bio: '旧签名',
        pendingFields: {'displayName'},
      ),
    );
    cloud.offline = true;
    cloud.fetch = () async =>
        const UserProfile(displayName: '云端昵称', bio: '新签名', synced: true);
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    expect(find.text('本机昵称'), findsOneWidget);
    expect(find.text('新签名'), findsOneWidget);
    expect(find.byTooltip('本机已保存 · 稍后同步'), findsOneWidget);
    expect((await repository.load(auth.accountScope))?.bio, '新签名');
    cloud.offline = false;
    auth.recovering.value = true;
    auth.recovering.value = false;
    await t.pumpAndSettle();
    expect(find.byTooltip('已云端同步'), findsOneWidget);
    expect(cloud.updates.length, 2);
  });

  testWidgets('上传期间切号，旧照片不出现在新账号或新缓存', (t) async {
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    await _edit(t);
    final editor = t.widget<ProfileEditor>(find.byType(ProfileEditor));
    final upload = editor.onAvatar(Uint8List(8));
    await t.pump();
    auth.username = 'bob';
    auth.recovering.value = true;
    final result = expectLater(upload, throwsStateError);
    cloud.uploading.complete(const UserProfile(avatarUrl: _path, synced: true));
    await t.pumpAndSettle();
    await result;
    expect(find.byType(ProfileEditor), findsNothing);
    expect(t.widget<UserAvatar>(find.byType(UserAvatar)).avatarUrl, isNull);
    expect((await repository.load(auth.accountScope))?.avatarUrl, isNull);
  });

  testWidgets('上传与清除只存头像字段，保留旧版本机昵称、签名与状态', (t) async {
    await repository.save(
      auth.accountScope,
      const UserProfile(
        displayName: '本机昵称',
        bio: '本机签名',
        statusTag: ProfileStatus.watching,
      ),
    );
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    await _edit(t);
    final editor = t.widget<ProfileEditor>(find.byType(ProfileEditor));
    final timestamp = DateTime.utc(2026, 12, 31);
    for (final upload in [true, false]) {
      final result = editor.onAvatar(upload ? Uint8List(8) : null);
      final remote = UserProfile(
        displayName: '云端昵称',
        bio: '云端签名',
        statusTag: ProfileStatus.away,
        avatarUrl: upload ? _path : null,
        avatarPalette: upload ? 2 : 4,
        avatarGlyph: upload ? 3 : 5,
        updatedAt: timestamp,
        synced: true,
      );
      (upload ? cloud.uploading : cloud.clearing).complete(remote);
      await t.pumpAndSettle();
      expect(await result, remote.avatarUrl);
      final local = (await repository.load(auth.accountScope))!;
      expect(
        (local.displayName, local.bio, local.statusTag),
        ('本机昵称', '本机签名', ProfileStatus.watching),
      );
      expect(
        (
          local.avatarUrl,
          local.avatarPalette,
          local.avatarGlyph,
          local.updatedAt,
        ),
        (remote.avatarUrl, remote.avatarPalette, remote.avatarGlyph, timestamp),
      );
      expect(local.synced, isFalse);
      expect(local.pendingFields, isEmpty);
    }
    expect(cloud.updates, isEmpty);
    cloud.fetch = () async => UserProfile(
      avatarPalette: 4,
      avatarGlyph: 5,
      updatedAt: timestamp,
      synced: true,
    );
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    expect(find.text('本机昵称'), findsOneWidget);
    expect(find.text('本机签名'), findsOneWidget);
    expect(find.text('一起看片中'), findsOneWidget);
  });

  testWidgets('旧 GET 晚于保存返回时不覆盖新资料', (t) async {
    final fetch = Completer<UserProfile>();
    cloud.fetch = () => fetch.future;
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    await _edit(t);
    await t.enterText(find.byType(TextField).first, '新昵称');
    await _save(t);
    fetch.complete(const UserProfile(displayName: '旧昵称', synced: true));
    await t.pumpAndSettle();
    expect(find.text('新昵称'), findsOneWidget);
    expect(find.byTooltip('已云端同步'), findsOneWidget);
    expect((await repository.load(auth.accountScope))?.displayName, '新昵称');
  });

  testWidgets('设置与个人卡复用同一张缓存头像，替换图片时按新地址刷新', (t) async {
    final http = _Client();
    final previous = HttpOverrides.current;
    HttpOverrides.global = _AvatarHttp(http);
    addTearDown(() => HttpOverrides.global = previous);
    final next = _path.replaceFirst('01234567-', '11234567-');
    final cache = PaintingBinding.instance.imageCache;
    for (final path in [_path, next]) {
      final key = _server.resolve(path);
      cache.evict(key);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final image = recorder.endRecording().toImageSync(2, 2);
      cache.putIfAbsent(
        key,
        () =>
            OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
      );
      addTearDown(() => cache.evict(key));
    }
    cloud.fetch = () async =>
        const UserProfile(displayName: '月光', avatarUrl: _path, synced: true);
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey(_server.resolve(_path))), findsOneWidget);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey(_server.resolve(_path))), findsOneWidget);
    await repository.save(
      auth.accountScope,
      UserProfile(displayName: '星光', avatarUrl: next),
    );
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey(_server.resolve(next))), findsOneWidget);
    expect(find.text('星光'), findsOneWidget);
    expect(
      http.requests.where(
        (request) => request.uri.path.startsWith('/api/avatars/'),
      ),
      isEmpty,
    );
  });

  testWidgets('头像 401 后重进同一 URL 重新请求，换头像使用新 URL', (t) async {
    final http = _Client()..status = 401;
    final next = _path.replaceFirst('01234567-', '11234567-');
    Widget avatar(String path) => MaterialApp(
      home: Scaffold(
        body: UserAvatar(
          displayName: '青山',
          serverOrigin: _server,
          avatarUrl: path,
        ),
      ),
    );
    final previous = HttpOverrides.current;
    HttpOverrides.global = _AvatarHttp(http);
    addTearDown(() => HttpOverrides.global = previous);
    PaintingBinding.instance.imageCache.evict(_server.resolve(_path));
    await t.pumpWidget(avatar(_path));
    await t.pump();
    expect(find.byType(ProfileAvatar), findsOneWidget);
    expect(http.requests, hasLength(1));
    expect(
      PaintingBinding.instance.imageCache.containsKey(_server.resolve(_path)),
      isFalse,
    );
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(avatar(_path));
    await t.pump();
    await t.pumpWidget(avatar(next));
    await t.pump();
    expect(http.requests.map((r) => r.uri.path), [_path, _path, next]);
    expect(find.byKey(ValueKey(_server.resolve(next))), findsOneWidget);
  });

  testWidgets('图片加载失败保留首字，恢复预设时保留未提交的昵称', (t) async {
    cloud.fetch = () async =>
        const UserProfile(displayName: '青山', avatarUrl: _path, synced: true);
    await t.pumpWidget(_page(auth, cloud));
    await t.pumpAndSettle();
    expect(find.text('青'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _edit(t);
    final presets = find.text('预设头像样式');
    expect(find.text('头像配色'), findsNothing);
    await t.ensureVisible(presets);
    await t.pumpAndSettle();
    await t.tap(presets);
    await t.pumpAndSettle();
    expect(find.byTooltip('月亮头像'), findsOneWidget);
    await t.tap(presets);
    await t.pumpAndSettle();
    expect(find.byTooltip('月亮头像'), findsNothing);
    await t.enterText(find.byType(TextField).first, '春水');
    final reset = find.text('恢复预设');
    await t.ensureVisible(reset);
    await t.pumpAndSettle();
    await t.tap(reset);
    await t.pump();
    expect(find.text('正在恢复…'), findsOneWidget);
    expect(find.byType(expressive.LoadingIndicator), findsOneWidget);
    cloud.clearing.complete(const UserProfile(displayName: '青山', synced: true));
    await t.pumpAndSettle();
    expect(reset, findsNothing);
    expect(presets, findsNothing);
    expect(find.text('头像配色'), findsOneWidget);
    expect(
      t.widget<ProfileEditor>(find.byType(ProfileEditor)).username,
      'alice',
    );
    await _save(t);
    expect(cloud.updates.last.displayName, '春水');
    expect((await repository.load(auth.accountScope))?.avatarUrl, isNull);
  });

  testWidgets('聊天双方头像优先消息，老消息按用户名匹配成员，非法索引回退首字', (t) async {
    final room = Room.parse({
      'id': 'R1',
      'members': [
        {
          'username': 'bob',
          'nickname': '房主',
          'avatarUrl': _path,
          'avatarGlyph': 3,
          'avatarPalette': 4,
        },
        {'username': 'alice', 'nickname': '成员', 'avatarGlyph': 6},
      ],
    })!;
    auth.danmaku.value = [
      for (final sender in ['alice', 'bob', '旧用户'])
        {
          'roomId': 'R1',
          'destination': 'chat',
          'from': sender,
          'text': '消息',
          if (sender == 'alice') ...{
            'nickname': '消息昵称',
            'avatarGlyph': 1,
            'avatarPalette': 7,
          },
          if (sender == '旧用户') ...{'avatarGlyph': -2, 'avatarPalette': 99},
        },
      {
        'roomId': 'R1',
        'destination': 'video',
        'username': 'alice',
        'text': '视频弹幕',
      },
    ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: RoomChatPanel(room: room, auth: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final avatars = {
      for (final a in t.widgetList<UserAvatar>(find.byType(UserAvatar)))
        a.displayName: a,
    };
    expect(avatars, hasLength(3));
    expect(avatars['房主']?.avatarUrl, _path);
    expect(avatars['房主']?.palette, 4);
    expect(avatars['消息昵称']?.glyph, 1);
    expect(avatars['消息昵称']?.palette, 7);
    expect(find.text('旧'), findsOneWidget);
    expect(find.text('视频弹幕'), findsNothing);
    expect(t.takeException(), isNull);
  });
}

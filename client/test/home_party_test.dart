import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/bilibili/bili_auth.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_watch_page.dart';
import 'package:xingchen/live/live_hub_page.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/party_covers.dart';
import 'package:xingchen/providers.dart' show openPartyPicker;
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

import 'bilibili_watch_test.dart' show MockHttp;

class _CoverAuth extends BiliAuth {
  _CoverAuth(this.transport);
  final MockHttp transport;
  @override
  BiliService service({HttpClientAdapter? adapter}) =>
      super.service(adapter: transport);
}

class _Auth extends AuthService {
  _Auth(this.owner, {BiliAuth? biliAuth})
    : super.forTest(const MethodChannel('test/home'), biliAuth: biliAuth) {
    room.value = Room.parse({'id': 'R', 'ownerUsername': 'one'});
    signedIn.value = true;
  }
  final bool owner;
  @override
  String get accountScope => 'local';
  @override
  String cacheScope(Room expected) => 'scope';
  @override
  bool canControl(Room r) => owner;
  @override
  bool get canManageDrive => owner;
  @override
  bool get isDriveOwner => owner;

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    if (event == 'play-remote') room.value = _room(fields['quarkPath']);
    return {};
  }
}

Room _room(String path) => Room.parse({
  'id': 'R',
  'playback': {
    'fileId': 'remote:$path',
    'remote': {'quarkPath': path, 'name': '一起看'},
  },
})!;

Widget _home(Room? room, {bool preview = false, AuthService? auth}) =>
    MaterialApp(
      home: Scaffold(
        body: RoomHomePage(
          room: room,
          watchAuth: auth,
          previewLive: preview,
          isAuthenticated: true,
          onJoinRoom: () {},
          onCardTap: () {},
          onLogin: () {},
        ),
      ),
    );

void main() {
  final first = _room('bili://BV1xx411c7mD/12/1');
  final second = _room('bili://BV1xx411c7mD/13/2');
  final live = _room('live://huya/33');
  const url = 'https://i0.hdslb.com/bfs/archive/a.jpg';
  const stream = 'https://live-cover.msstatic.com/cover.jpg';
  const vault = MethodChannel('xingchen/bili');
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PartyCovers.shared.clear();
  });
  test('只缓存公开 HTTPS 图片路径，移除参数并拒绝伪造域名、凭据和非图片', () {
    expect(publicCover('http://i0.hdslb.com/bfs/archive/a.jpg?sign=temp'), url);
    expect(publicCover('$stream?x=1#abcd'), stream);
    const dy = 'https://rpic.douyucdn.cn/asrpic/1/1_src_2.avif/dy4';
    expect(publicCover(dy), dy);
    for (final other in [
      'https://i0.hdslb.com.bad.test/a.jpg',
      'https://user@i0.hdslb.com/a.jpg',
      'https://localhost/a.jpg',
      'https://i0.hdslb.com/a.m3u8',
      'http://127.0.0.1/a.png',
      'data:image/png,a',
    ]) {
      expect(publicCover(other), isEmpty);
    }
  });
  test('房客恢复与分 P 共享一次详情请求，迟到结果不会覆盖预写或跨房复活', () async {
    var reads = 0;
    final pending = Completer<String>();
    final cache = PartyCovers(
      load: (_) {
        reads++;
        return pending.future;
      },
    );
    final watch = cache.watch(first.party!);
    expect(cache.watch(second.party!), same(watch));
    expect(cache.watch(first.party!), same(watch));
    expect(reads, 1);
    pending.complete(url);
    await Future<void>.delayed(Duration.zero);
    expect(watch.value, url);
    cache.clear();
    final stale = cache.watch(first.party!);
    cache.clear();
    cache.seed(live.party!, ['', stream]);
    await Future<void>.delayed(Duration.zero);
    expect(stale.value, isEmpty);
    expect(cache.watch(live.party!).value, stream);
    expect(reads, 2);
  });
  testWidgets('房卡首帧显示 B 站视频封面与公开头，多 P 复用，直播切换和离房不串图', (t) async {
    PartyCovers.shared.seed(first.party!, [
      'http://i0.hdslb.com/bfs/archive/a.jpg?x=1',
    ]);
    PartyCovers.shared.seed(live.party!, ['', stream]);
    final image = find.byWidgetPredicate(
      (w) => w is Image && w.image is NetworkImage,
    );
    for (final r in [first, second, live]) {
      await t.pumpWidget(_home(r));
      final widget = t.widget<Image>(image);
      expect(widget.fit, BoxFit.cover);
      final provider = widget.image as NetworkImage;
      expect(provider.url, r == live ? stream : url);
      expect(
        provider.headers,
        r == live
            ? null
            : const {
                'Referer': 'https://www.bilibili.com/',
                'User-Agent': biliUserAgent,
              },
      );
    }
    await t.pumpWidget(_home(null));
    await t.pumpAndSettle();
    expect(image, findsNothing);
  });
  testWidgets('首页懒加载通过本机 B 站服务取详情，图片只带公开头', (t) async {
    final http = MockHttp()..cover = '$url?signature=discard';
    final bili = _CoverAuth(http);
    final auth = _Auth(true, biliAuth: bili);
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      vault,
      (call) async => call.method == 'read'
          ? jsonEncode({
              'scope': 'local',
              'nickname': '本机用户',
              'values': {'SESSDATA': 'fixture-login'},
            })
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(vault, null));
    await bili.bind('local');
    expect(bili.isLoggedIn, isTrue);
    await t.pumpWidget(_home(first, auth: auth));
    await t.pumpAndSettle();
    expect(http.requests.map((r) => r.uri.path), [
      '/x/frontend/finger/spi',
      '/x/web-interface/view',
    ]);
    expect(http.requests.first.headers['Cookie'], isNull);
    expect(
      http.requests.last.headers['Cookie'],
      'SESSDATA=fixture-login; buvid3=guest-three; buvid4=guest-four',
    );
    final image =
        t
                .widget<Image>(
                  find.byWidgetPredicate(
                    (w) => w is Image && w.image is NetworkImage,
                  ),
                )
                .image
            as NetworkImage;
    expect(image.url, url);
    expect(image.headers!.keys, unorderedEquals(['Referer', 'User-Agent']));
  });

  for (final switchAccount in [false, true]) {
    testWidgets('选片确认在同账号切线后有效，退登再登录后失效 (退登=$switchAccount)', (t) async {
      final auth = _Auth(true);
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(vault, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(vault, null));
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('入口'))));
      var opened = false;
      final picking = openPartyPicker(
        t.element(find.text('入口')),
        auth.room.value!,
        () => opened = true,
        live: false,
        serviceOverride: auth,
      );
      await t.pumpAndSettle();
      RemoteDiagnostics.clearSessionLogs();
      if (switchAccount) auth.biliAuth.detach();
      await auth.biliAuth.bind(auth.accountScope);
      final payload = first.party!.video!;
      t
          .widget<BiliWatchPage>(find.byType(BiliWatchPage))
          .onSelectVideo(
            BiliSelectionResult(
              payload: payload,
              source: BiliPlaySource(
                bvid: payload.bvid,
                quality: 80,
                label: '高清',
                codec: 'avc',
                videoUrl: 'https://media.test/video',
              ),
            ),
          );
      await t.pumpAndSettle();
      await picking;
      expect(opened, !switchAccount);
      expect(auth.partyChoice == null, switchAccount);
    });
  }

  testWidgets('首页直播直达广场，预览和未加入仍展示原提示', (t) async {
    final auth = _Auth(true);
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(vault, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(vault, null));
    for (final preview in [false, true]) {
      await t.pumpWidget(_home(null, preview: preview));
      await t.tap(find.text('直播'));
      await t.pumpAndSettle();
      final msg = find.text(preview ? 'IPTV 示例频道' : '加入房间后可查看直播频道');
      expect(msg, findsOneWidget);
      Navigator.pop(t.element(msg));
      await t.pumpAndSettle();
    }
    await t.pumpWidget(_home(auth.room.value, auth: auth));
    await t.tap(find.text('直播'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(LiveHubPage), findsOneWidget);
    expect(find.text('SimpleLive 直播广场'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 12));
  });
  for (final owner in [false, true]) {
    testWidgets('片源列表实时监听本机绑定，成员可管理但无法提交选片 (网盘管理=$owner)', (t) async {
      final auth = _Auth(owner);
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        vault,
        (call) async => call.method == 'read'
            ? jsonEncode({
                'scope': 'local',
                'nickname': '星光',
                'values': {'SESSDATA': 'fixture'},
              })
            : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(vault, null));
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourceTab(
              library: false,
              preview: null,
              service: auth,
              room: auth.room.value,
              openRoom: () {},
              openLibrary: () {},
              openSources: () {},
            ),
          ),
        ),
      );
      expect(find.text('本机保存 · 扫码解锁原画 · 链接解析观看'), findsOneWidget);
      expect(find.text('未登录'), findsNWidgets(2));
      await auth.biliAuth.bind(auth.accountScope);
      await t.pump();
      expect(find.text('本机保存 · 星光 · 链接解析观看'), findsOneWidget);
      expect(find.text('已绑定'), findsOneWidget);
      expect(find.text('未登录'), findsOneWidget);
      final badge = find.byIcon(Icons.smart_display_rounded);
      expect(
        t.getSize(
          find.ancestor(of: badge, matching: find.byType(Container)).first,
        ),
        const Size(48, 48),
      );
      await t.tap(find.text('哔哩哔哩'));
      await t.pumpAndSettle();
      expect(
        t.widget<BiliWatchPage>(find.byType(BiliWatchPage)).canSelect,
        owner,
      );
      expect(
        find.textContaining('房间选片由房主发起'),
        owner ? findsNothing : findsOneWidget,
      );
      expect(find.text('关键词、视频链接或 BV/av 号'), findsOneWidget);
      await t.tap(find.text('退出 B站登录'));
      await t.pumpAndSettle();
      expect(find.text('扫码登录解锁原画'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('未登录'), findsNWidgets(2));
    });
  }
}

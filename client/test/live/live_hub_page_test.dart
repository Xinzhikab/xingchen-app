import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/live/live_hub_page.dart';
import 'package:xingchen/live/live_link_parser.dart';
import 'package:xingchen/live/live_site.dart';

class _Site extends LiveSite {
  _Site(this.platform);
  @override
  final LivePlatform platform;

  final words = <String>[];
  final details = <String>[];

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async => const LiveRoomPage([], hasMore: false);

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) {
    words.add(keyword);
    return getRecommendRooms();
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    details.add(roomId);
    return LiveRoomDetail(
      platform: platform,
      roomId: roomId == 'Stars' ? '660000' : roomId,
      isLive: true,
      title: '${platform.label}房间$roomId',
      anchor: '主播',
      sources: {
        const LivePlayQuality('1', '高清'): LivePlayUrl([
          'https://media.test/a.flv',
        ], {}),
      },
    );
  }
}

void main() {
  late List<_Site> sites;
  late List<LivePlaybackRequest> played;

  Future<void> show(
    WidgetTester t, {
    Future<String?> Function(Uri)? redirect,
  }) async {
    sites = LivePlatform.values.map(_Site.new).toList();
    played = [];
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        home: LiveHubPage(
          registry: LiveSiteRegistry(sites),
          onPlayLive: played.add,
          linkParser: LiveLinkParser(
            redirect: redirect ?? (_) => fail('不应请求短链'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> submit(WidgetTester t, String text, {bool tap = false}) async {
    await t.enterText(find.byType(TextField), text);
    if (tap) {
      await t.tap(find.byTooltip('搜索'));
    } else {
      await t.testTextInput.receiveAction(TextInputAction.search);
    }
    await t.pump();
  }

  for (final (text, platform, id) in [
    (
      '分享 https://live.bilibili.com/blanc/123?from=app',
      LivePlatform.bilibili,
      '123',
    ),
    ('虎牙 https://m.huya.com/Stars', LivePlatform.huya, 'Stars'),
    ('https://www.douyu.com/topic/day?rid=99999', LivePlatform.douyu, '99999'),
    ('【抖音直播间】https://live.douyin.com/456/', LivePlatform.douyin, '456'),
  ]) {
    testWidgets('${platform.label}链接直达清晰度与线路，确认后才播放', (t) async {
      await show(t);
      expect(find.text('搜主播、房间号或粘贴直播链接'), findsOneWidget);
      await submit(t, text, tap: platform == LivePlatform.douyu);
      await t.pumpAndSettle();
      expect(find.text('清晰度与线路选择'), findsOneWidget);
      expect(find.text('${platform.label}房间$id'), findsOneWidget);
      expect(find.text('线路 1 · FLV'), findsOneWidget);
      expect(sites.expand((site) => site.words), isEmpty);
      expect(played, isEmpty);
      await t.tap(find.text('开始播放'));
      await t.pumpAndSettle();
      expect(played.single.room.platform, platform);
      expect(played.single.publicRoomId, id == 'Stars' ? '660000' : id);
    });
  }

  testWidgets('短链解析中展示 M3E 加载指示，解析后直接打开跨平台抽屉', (t) async {
    final redirect = Completer<String?>();
    await show(t, redirect: (_) => redirect.future);
    await submit(t, '【抖音直播间】快来看 https://v.douyin.com/xyz/');
    expect(find.byType(LoadingIndicator), findsOneWidget);
    redirect.complete('https://live.douyin.com/777');
    await t.pumpAndSettle();
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(find.text('抖音房间777'), findsOneWidget);
    expect(sites.expand((site) => site.words), isEmpty);
  });

  testWidgets('不支持的链接和短链异常都有提示且不发搜索', (t) async {
    await show(t, redirect: (_) async => throw TimeoutException('timeout'));
    await submit(t, 'https://example.org/room/42');
    await t.pumpAndSettle();
    expect(find.textContaining('请粘贴 B站'), findsOneWidget);
    await submit(t, 'https://b23.tv/expired');
    await t.pumpAndSettle();
    expect(find.textContaining('无法解析直播短链'), findsOneWidget);
    expect(sites.expand((site) => site.words), isEmpty);
    expect(sites.expand((site) => site.details), isEmpty);
  });

  testWidgets('当前平台的中英文关键词搜索、数字房号直达保持可用', (t) async {
    await show(t);
    await t.tap(find.text('虎牙'));
    await t.pumpAndSettle();
    for (final word in ['星辰', 'Stars']) {
      await submit(t, word);
      await t.pumpAndSettle();
    }
    await submit(t, ' 12345 ');
    await t.pumpAndSettle();
    expect(sites[1].words, ['星辰', 'Stars']);
    expect(find.text('虎牙房间12345'), findsOneWidget);
  });

  testWidgets('关键词搜索取代短链，晚到的成功结果不能打开抽屉', (t) async {
    final redirect = Completer<String?>();
    await show(t, redirect: (_) => redirect.future);
    await submit(t, 'https://b23.tv/old');
    await submit(t, '星辰');
    redirect.complete('https://live.bilibili.com/123');
    await t.pumpAndSettle();
    expect(sites.first.words, ['星辰']);
    expect(sites.first.details, isEmpty);
    expect(find.byType(LoadingIndicator), findsNothing);
  });

  testWidgets('新短链解析中旧短链报错，不弹提示、不清除加载状态', (t) async {
    final old = Completer<String?>();
    final next = Completer<String?>();
    await show(
      t,
      redirect: (uri) => uri.path == '/old' ? old.future : next.future,
    );
    await submit(t, 'https://b23.tv/old');
    await submit(t, 'https://b23.tv/new');
    old.complete(null);
    await t.pump();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    next.complete('https://live.bilibili.com/222');
    await t.pumpAndSettle();
    expect(sites.first.details, ['222']);
  });

  testWidgets('切换平台或页面销毁后丢弃短链回调', (t) async {
    final first = Completer<String?>();
    final second = Completer<String?>();
    await show(
      t,
      redirect: (uri) => uri.path == '/old' ? first.future : second.future,
    );
    await submit(t, 'https://b23.tv/old');
    await t.tap(find.text('斗鱼'));
    first.complete('https://live.bilibili.com/111');
    await t.pumpAndSettle();
    expect(sites.first.details, isEmpty);
    await submit(t, 'https://b23.tv/new');
    await t.pumpWidget(const SizedBox());
    second.complete('https://live.bilibili.com/222');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(sites.first.details, isEmpty);
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/live/live_follow_store.dart';
import 'package:xingchen/live/live_hub_page.dart';
import 'package:xingchen/live/live_site.dart';
import 'package:xingchen/party_favorite_button.dart';
import 'package:xingchen/party_source.dart';

LiveFollowEntry _entry(String site, int id) => LiveFollowEntry(
  siteId: site,
  roomId: '$id',
  anchorName: '主播$id',
  title: '旧标题',
  followedAtMs: id,
);

class _Site extends LiveSite {
  _Site(this.platform);
  @override
  final LivePlatform platform;
  bool live = true;
  int queries = 0, running = 0, peak = 0;
  Completer<void>? wait;
  Completer<void>? qualityWait, lineWait;
  int qualityQueries = 0, lineQueries = 0;
  @override
  Future<List<LivePlayQuality>> getPlayQualities(LiveRoomDetail room) async {
    qualityQueries++;
    await qualityWait?.future;
    return super.getPlayQualities(room);
  }

  @override
  Future<LivePlayUrl> getPlayUrls(
    LiveRoomDetail room,
    LivePlayQuality quality,
  ) async {
    lineQueries++;
    await lineWait?.future;
    return super.getPlayUrls(room, quality);
  }

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async => const LiveRoomPage([], hasMore: false);
  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) =>
      getRecommendRooms();
  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    queries++;
    running++;
    if (running > peak) peak = running;
    await wait?.future;
    running--;
    if (roomId == '9') throw const LiveException(LiveError.network);
    return LiveRoomDetail(
      platform: platform,
      roomId: '999',
      isLive: live,
      title: '新标题$roomId',
      anchor: '主播$roomId',
      online: 123,
      sources: {
        const LivePlayQuality('1', '高清'): LivePlayUrl([
          'https://media.test/1.m3u8',
        ], {}),
      },
    );
  }
}

void main() {
  final store = LiveFollowStore.instance;
  Future<void> reset() async {
    SharedPreferences.setMockInitialValues({});
    await store.load(null);
    await store.load('A');
  }

  test('跨平台同房号独立，刷新保留关注时间，不复活已删条目，切号和退登隔离', () async {
    await reset();
    final a = _entry('huya', 1), b = _entry('douyu', 1);
    await Future.wait([store.toggle(a), store.toggle(b)]);
    expect(
      store.entries.map((e) => e.key),
      unorderedEquals(['huya:1', 'douyu:1']),
    );
    await store.remove('huya', '1');
    await store.updateMetadata([
      a,
      LiveFollowEntry(
        siteId: 'douyu',
        roomId: '1',
        anchorName: '',
        title: '新标题',
        followedAtMs: 8,
      ),
    ]);
    expect(store.entries.single.followedAtMs, 1);
    expect(store.entries.single.anchorName, '主播1');
    final stale = store.toggle(a);
    final load = store.load('B');
    expect(store.entries, isEmpty);
    await load;
    expect(await stale, isFalse);
    expect(store.entries, isEmpty);
    await store.load('A');
    expect(store.entries.single.title, '新标题');
    await store.load(null);
    expect(await store.toggle(a), isFalse);
    expect(store.entries, isEmpty);
  });

  Future<void> hub(
    WidgetTester t,
    List<_Site> sites,
    List<LivePlaybackRequest> played,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        home: LiveHubPage(
          registry: LiveSiteRegistry(sites),
          onPlayLive: played.add,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('关注页开播置顶、平台筛选、撤销、刷新、跨平台选画质回传公开房号', (t) async {
    await reset();
    final sites = LivePlatform.values.map(_Site.new).toList();
    sites.first.live = false;
    await store.toggle(_entry('bilibili', 2));
    await store.toggle(_entry('douyin', 1));
    await store.toggle(_entry('huya', 9));
    final played = <LivePlaybackRequest>[];
    await hub(t, sites, played);
    await t.tap(find.byTooltip('全平台关注'));
    await t.pumpAndSettle();
    expect(find.text('状态未知'), findsOneWidget);
    expect(find.text('123 在线'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('LIVE')).dy,
      lessThan(t.getTopLeft(find.text('未开播')).dy),
    );
    await t.tap(find.widgetWithText(ChoiceChip, 'B站'));
    await t.pumpAndSettle();
    expect(find.text('新标题1'), findsNothing);
    await t.tap(find.byTooltip('取消关注'));
    await t.pumpAndSettle();
    expect(store.isFollowed('bilibili', '2'), isFalse);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(store.isFollowed('bilibili', '2'), isTrue);
    sites.first.live = true;
    await t.tap(find.byTooltip('刷新开播状态'));
    await t.pumpAndSettle();
    expect(find.text('LIVE'), findsOneWidget);
    await t.tap(find.text('全部'));
    await t.pumpAndSettle();
    await t.tap(find.text('主播1'));
    await t.pumpAndSettle();
    expect(find.text('高清'), findsOneWidget);
    await t.tap(find.text('开始播放'));
    await t.pumpAndSettle();
    expect(played.single.publicRoomId, '1');
    expect(played.single.room.platform, LivePlatform.douyin);
    expect(find.text('直播广场'), findsOneWidget);
  });

  testWidgets('状态查询最多三个并发，切号后停止队列且不覆盖新账号', (t) async {
    await reset();
    final site = _Site(LivePlatform.huya)..wait = Completer();
    for (var i = 1; i <= 5; i++) {
      await store.toggle(_entry('huya', i));
    }
    await hub(t, [site], []);
    await t.tap(find.byTooltip('全平台关注'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(site.peak, 3);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    await store.load('B');
    await store.toggle(_entry('huya', 5));
    site.wait!.complete();
    await t.pumpAndSettle();
    expect(site.queries, 3);
    expect(store.entries.single.title, '旧标题');
    expect(find.text('主播5'), findsNothing);
  });

  testWidgets('慢平台不阻塞其他主播更新，撤销不会跨账号恢复', (t) async {
    await reset();
    final slow = _Site(LivePlatform.huya)..wait = Completer();
    await store.toggle(_entry('huya', 2));
    await store.toggle(_entry('douyu', 1));
    await hub(t, [slow, _Site(LivePlatform.douyu)], []);
    await t.tap(find.byTooltip('全平台关注'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('新标题1'), findsOneWidget);
    expect(find.text('查询中'), findsOneWidget);
    slow.wait!.complete();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('取消关注').first);
    await t.pumpAndSettle();
    await store.load('B');
    await t.pumpAndSettle();
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(store.entries, isEmpty);
  });

  for (final stage in ['详情', '画质', '线路']) {
    testWidgets('切号后丢弃直播$stage回包，停止后续请求并隐藏旧选项', (t) async {
      await reset();
      final site = _Site(LivePlatform.douyin);
      final pending = Completer<void>();
      if (stage == '详情') site.wait = pending;
      if (stage == '画质') site.qualityWait = pending;
      if (stage == '线路') site.lineWait = pending;
      await hub(t, [site], []);
      await t.enterText(find.byType(TextField), '123');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(site.queries, 1);
      await store.load('B');
      pending.complete();
      await t.pumpAndSettle();
      expect(site.qualityQueries, stage == '详情' ? 0 : 1);
      expect(site.lineQueries, stage == '线路' ? 1 : 0);
      expect(find.text('账号已变化，请重新打开直播广场'), findsOneWidget);
      expect(find.text('新标题123'), findsNothing);
      expect(find.text('开始播放'), findsNothing);
    });
  }

  testWidgets('未开播也能在画质抽屉关注与取消', (t) async {
    await reset();
    await hub(t, [_Site(LivePlatform.douyin)..live = false], []);
    await t.enterText(find.byType(TextField), '123');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关注主播'));
    await t.pumpAndSettle();
    expect(store.entries.single.key, 'douyin:123');
    await t.tap(find.byTooltip('取消关注'));
    await t.pumpAndSettle();
    expect(store.entries, isEmpty);
  });

  testWidgets('播放顶栏保存公开房号及主播元数据，外部取消同步图标', (t) async {
    await reset();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PartyFavoriteButton(
            source: PartySource.live(LivePlatform.douyin, '12', '房间'),
            current: () => true,
            liveDetail: () => const LiveRoomDetail(
              platform: LivePlatform.douyin,
              roomId: '987',
              isLive: true,
              anchor: '星星',
              title: '直播标题',
              cover: 'https://img.douyinpic.com/cover.jpg',
              userAvatar: 'https://img.douyinpic.com/avatar.jpg',
            ),
            videoDetail: () => null,
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('关注主播'));
    await t.pumpAndSettle();
    expect(find.text('已关注主播'), findsOneWidget);
    final entry = store.entries.single;
    expect(
      (entry.key, entry.anchorName, entry.title),
      ('douyin:12', '星星', '直播标题'),
    );
    expect(entry.avatar, endsWith('avatar.jpg'));
    expect(entry.cover, endsWith('cover.jpg'));
    await store.remove('douyin', '12');
    await t.pumpAndSettle();
    expect(find.byTooltip('关注主播'), findsOneWidget);
  });
}

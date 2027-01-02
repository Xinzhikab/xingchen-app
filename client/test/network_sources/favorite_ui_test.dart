import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_favorite_store.dart';
import 'package:xingchen/network_sources/network_playback_session.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';
import 'package:xingchen/network_sources/network_source_search_page.dart';
import 'package:xingchen/party_favorite_button.dart';
import 'package:xingchen/party_source.dart';
import 'package:xingchen/sources.dart';

import 'ui_test_support.dart';

void main() {
  final fixture = NetworkUiFixture();
  final favorites = NetworkFavoriteStore.instance;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await favorites.load(null);
    await fixture.setUp();
    fixture.store.upsertRule(fixture.group.id, uiRule('合成规则')..type = 'anime');
  });
  tearDown(() async {
    await favorites.load(null);
    NetworkPlaybackRegistry.instance.clear();
    await fixture.tearDown();
  });

  NetworkSearchHit hit() => NetworkSearchHit(
    groupId: fixture.group.id,
    ruleId: fixture.group.rules.first.id,
    ruleName: '合成规则',
    title: '合成剧集',
    detailUrl: 'https://rules.example/detail',
    plugin: fixture.group.rules.first.plugin,
  );
  List<Road> roads() => [
    Road(name: '线路', data: ['/one', '/two'], identifier: ['第一集', '第二集']),
  ];

  test('分类仅按 type，支持中英文与大小写空白，未知值只进全部', () {
    const types = {
      1: ['movie', 'film', '电影'],
      2: ['tv', 'drama', 'series', '剧集', '电视剧'],
      3: ['anime', 'animation', '动漫', '动画'],
      4: ['documentary', 'doc', '纪录片'],
    };
    for (final row in types.entries) {
      for (final type in row.value) {
        for (var category = 0; category <= 4; category++) {
          expect(
            matchesLibraryCategory(
              category,
              pluginType: ' ${type.toUpperCase()} ',
            ),
            category == 0 || category == row.key,
          );
        }
      }
    }
    for (final type in [null, '', 'video', 'other']) {
      for (var category = 0; category <= 4; category++) {
        expect(
          matchesLibraryCategory(category, pluginType: type),
          category == 0,
        );
      }
    }
  });

  test('收藏 ruleType 往返，旧 JSON 默认空类型', () {
    final entry = NetworkFavoriteEntry(
      groupId: 'g',
      groupName: '剧集',
      ruleId: 'r',
      ruleName: 'cyfz',
      title: '合成',
      detailUrl: '/detail',
      savedAtMs: 1,
      ruleType: 'anime',
    );
    expect(NetworkFavoriteEntry.fromJson(entry.toJson()).ruleType, 'anime');
    final old = Map<String, dynamic>.from(entry.toJson())..remove('ruleType');
    expect(NetworkFavoriteEntry.fromJson(old).ruleType, '');
  });

  for (final brightness in Brightness.values) {
    testWidgets('选集顶栏收藏取消并保存规则类型 $brightness', (t) async {
      await favorites.load(null);
      await favorites.load('account-a');
      await t.pumpWidget(
        networkTestApp(
          NetworkSourceEpisodesPage(
            hit: hit(),
            controller: fixture.store,
            resolver: NetworkSourceResolver(
              roadsLoader: (_, url, {cancelToken}) async => roads(),
            ),
            favoriteStore: favorites,
          ),
          brightness: brightness,
        ),
      );
      await t.pumpAndSettle();
      await networkTap(t, find.byTooltip('收藏剧集'));
      final entry = favorites.entries.single;
      expect(
        (
          entry.groupId,
          entry.groupName,
          entry.ruleId,
          entry.ruleName,
          entry.ruleType,
        ),
        (
          fixture.group.id,
          fixture.group.name,
          fixture.group.rules.first.id,
          '合成规则',
          'anime',
        ),
      );
      expect(entry.savedAtMs, greaterThan(0));
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.text('已收藏，可在片库「我的收藏」查看'), findsOneWidget);
      await networkTap(t, find.byTooltip('取消收藏'));
      expect(favorites.entries, isEmpty);
      await t.runAsync(() => favorites.load('other-account'));
      await t.pump();
      expect(find.byTooltip('收藏剧集'), findsNothing);
    });
  }

  for (final bad in ['empty-title', 'long-title', 'bad-detail']) {
    testWidgets('畸形上游 $bad 安全隐藏收藏且不影响选集', (t) async {
      await favorites.load(null);
      await favorites.load('account-a');
      final good = hit();
      await t.pumpWidget(
        networkTestApp(
          NetworkSourceEpisodesPage(
            hit: NetworkSearchHit(
              groupId: good.groupId,
              ruleId: good.ruleId,
              ruleName: good.ruleName,
              title: bad == 'empty-title'
                  ? ''
                  : bad == 'long-title'
                  ? '片' * 513
                  : good.title,
              detailUrl: bad == 'bad-detail' ? '/detail\u0001' : good.detailUrl,
              plugin: good.plugin,
            ),
            controller: fixture.store,
            resolver: NetworkSourceResolver(
              roadsLoader: (_, url, {cancelToken}) async => roads(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('收藏剧集'), findsNothing);
      expect(find.text('第一集'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  NetworkPlaybackSession session(PartySource source, {String name = '合成规则'}) =>
      NetworkPlaybackSession(
        scope: 'account-a/R',
        roomId: 'R',
        roomGeneration: 1,
        descriptor: source.descriptor,
        plugin: fixture.group.rules.first.plugin,
        title: '合成剧集',
        detailUrl: 'https://rules.example/detail',
        groupId: fixture.group.id,
        groupName: fixture.group.name,
        ruleId: fixture.group.rules.first.id,
        ruleName: name,
        roads: roads(),
        roadIndex: 0,
        episodeIndex: 0,
      );

  testWidgets('播放页网络收藏取消、无本机上下文与切号安全隐藏', (t) async {
    await favorites.load(null);
    await favorites.load('account-a');
    final source = PartySource.network(
      url: 'https://media.example/a.mp4',
      title: '合成剧集',
    );
    NetworkPlaybackSession? local = session(source);
    Widget player() => networkTestApp(
      Scaffold(
        body: PartyFavoriteButton(
          source: source,
          current: () => true,
          liveDetail: () => null,
          videoDetail: () => null,
          networkSession: () => local,
        ),
      ),
    );
    await t.pumpWidget(player());
    await networkTap(t, find.byIcon(Icons.favorite_outline_rounded));
    expect(favorites.entries.single.ruleType, 'anime');
    expect(favorites.entries.single.groupId, fixture.group.id);
    expect(find.text('已收藏，可在片库「我的收藏」查看'), findsOneWidget);
    await networkTap(t, find.byTooltip('取消收藏'));
    expect(favorites.entries, isEmpty);
    local = null;
    await t.pumpWidget(player());
    await t.pump();
    expect(find.byType(IconButton), findsNothing);
    local = session(source, name: '');
    await t.pumpWidget(player());
    await t.pump();
    expect(find.byType(IconButton), findsNothing);
    local = session(source);
    await t.runAsync(() => favorites.load('other-account'));
    await t.pump();
    expect(find.byType(IconButton), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('解析取消即刻恢复另一集，旧解析迟到不覆盖，退出取消新请求', (t) async {
    await favorites.load(null);
    await favorites.load('account-a');
    final auth = NetworkTestAuth();
    final pending = <Completer<VideoSource>>[];
    final tokens = <RuleCancelToken>[];
    await t.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          auth: auth,
          room: auth.room.value,
          resolver: NetworkSourceResolver(
            roadsLoader: (_, url, {cancelToken}) async => roads(),
            streamResolver: (_, url, {required timeout, cancelToken}) {
              tokens.add(cancelToken!);
              final work = Completer<VideoSource>();
              pending.add(work);
              return work.future;
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('第一集'));
    await t.pump();
    expect(find.text('正在解析视频地址…'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pump();
    expect(tokens.first.isCancelled, isTrue);
    expect(find.text('正在解析视频地址…'), findsNothing);
    await t.tap(find.text('第二集'));
    await t.pump();
    expect(tokens.length, 2);
    expect(tokens.last.isCancelled, isFalse);
    pending.first.complete(
      const VideoSource(
        url: 'https://media.example/old.mp4',
        offset: 0,
        type: VideoSourceType.online,
      ),
    );
    await t.pump();
    expect(auth.requests, isEmpty);
    expect(find.text('正在解析视频地址…'), findsOneWidget);
    pending[1].complete(
      const VideoSource(
        url: 'https://media.example/second.mp4',
        offset: 0,
        type: VideoSourceType.online,
      ),
    );
    await t.pumpAndSettle();
    expect(auth.requests.length, 1);
    final active = auth.room.value!;
    final recorded = NetworkPlaybackRegistry.instance.lookup(
      scope: auth.cacheScope(active),
      roomId: active.id,
      roomGeneration: active.data['generation'],
      descriptor: active.party!.descriptor,
    )!;
    expect(
      (
        recorded.groupId,
        recorded.groupName,
        recorded.ruleId,
        recorded.ruleName,
        recorded.episodeIndex,
      ),
      (
        fixture.group.id,
        fixture.group.name,
        fixture.group.rules.first.id,
        '合成规则',
        1,
      ),
    );
    await t.tap(find.text('第一集'));
    await t.pump();
    expect(tokens.length, 3);
    await t.pumpWidget(const SizedBox());
    expect(tokens.last.isCancelled, isTrue);
    pending.last.complete(
      const VideoSource(
        url: 'https://media.example/new.mp4',
        offset: 0,
        type: VideoSourceType.online,
      ),
    );
    await t.pumpAndSettle();
    expect(auth.requests.length, 1);
    expect(t.takeException(), isNull);
  });

  test('连续切集保留收藏元数据与规则 type', () async {
    final source = PartySource.network(
      url: 'https://media.example/a.mp4',
      title: '合成剧集',
    );
    final next = await NetworkPlaybackRegistry().resolveEpisodeWithSession(
      session(source),
      roadIndex: 0,
      episodeIndex: 1,
      resolver: NetworkSourceResolver(
        streamResolver: (_, url, {required timeout, cancelToken}) async =>
            const VideoSource(
              url: 'https://media.example/b.mp4',
              offset: 0,
              type: VideoSourceType.online,
            ),
      ),
    );
    expect(
      (
        next.session.groupId,
        next.session.groupName,
        next.session.ruleId,
        next.session.ruleName,
        next.session.plugin.type,
      ),
      (
        fixture.group.id,
        fixture.group.name,
        fixture.group.rules.first.id,
        '合成规则',
        'anime',
      ),
    );
  });
}

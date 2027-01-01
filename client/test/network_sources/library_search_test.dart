import 'dart:async';

import 'package:xingchen/network_sources/network_favorite_store.dart';

import 'package:dio/dio.dart';
import 'package:xingchen/network_sources/network_source_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';
import 'package:xingchen/network_sources/network_source_search_page.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

import 'ui_test_support.dart';

class _ObservedController extends NetworkSourceController {
  _ObservedController()
    : super(
        directoryLoader: () async =>
            throw StateError('synthetic cache unavailable'),
      );
  Future<void>? binding;
  @override
  Future<void> bindRoom({
    required String? cacheScope,
    required String? roomId,
    required Object? roomGeneration,
    required NetworkGroupsRequest request,
    required bool Function() canManage,
  }) {
    return binding = super.bindRoom(
      cacheScope: cacheScope,
      roomId: roomId,
      roomGeneration: roomGeneration,
      request: request,
      canManage: canManage,
    );
  }
}

class _LegacyAuth extends NetworkTestAuth {
  bool failLegacy = true;
  final animeResult = Completer<Map<String, dynamic>>();
  @override
  bool get canSearchAnime => true;
  @override
  Future<Map<String, dynamic>> anime({String? query, String? series}) =>
      animeResult.future;
  @override
  Future<Map<String, dynamic>> driveRequest(
    Room room,
    Map<String, dynamic> fields,
  ) async {
    if (failLegacy) throw StateError('synthetic legacy failure');
    return {'rules': []};
  }
}

PluginSearchResponse response(String keyword, [String plugin = '命中源']) =>
    PluginSearchResponse(
      pluginName: plugin,
      data: [
        SearchItem(
          name: '$keyword·合成影片',
          src: 'https://rules.example/$keyword',
        ),
      ],
    );

void main() {
  final fixture = NetworkUiFixture();
  late NetworkTestAuth auth;
  late List<Map<String, dynamic>> groups;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NetworkFavoriteStore.instance.load(null);
    await fixture.setUp();
    fixture.store.importRules(fixture.group.id, [uiRule('命中源')]);
    final other = fixture.store.createGroup('电影分组');
    fixture.store.importRules(other.id, [uiRule('另一源'), uiRule('停用源')]);
    fixture.store.setRuleEnabled(other.id, other.rules.last.id, false);
    groups = fixture.store.groups.map((g) => g.toJson()).toList();
    auth = NetworkTestAuth()..control = false;
    auth.networkHandler = (fields, {write = false}) async => {
      'success': true,
      'groups': groups,
    };
  });
  tearDown(fixture.tearDown);

  Widget page(
    NetworkSourceResolver resolver, {
    Brightness brightness = Brightness.light,
    VoidCallback? openPlayer,
    String? activity,
  }) => networkTestApp(
    Scaffold(
      body: SourceTab(
        service: auth,
        networkSourceController: fixture.store,
        networkSourceResolver: resolver,
        library: true,
        activity: activity,
        preview: null,
        room: auth.room.value,
        openPlayer: openPlayer,
        openLibrary: () {},
        openSources: () {},
        openRoom: () {},
      ),
    ),
    brightness: brightness,
  );

  Future<void> ready(
    WidgetTester tester,
    NetworkSourceResolver resolver, {
    Brightness brightness = Brightness.light,
    bool expectEnabled = true,
  }) async {
    await tester.runAsync(() async {
      await fixture.store.bindRoom(
        cacheScope: auth.cacheScope(auth.room.value!),
        roomId: auth.room.value!.id,
        roomGeneration: auth.room.value!.data['generation'],
        request: auth.networkHandler!,
        canManage: () => auth.manager,
      );
    });
    await tester.pumpWidget(page(resolver, brightness: brightness));
    await tester.pumpAndSettle();
    if (expectEnabled) {
      expect(
        fixture.store.groups.any((g) => g.enabledCount > 0),
        isTrue,
        reason:
            'scope=${fixture.store.accountScope} loading=${fixture.store.isLoading} error=${fixture.store.syncError} groups=${fixture.store.groups.length}',
      );
    }
  }

  Future<void> search(WidgetTester tester, String keyword) async {
    await tester.enterText(find.byType(TextField).first, keyword);
    await tester.pump(const Duration(milliseconds: 451));
    await tester.pump();
  }

  for (final brightness in Brightness.values) {
    testWidgets('片库成员跨分组实时命中、分类可见并直达选集 $brightness', (tester) async {
      tester.view.physicalSize = brightness == Brightness.light
          ? const Size(900, 1500)
          : const Size(1500, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final slow = Completer<PluginSearchResponse>();
      final called = <String>[];
      final resolver = NetworkSourceResolver(
        searcher: (plugin, keyword, {cancelToken}) async {
          called.add(plugin.name);
          return plugin.name == '命中源' ? response(keyword) : slow.future;
        },
        roadsLoader: (plugin, url, {cancelToken}) async => [
          Road(name: '合成线路', data: ['/play'], identifier: ['第一集']),
        ],
      );
      await ready(tester, resolver, brightness: brightness);
      await search(tester, '蜡笔');
      expect(called, containsAll(['命中源', '另一源']));
      expect(called, isNot(contains('停用源')));
      expect(find.text('蜡笔·合成影片'), findsOneWidget);
      expect(find.text('我的影视 · 命中源'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      for (final category in ['电影', '剧集', '动漫', '纪录片']) {
        await tester.tap(find.text(category).first);
        await tester.pump();
        expect(find.text('蜡笔·合成影片'), findsNothing);
      }
      await tester.tap(find.text('全部').first);
      await tester.pump(const Duration(milliseconds: 451));
      await tester.pump();
      expect(find.text('蜡笔·合成影片'), findsOneWidget);
      await tester.ensureVisible(find.text('蜡笔·合成影片'));
      await tester.tap(find.text('蜡笔·合成影片'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.byType(NetworkSourceEpisodesPage), findsOneWidget);
      expect(find.text('第一集'), findsOneWidget);
      await tester.tap(find.text('第一集'));
      await tester.pump();
      expect(find.text('无播放控制权限，请联系房主'), findsOneWidget);
      expect(auth.requests, isEmpty);
      slow.complete(PluginSearchResponse(pluginName: '另一源', data: []));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('片库选集直链播放确认后先退出选集路由再打开播放页', (tester) async {
    auth.control = true;
    var opened = 0;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async => plugin.name == '命中源'
          ? response(keyword)
          : PluginSearchResponse(pluginName: plugin.name, data: []),
      roadsLoader: (plugin, url, {cancelToken}) async => [
        Road(
          name: '合成高清',
          data: ['https://media.example/video.mp4'],
          identifier: ['第一集'],
        ),
      ],
      poolFactory: () => throw StateError('直链不应创建 WebView'),
    );
    await ready(tester, resolver);
    await tester.pumpWidget(page(resolver, openPlayer: () => opened++));
    await search(tester, '直链播放');
    await tester.pumpAndSettle();
    await networkTap(tester, find.text('直链播放·合成影片'));
    expect(find.byType(NetworkSourceEpisodesPage), findsOneWidget);
    await networkTap(tester, find.text('第一集'));
    expect(opened, 1);
    expect(find.byType(NetworkSourceEpisodesPage), findsNothing);
    expect(find.byType(SourceTab), findsOneWidget);
    expect(auth.requests.single['event'], 'play-remote');
  });

  testWidgets('片库冷启动输入等待房间分组加载，普通成员无需旧接口权限', (tester) async {
    fixture.store.dispose();
    final observed = _ObservedController();
    fixture.store = observed;
    final remote = Completer<Map<String, dynamic>>();
    auth.networkHandler = (fields, {write = false}) => remote.future;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async =>
          response(keyword, plugin.name),
    );
    await tester.pumpWidget(page(resolver));
    await search(tester, '冷启动');
    remote.complete({'success': true, 'groups': groups});
    await tester.pump();
    await observed.binding;
    await tester.pump(const Duration(milliseconds: 451));
    await tester.pumpAndSettle();
    expect(find.text('冷启动·合成影片'), findsNWidgets(2));
  });

  testWidgets('HTTP 403 与旧接口失败不会覆盖其他源命中', (tester) async {
    final legacy = _LegacyAuth()..manager = true;
    legacy.networkHandler = auth.networkHandler;
    auth = legacy;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        if (plugin.name == '另一源')
          throw DioException(
            requestOptions: RequestOptions(path: 'https://rules.example'),
            response: Response(
              requestOptions: RequestOptions(path: ''),
              statusCode: 403,
            ),
            type: DioExceptionType.badResponse,
          );
        return response(keyword);
      },
    );
    await ready(tester, resolver);
    await search(tester, '部分成功');
    expect(find.text('部分成功·合成影片'), findsOneWidget);
    legacy.animeResult.completeError(StateError('synthetic anime failure'));
    await tester.pumpAndSettle();
    expect(find.text('部分成功·合成影片'), findsOneWidget);
    expect(find.textContaining('查询失败'), findsNothing);
  });

  testWidgets('旧接口独立回退且与分组命中去重', (tester) async {
    final legacy = _LegacyAuth()
      ..manager = true
      ..failLegacy = false;
    legacy.networkHandler = auth.networkHandler;
    auth = legacy;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async => plugin.name == '命中源'
          ? response(keyword)
          : PluginSearchResponse(pluginName: plugin.name, data: []),
    );
    await ready(tester, resolver);
    await search(tester, '兼容');
    legacy.animeResult.complete({
      'items': [
        {'id': 'same', 'title': '兼容·合成影片'},
        {'id': 'old', 'title': '旧接口独有影片'},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('兼容·合成影片'), findsOneWidget);
    expect(find.text('旧接口独有影片'), findsOneWidget);
  });

  testWidgets('旧动画接口只在全部与动漫显示，不污染剧集电影纪录片', (t) async {
    final legacy = _LegacyAuth()
      ..manager = true
      ..failLegacy = false;
    legacy.networkHandler = auth.networkHandler;
    legacy.animeResult.complete({
      'items': [
        {'id': 'legacy', 'title': '旧合成动画'},
      ],
    });
    auth = legacy;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async =>
          PluginSearchResponse(pluginName: plugin.name, data: []),
    );
    await ready(t, resolver);
    await search(t, '合成');
    await t.pumpAndSettle();
    expect(find.text('旧合成动画'), findsOneWidget);
    for (final name in ['剧集', '电影', '纪录片']) {
      await t.tap(find.text(name).first);
      await t.pump(const Duration(milliseconds: 451));
      await t.pumpAndSettle();
      expect(find.text('旧合成动画'), findsNothing);
    }
    await t.tap(find.text('动漫').first);
    await t.pump(const Duration(milliseconds: 451));
    await t.pumpAndSettle();
    expect(find.text('旧合成动画'), findsOneWidget);
  });

  for (final action in ['新词', '清空', '切房', '房间代次', '切号', '销毁', '禁用规则']) {
    testWidgets('$action 立即取消旧搜索且晚到结果不会回写', (tester) async {
      final pending = <Completer<PluginSearchResponse>>[];
      final tokens = <RuleCancelToken>[];
      final resolver = NetworkSourceResolver(
        searcher: (plugin, keyword, {cancelToken}) {
          if (keyword == '新关键词')
            return Future.value(response(keyword, plugin.name));
          tokens.add(cancelToken!);
          final item = Completer<PluginSearchResponse>();
          pending.add(item);
          return item.future;
        },
      );
      await ready(tester, resolver);
      await search(tester, '旧关键词');
      expect(pending, hasLength(2));
      if (action == '新词' || action == '清空') {
        await tester.enterText(
          find.byType(TextField).first,
          action == '清空' ? '' : '新关键词',
        );
      } else if (action == '切房' || action == '房间代次') {
        auth.room.value = Room.parse({
          'id': action == '切房' ? 'S' : 'R',
          'generation': 2,
        });
        await tester.pumpWidget(page(resolver));
      } else if (action == '切号') {
        auth.account = 'account-b';
        auth.signedIn.notifyListeners();
        await tester.pumpWidget(page(resolver));
      } else if (action == '禁用规则') {
        groups = [
          for (final group in groups) {...group, 'rules': []},
        ];
        await tester.runAsync(() async {
          await fixture.store.refresh();
        });
      } else {
        await tester.pumpWidget(const SizedBox());
      }
      expect(tokens.every((token) => token.isCancelled), isTrue);
      for (final item in pending) {
        item.complete(response('过时结果'));
      }
      await tester.pump(const Duration(milliseconds: 451));
      await tester.pump();
      expect(find.textContaining('过时结果'), findsNothing);
      if (action == '新词') expect(find.text('新关键词·合成影片'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('片库监听房间分组刷新并重搜当前关键词', (tester) async {
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async =>
          response(keyword, plugin.name),
    );
    await ready(tester, resolver);
    await search(tester, '刷新');
    await tester.pumpAndSettle();
    groups = [
      {...groups.first, 'name': '刷新后的分组'},
    ];
    await tester.runAsync(() async {
      auth.networkGroupsRevision.value++;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 451));
    await tester.pumpAndSettle();
    expect(find.text('刷新后的分组 · 命中源'), findsOneWidget);
    expect(find.text('电影分组 · 另一源'), findsNothing);
  });

  testWidgets('分组名为剧集但 type 为 anime，分类即时过滤并仅搜索匹配源', (t) async {
    groups = [
      {
        ...groups.first,
        'name': '剧集',
        'rules': [
          {
            ...(groups.first['rules'] as List).first as Map,
            'plugin': {
              ...((groups.first['rules'] as List).first as Map)['plugin']
                  as Map,
              'type': ' aNiMe ',
              'name': 'cyfz',
            },
          },
        ],
      },
    ];
    final called = <String>[];
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        called.add(plugin.type);
        return response(keyword);
      },
    );
    await ready(t, resolver);
    await search(t, '分类');
    await t.pumpAndSettle();
    expect(find.text('剧集 · cyfz'), findsOneWidget);
    await t.tap(find.text('剧集').first);
    await t.pump(const Duration(milliseconds: 451));
    await t.pumpAndSettle();
    expect(find.text('分类·合成影片'), findsNothing);
    expect(called.length, 1);
    await t.tap(find.text('动漫').first);
    await t.pump(const Duration(milliseconds: 451));
    await t.pumpAndSettle();
    expect(find.text('分类·合成影片'), findsOneWidget);
    expect(called.length, 2);
    await t.tap(find.text('全部').first);
    await t.pump(const Duration(milliseconds: 451));
    await t.pumpAndSettle();
    expect(find.text('分类·合成影片'), findsOneWidget);
  });

  for (final mode in ['enabled', 'disabled', 'missing']) {
    testWidgets('网络收藏 $mode：本机搜索分类、空态与匹配规则直达选集', (t) async {
      t.view.physicalSize = const Size(900, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final rule = fixture.group.rules.first;
      groups = [
        {
          ...groups.first,
          'name': '剧集',
          'rules': [
            if (mode != 'missing')
              {
                ...rule.toJson(),
                'enabled': mode != 'disabled',
                'plugin': {...rule.plugin.toJson(), 'type': 'anime'},
              },
          ],
        },
      ];
      final entry = NetworkFavoriteEntry(
        groupId: fixture.group.id,
        groupName: '剧集',
        ruleId: rule.id,
        ruleName: rule.name,
        title: '我的合成动画',
        detailUrl: 'https://rules.example/detail',
        savedAtMs: 1,
        ruleType: mode == 'enabled' ? 'tv' : 'anime',
      );
      await NetworkFavoriteStore.instance.load('account-a');
      await NetworkFavoriteStore.instance.toggle(entry);
      var searches = 0, opened = 0;
      final resolver = NetworkSourceResolver(
        searcher: (plugin, keyword, {cancelToken}) async {
          searches++;
          return response(keyword);
        },
        roadsLoader: (_, url, {cancelToken}) async => [
          Road(
            name: '线路',
            data: ['https://media.example/movie.mp4'],
            identifier: ['第一集'],
          ),
        ],
        poolFactory: () => throw StateError('合成直链无需外网'),
      );
      await ready(t, resolver, expectEnabled: false);
      auth.control = true;
      await t.pumpWidget(
        page(resolver, activity: '我的收藏', openPlayer: () => opened++),
      );
      // SourceTab initializes favoritesOnly once; recreate for the activity route.
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        page(resolver, activity: '我的收藏', openPlayer: () => opened++),
      );
      await t.pumpAndSettle();
      expect(find.text('网络剧集'), findsOneWidget);
      expect(find.text('我的合成动画'), findsOneWidget);
      expect(find.text('当前房间还没有可显示的收藏'), findsNothing);
      await search(t, '未命中');
      await t.pumpAndSettle();
      expect(find.text('我的合成动画'), findsNothing);
      expect(find.text('没有匹配的收藏'), findsOneWidget);
      await search(t, '合成');
      await t.pumpAndSettle();
      expect(find.text('我的合成动画'), findsOneWidget);
      await t.tap(find.text('剧集').first);
      await t.pumpAndSettle();
      expect(find.text('我的合成动画'), findsNothing);
      await t.tap(find.text('动漫').first);
      await t.pumpAndSettle();
      expect(find.text('我的合成动画'), findsOneWidget);
      await t.tap(find.text('全部').first);
      await t.pumpAndSettle();
      await networkTap(t, find.text('我的合成动画'));
      if (mode == 'enabled') {
        expect(find.byType(NetworkSourceEpisodesPage), findsOneWidget);
        await networkTap(t, find.text('第一集'));
        expect(opened, 1);
        expect(find.byType(NetworkSourceEpisodesPage), findsNothing);
        expect(auth.requests.single['event'], 'play-remote');
      } else {
        expect(find.byType(NetworkSourceEpisodesPage), findsNothing);
        expect(
          find.textContaining(mode == 'disabled' ? '当前房间已停用片源' : '当前房间未导入片源'),
          findsOneWidget,
        );
      }
      await search(t, '');
      await t.pumpAndSettle();
      await networkTap(t, find.byTooltip('取消收藏'));
      expect(find.text('我的合成动画'), findsNothing);
      expect(find.text('当前房间还没有可显示的收藏'), findsOneWidget);
      expect(searches, 0);
    });
  }
}

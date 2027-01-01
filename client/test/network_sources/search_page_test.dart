import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';
import 'package:xingchen/network_sources/network_source_search_page.dart';
import 'package:xingchen/network_sources/network_source_verify_page.dart';
import 'package:xingchen/network_sources/network_playback_session.dart';
import 'package:xingchen/room.dart';

import 'package:xingchen/playback.dart' show playParty;
import 'package:xingchen/video_log.dart';

import 'ui_test_support.dart';

void main() {
  final fixture = NetworkUiFixture();
  setUp(fixture.setUp);
  tearDown(() async {
    NetworkPlaybackRegistry.instance.clear();
    await fixture.tearDown();
  });

  NetworkSearchHit hit() {
    final rule = fixture.group.rules.first;
    return NetworkSearchHit(
      groupId: fixture.group.id,
      ruleId: rule.id,
      ruleName: rule.name,
      title: '合成影片',
      detailUrl: 'https://rules.example/detail',
      plugin: rule.plugin,
    );
  }

  List<Road> roads() => [
    Road(name: '线路一', data: ['/play/1', '/play/2'], identifier: ['第一集', '第二集']),
    Road(name: '线路二', data: ['/other/1'], identifier: ['备用第一集']),
  ];
  const stream = VideoSource(
    url: 'https://media.example/video.m3u8',
    offset: 0,
    type: VideoSourceType.online,
  );

  for (final captcha in [true, false]) {
    for (final harvested in [true, false]) {
      testWidgets('手动验证 captcha=$captcha harvested=$harvested 仅更新目标规则', (
        tester,
      ) async {
        tester.view.physicalSize = harvested
            ? const Size(900, 1800)
            : const Size(1200, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        fixture.store.importRules(fixture.group.id, [
          uiRule('受阻源'),
          uiRule('正常源'),
        ]);
        final calls = <String, int>{};
        final resolver = NetworkSourceResolver(
          searcher: (plugin, keyword, {cancelToken}) async {
            calls[plugin.name] = (calls[plugin.name] ?? 0) + 1;
            if (plugin.name == '受阻源' && calls[plugin.name] == 1) {
              if (captcha) throw const CaptchaRequiredException('受阻源');
              throw DioException(
                requestOptions: RequestOptions(),
                response: Response(
                  requestOptions: RequestOptions(),
                  statusCode: 403,
                ),
              );
            }
            return PluginSearchResponse(
              pluginName: plugin.name,
              data: [
                SearchItem(
                  name: '${plugin.name}结果',
                  src: 'https://rules.example/detail',
                ),
              ],
            );
          },
        );
        await tester.pumpWidget(
          networkTestApp(
            NetworkSourceSearchPage(
              groupId: fixture.group.id,
              controller: fixture.store,
              resolver: resolver,
              initialKeyword: '  影片  ',
              verifyPageBuilder: (rule, keyword) {
                expect(rule.name, '受阻源');
                expect(keyword, '影片');
                return Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.pop(
                        context,
                        NetworkVerifyResult(
                          verified: true,
                          harvestedResponse: harvested
                              ? PluginSearchResponse(
                                  pluginName: rule.name,
                                  data: [
                                    SearchItem(
                                      name: '网页命中结果',
                                      src: 'https://rules.example/detail',
                                    ),
                                  ],
                                )
                              : null,
                        ),
                      ),
                      child: const Text('完成合成验证'),
                    ),
                  ),
                );
              },
            ),
            brightness: captcha ? Brightness.dark : Brightness.light,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('手动验证'), findsOneWidget);
        await networkTap(tester, find.text('手动验证'));
        await networkTap(tester, find.text('完成合成验证'));
        expect(find.text(harvested ? '网页命中结果' : '受阻源结果'), findsOneWidget);
        expect(find.text('正常源结果'), findsOneWidget);
        expect(calls, {'受阻源': harvested ? 1 : 2, '正常源': 1});
        expect(find.text('手动验证'), findsNothing);
        final first = fixture.group.rules.first;
        final second = fixture.group.rules.last;
        expect(
          tester
              .getTopLeft(find.byKey(ValueKey('network-rule-${first.id}')))
              .dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(ValueKey('network-rule-${second.id}')))
                .dy,
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final stale in ['rule', 'account', 'cancel']) {
    testWidgets('验证返回后 $stale 作废，不采纳网页结果或重试', (tester) async {
      fixture.store.upsertRule(fixture.group.id, uiRule('受阻源'));
      var calls = 0, accountCurrent = true;
      final resolver = NetworkSourceResolver(
        searcher: (_, keyword, {cancelToken}) async {
          calls++;
          throw const CaptchaRequiredException('受阻源');
        },
      );
      await tester.pumpWidget(
        networkTestApp(
          NetworkSourceSearchPage(
            groupId: fixture.group.id,
            controller: fixture.store,
            resolver: resolver,
            initialKeyword: '影片',
            isAccountCurrent: () => accountCurrent,
            verifyPageBuilder: (_, _) => Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.pop(
                    context,
                    NetworkVerifyResult(
                      verified: stale != 'cancel',
                      harvestedResponse: PluginSearchResponse(
                        pluginName: '受阻源',
                        data: [
                          SearchItem(
                            name: '迟到网页结果',
                            src: 'https://rules.example/detail',
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('返回验证'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await networkTap(tester, find.text('手动验证'));
      if (stale == 'rule') {
        fixture.store.upsertRule(fixture.group.id, uiRule('新规则'));
      }
      if (stale == 'account') accountCurrent = false;
      await networkTap(tester, find.text('返回验证'));
      expect(find.text('迟到网页结果'), findsNothing);
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('非法公网验证地址清晰提示且不打开网页', (tester) async {
    fixture.store.upsertRule(
      fixture.group.id,
      Plugin.fromJson({...uiRuleJson('受阻源'), 'baseURL': 'http://127.0.0.1'}),
    );
    var opened = 0;
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceSearchPage(
          groupId: fixture.group.id,
          controller: fixture.store,
          initialKeyword: '影片',
          resolver: NetworkSourceResolver(
            searcher: (_, keyword, {cancelToken}) async =>
                throw const CaptchaRequiredException('受阻源'),
          ),
          verifyPageBuilder: (_, _) {
            opened++;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await networkTap(tester, find.text('手动验证'));
    expect(find.text('该规则未提供有效的公网验证地址'), findsOneWidget);
    expect(opened, 0);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('命中置顶，其次搜索中、零结果、失败，错误文案清晰 $brightness', (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fixture.store.importRules(fixture.group.id, [
        uiRule('失败源'),
        uiRule('空源'),
        uiRule('慢源'),
        uiRule('命中源'),
      ]);
      final slow = Completer<PluginSearchResponse>();
      final resolver = NetworkSourceResolver(
        searcher: (plugin, keyword, {cancelToken}) async {
          if (plugin.name == '失败源') {
            throw SearchErrorException(
              plugin.name,
              cause: DioException(
                requestOptions: RequestOptions(
                  path: 'https://rules.example/?token=hidden',
                ),
                type: DioExceptionType.receiveTimeout,
              ),
            );
          }
          if (plugin.name == '慢源') return slow.future;
          return PluginSearchResponse(
            pluginName: plugin.name,
            data: [
              if (plugin.name == '命中源')
                SearchItem(name: '命中的合成影片', src: '/detail'),
            ],
          );
        },
      );
      await tester.pumpWidget(
        networkTestApp(
          NetworkSourceSearchPage(
            groupId: fixture.group.id,
            controller: fixture.store,
            resolver: resolver,
            initialKeyword: '影片',
          ),
          brightness: brightness,
        ),
      );
      await tester.pump();
      await tester.pump();
      Finder panel(String name) => find.byKey(
        ValueKey(
          'network-rule-${fixture.group.rules.firstWhere((r) => r.name == name).id}',
        ),
      );
      final order = ['命中源', '慢源', '空源', '失败源'];
      for (var i = 1; i < order.length; i++) {
        expect(
          tester.getTopLeft(panel(order[i - 1])).dy,
          lessThan(tester.getTopLeft(panel(order[i])).dy),
        );
      }
      expect(find.text('请求超时，请换源或稍后重试'), findsOneWidget);
      expect(find.textContaining('token=hidden'), findsNothing);
      slow.complete(PluginSearchResponse(pluginName: '慢源', data: []));
      await tester.pumpAndSettle();
      // Equal ranks preserve the configured rule order.
      expect(
        tester.getTopLeft(panel('空源')).dy,
        lessThan(tester.getTopLeft(panel('慢源')).dy),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('全组并发搜索实时展示部分命中、错误和验证码', (tester) async {
    fixture.store.importRules(fixture.group.id, [
      uiRule('甲'),
      uiRule('乙'),
      uiRule('丙'),
    ]);
    final pending = Completer<PluginSearchResponse>();
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        if (plugin.name == '乙') throw const CaptchaRequiredException('乙');
        if (plugin.name == '丙') throw StateError('synthetic');
        return pending.future;
      },
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceSearchPage(
          groupId: fixture.group.id,
          controller: fixture.store,
          resolver: resolver,
          initialKeyword: '影片',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('该源需要验证码'), findsOneWidget);
    expect(find.textContaining('该源搜索失败'), findsOneWidget);
    expect(find.text('已完成 2/3 个源'), findsOneWidget);
    pending.complete(
      PluginSearchResponse(
        pluginName: '甲',
        data: [SearchItem(name: '合成影片', src: 'https://rules.example/detail')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('合成影片'), findsOneWidget);
    expect(find.textContaining('1 个结果'), findsOneWidget);
    expect(find.text('停止搜索'), findsNothing);
  });

  testWidgets('指定单源搜索与点击影片进入线路分集', (tester) async {
    fixture.store.importRules(fixture.group.id, [uiRule('甲'), uiRule('乙')]);
    final rule = fixture.group.rules.last;
    final requested = <String>[];
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        requested.add(plugin.name);
        return PluginSearchResponse(
          pluginName: plugin.name,
          data: [SearchItem(name: '合成影片', src: 'https://rules.example/detail')],
        );
      },
      roadsLoader: (_, url, {cancelToken}) async => roads(),
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceSearchPage(
          groupId: fixture.group.id,
          controller: fixture.store,
          resolver: resolver,
          initialKeyword: '影片',
          onlyRuleId: rule.id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested, ['乙']);
    await networkTap(tester, find.text('合成影片'));
    expect(find.byType(NetworkSourceEpisodesPage), findsOneWidget);
    expect(find.text('第一集'), findsOneWidget);
    expect(find.text('第二集'), findsOneWidget);
    await networkTap(tester, find.text('线路一'));
    await networkTap(tester, find.text('线路二').last);
    expect(find.text('备用第一集'), findsOneWidget);
    expect(find.text('第二集'), findsNothing);
  });

  testWidgets('普通成员没有播放权限不解析，获得控制权可通过真实 playParty 确认后打开', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('甲'));
    final auth = NetworkTestAuth()..control = false;
    var parsed = 0, opened = 0;
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, url, {cancelToken}) async => roads(),
      streamResolver: (_, url, {required timeout, cancelToken}) async {
        parsed++;
        return stream;
      },
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          resolver: resolver,
          auth: auth,
          room: auth.room.value,
          openPlayer: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await networkTap(tester, find.text('第一集'));
    expect(find.text('无播放控制权限，请联系房主'), findsOneWidget);
    expect(parsed, 0);
    auth.control = true;
    await networkTap(tester, find.text('第二集'));
    expect(parsed, 1);
    expect(opened, 1);
    expect(auth.room.value!.party!.isNetwork, isTrue);
    expect(auth.requests.single['event'], 'play-remote');
    expect(auth.requests.single['referer'], 'https://rules.example/');
    final room = auth.room.value!;
    final session = NetworkPlaybackRegistry.instance.lookup(
      scope: auth.cacheScope(room),
      roomId: room.id,
      roomGeneration: room.data['generation'],
      descriptor: room.party!.descriptor,
    );
    expect(session, isNotNull);
    expect(session!.roadIndex, 0);
    expect(session.episodeIndex, 1);
    expect(session.roads.length, 2);
  });

  testWidgets('解析与房间同步分阶段提示，确认后打开且诊断日志不泄露地址', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('合成阶段规则'));
    final auth = NetworkTestAuth();
    final parsing = Completer<VideoSource>();
    final syncing = Completer<void>();
    var opened = 0;
    VideoLog.instance.clear();
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, url, {cancelToken}) async => roads(),
      streamResolver: (_, url, {required timeout, cancelToken}) =>
          parsing.future,
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          resolver: resolver,
          auth: auth,
          room: auth.room.value,
          partyPlayer: (auth, room, source) async {
            await syncing.future;
            await playParty(auth, room, source);
            // The context is visible before the command returns to the caller.
            final confirmed = auth.room.value!;
            expect(
              NetworkPlaybackRegistry.instance.lookup(
                scope: auth.cacheScope(confirmed),
                roomId: confirmed.id,
                roomGeneration: confirmed.data['generation'],
                descriptor: source.descriptor,
              ),
              isNotNull,
            );
          },
          openPlayer: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一集'));
    await tester.pump();
    expect(find.text('正在解析视频地址…'), findsOneWidget);
    parsing.complete(
      const VideoSource(
        url: 'https://media.example/movie.m3u8?key=synthetic-private',
        offset: 0,
        type: VideoSourceType.online,
      ),
    );
    await tester.pump();
    expect(find.text('正在同步房间播放…'), findsOneWidget);
    expect(opened, 0);
    syncing.complete();
    await tester.pumpAndSettle();
    expect(opened, 1);
    final log = VideoLog.instance.entries.map((e) => e.message).join('\n');
    for (final phase in ['开始解析分集', '解析完成', '发起房间播放', '房间确认成功', '打开播放页']) {
      expect(log, contains(phase));
    }
    expect(log, isNot(contains('synthetic-private')));
    expect(log, isNot(contains('https://')));
  });

  testWidgets('解析途中房间选集变化，不覆盖新影片', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('甲'));
    final auth = NetworkTestAuth();
    final pending = Completer<VideoSource>();
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, url, {cancelToken}) async => roads(),
      streamResolver: (_, url, {required timeout, cancelToken}) =>
          pending.future,
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          resolver: resolver,
          auth: auth,
          room: auth.room.value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一集'));
    await tester.pump();
    final room = auth.room.value!;
    auth.room.value = Room.parse({
      ...room.data,
      'playback': {...room.playback, 'selectionVersion': 9},
    });
    pending.complete(stream);
    await tester.pumpAndSettle();
    expect(auth.requests, isEmpty);
    expect(find.text('房间已切换影片，请重新选择'), findsOneWidget);
  });

  testWidgets('解析途中切房或权限撤销后不发起播放', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('甲'));
    final auth = NetworkTestAuth();
    final pending = Completer<VideoSource>();
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, url, {cancelToken}) async => roads(),
      streamResolver: (_, url, {required timeout, cancelToken}) =>
          pending.future,
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          resolver: resolver,
          auth: auth,
          room: auth.room.value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一集'));
    await tester.pump();
    auth.control = false;
    pending.complete(stream);
    await tester.pumpAndSettle();
    expect(auth.requests, isEmpty);
    expect(find.text('播放权限已变化，请联系房主'), findsOneWidget);
  });

  testWidgets('账号切换后迟到的解析结果不会播放', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('甲'));
    final auth = NetworkTestAuth();
    final pending = Completer<VideoSource>();
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, url, {cancelToken}) async => roads(),
      streamResolver: (_, url, {required timeout, cancelToken}) =>
          pending.future,
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceEpisodesPage(
          hit: hit(),
          controller: fixture.store,
          resolver: resolver,
          auth: auth,
          room: auth.room.value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一集'));
    await tester.pump();
    auth.account = 'account-b';
    await tester.runAsync(() => fixture.store.bind('account-b'));
    pending.complete(stream);
    await tester.pumpAndSettle();
    expect(auth.requests, isEmpty);
    expect(find.textContaining('分组已删除或账号已切换'), findsOneWidget);
  });

  testWidgets('退出搜片页面取消未完成请求，无迟到回调', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('甲'));
    final pending = Completer<PluginSearchResponse>();
    RuleCancelToken? token;
    final resolver = NetworkSourceResolver(
      searcher: (_, keyword, {cancelToken}) {
        token = cancelToken;
        return pending.future;
      },
    );
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceSearchPage(
          groupId: fixture.group.id,
          controller: fixture.store,
          resolver: resolver,
          initialKeyword: '影片',
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(token!.isCancelled, isTrue);
    pending.complete(PluginSearchResponse(pluginName: '甲', data: []));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

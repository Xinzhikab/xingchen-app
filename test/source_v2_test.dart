import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/source_v2_pages.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/source_provider.dart';
import 'package:sw_app/player/player_room_policy.dart';
import 'package:sw_app/theme.dart';

const resourceId = '12345678-1234-1234-1234-123456789abc';
const directoryId = '12345678-1234-1234-1234-123456789abd';
Map<String, dynamic> resource({
  String id = resourceId,
  bool directory = false,
}) => {
  'id': id,
  'provider': 'openlist',
  'title': directory ? '合成目录' : '合成影片',
  'directory': directory,
  'isLive': false,
  'syncOnly': false,
};
Map<String, dynamic> listing() => {
  'success': true,
  'page': 1,
  'total': 2,
  'entries': [resource(), resource(id: directoryId, directory: true)],
};
Map<String, dynamic> providerJson({
  String id = 'openlist',
  String kind = 'openlist',
  List<String> fields = const ['token', 'directoryPassword'],
  List<String> actions = const ['configure', 'browse', 'probe', 'import'],
}) => {
  'id': id,
  'kind': kind,
  'status': 'available',
  'configured': true,
  'credentialFields': fields,
  'ownerActions': actions,
  'features': {
    'browse': kind == 'openlist',
    'import': kind == 'openlist',
    'search': kind == 'kazumi' || kind == 'tvbox',
    'contentSync': kind.endsWith('app'),
    'live': false,
    'playbackMode': 'unavailable',
  },
};

void bind(
  SourceV2Controller model, {
  String scope = 'room-A',
  bool owner = true,
  bool enabled = true,
  bool selectionVoteEnabled = true,
  bool canControl = true,
  int? version = 3,
}) => model.bind(
  scope: scope,
  enabled: enabled,
  owner: owner,
  selectionVoteEnabled: selectionVoteEnabled,
  canControl: canControl,
  selectionVersion: version,
);

void main() {
  for (final provider in ['hongguo-app', 'bilibili-app', 'douyin-feed']) {
    testWidgets('$provider同步入口只读房内同类资源，点击只发投票', (tester) async {
      final calls = <String>[];
      final votes = <String>[];
      final model = SourceV2Controller(
        post: (action, _) async {
          calls.add(action);
          return {
            'success': true,
            'entries': [
              {...resource(), 'provider': provider, 'syncOnly': true},
              {
                ...resource(id: directoryId),
                'provider': 'other-app',
                'syncOnly': true,
                'title': '别类资源',
              },
              {
                ...resource(id: '12345678-1234-1234-1234-123456789abe'),
                'provider': provider,
                'syncOnly': false,
                'title': '非同步资源',
              },
            ],
          };
        },
        propose: (id, _) async {
          votes.add(id);
          return {'success': true};
        },
      );
      addTearDown(model.dispose);
      bind(model);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: SourceV2Page(controller: model, appProvider: provider),
        ),
      );
      await tester.tap(find.text('刷新房间同步内容'));
      await tester.pumpAndSettle();
      expect(find.text('合成影片'), findsOneWidget);
      expect(find.text('别类资源'), findsNothing);
      expect(find.text('非同步资源'), findsNothing);
      await tester.tap(find.text('一起看'));
      await tester.pumpAndSettle();
      expect(calls, ['list']);
      expect(votes, [resourceId]);
      await tester.pumpWidget(const SizedBox.shrink());
      bind(model, enabled: false);
    });
  }

  test('正式成员仅list/resolve；管理来源与发起提案需各自权限', () async {
    final calls = <String>[];
    final votes = <String>[];
    final model = SourceV2Controller(
      post: (action, _) async {
        calls.add(action);
        return action == 'resolve'
            ? {
                'success': true,
                'mode': 'app-sync',
                'provider': 'hongguo',
                'contentId': 'synthetic',
              }
            : listing();
      },
      propose: (id, _) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(model.dispose);
    bind(model, owner: false, canControl: false);
    await model.browse();
    await model.catalog('registered-source');
    await model.probe();
    expect(calls, isEmpty);
    expect(model.code, 'FORBIDDEN');
    await model.list();
    final movie = model.entries.first;
    expect(await model.proposeResource(movie), isFalse);
    expect(await model.resolve(resourceId), isA<SourceAppAuthorization>());
    expect(calls, ['list', 'resolve']);
    expect(votes, isEmpty);
    // 大厅正式成员获服务端control时可提案；不借此开放房主来源管理。
    bind(model, owner: false, canControl: true);
    expect(await model.proposeResource(movie), isTrue);
    bind(model, owner: false, canControl: false);
    expect(await model.proposeResource(movie), isFalse);
    expect(model.entries.first, same(movie));
  });

  testWidgets('非房主页面保留列表，隐藏浏览搜索探测和无控制权提案', (tester) async {
    final model = SourceV2Controller(
      post: (_, _) async => listing(),
      propose: (_, _) async => {'success': true},
    );
    addTearDown(model.dispose);
    bind(model, owner: false, canControl: false);
    Future<void> show({
      bool configuration = false,
      bool catalog = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: SourceV2Page(
            key: UniqueKey(),
            controller: model,
            configuration: configuration,
            catalog: catalog,
          ),
        ),
      );
      await tester.pump();
    }

    await show(configuration: true);
    expect(find.text('探测 OpenList 元数据往返'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await show(catalog: true);
    expect(find.text('搜索已授权来源'), findsNothing);
    expect(find.text('已发现资源'), findsOneWidget);
    await show();
    expect(find.text('浏览房间挂载'), findsNothing);
    await tester.tap(find.text('已发现资源'));
    await tester.pumpAndSettle();
    expect(find.text('合成影片'), findsOneWidget);
    expect(find.text('一起看'), findsNothing);
    final directory = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '合成目录'),
    );
    expect(directory.onTap, isNull);
    bind(model, owner: false, canControl: true);
    await tester.pump();
    expect(find.text('一起看'), findsOneWidget);
    bind(model, owner: false, canControl: false);
    await tester.pump();
    expect(find.text('一起看'), findsNothing);
    expect(find.text('合成影片'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(model, enabled: false);
  });

  for (final voteCapability in <bool?>[null, false]) {
    testWidgets('sourceV2开启且selectionVote=$voteCapability：可浏览探测，投票门即时撤销恢复', (
      tester,
    ) async {
      final actions = <String>[];
      final votes = <String>[];
      final pending = Completer<Map<String, dynamic>>();
      final model = SourceV2Controller(
        post: (action, _) async {
          actions.add(action);
          return action == 'probe'
              ? {
                  'success': true,
                  'reachable': true,
                  'latencyMs': 12,
                  'measurement': 'openlist-metadata',
                }
              : {
                  'success': true,
                  'entries': [
                    {...resource(), 'isLive': true},
                  ],
                };
        },
        propose: (id, _) {
          votes.add(id);
          return votes.length == 1
              ? pending.future
              : Future.value({'success': true});
        },
      );
      addTearDown(model.dispose);
      void capabilities(bool? selectionVote) {
        final room = <String, dynamic>{
          'capabilities': {'sourceV2': true, 'selectionVote': ?selectionVote},
        };
        bind(
          model,
          enabled: roomPlaybackCapability(true, room, 'sourceV2'),
          selectionVoteEnabled: roomPlaybackCapability(
            true,
            room,
            'selectionVote',
          ),
        );
      }

      capabilities(voteCapability);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: SourceV2Page(controller: model, liveOnly: true),
        ),
      );
      await tester.tap(find.text('刷新房间直播'));
      await tester.pumpAndSettle();
      final movie = model.entries.single;
      expect(find.text('合成影片'), findsOneWidget);
      expect(find.text('一起看'), findsNothing);
      expect(model.canPropose, isFalse);
      expect(await model.proposeResource(movie), isFalse);
      await model.probe();
      await tester.pump();
      expect(actions, ['list', 'probe']);
      expect(model.latencyMs, 12);
      expect(votes, isEmpty);

      capabilities(true);
      await tester.pump();
      expect(find.text('一起看'), findsOneWidget);
      final proposal = model.proposeResource(movie);
      capabilities(voteCapability);
      await tester.pump();
      expect(find.text('一起看'), findsNothing);
      expect(await model.proposeResource(movie), isFalse);
      capabilities(true);
      pending.complete({'success': true});
      expect(await proposal, isFalse);
      expect(model.status, isEmpty);
      expect(await model.proposeResource(movie), isTrue);
      expect(votes, [resourceId, resourceId]);

      capabilities(voteCapability);
      await tester.pump();
      expect(model.status, isEmpty);
      expect(find.text('一起看'), findsNothing);
      expect(model.entries.single, same(movie));
      expect(model.latencyMs, 12);
      await tester.pumpWidget(const SizedBox.shrink());
      bind(model, enabled: false);
    });
  }

  testWidgets('房间直播只展示isLive非目录，原样resourceId投票', (tester) async {
    final votes = <String>[];
    final actions = <String>[];
    final model = SourceV2Controller(
      post: (action, _) async {
        actions.add(action);
        return {
          'success': true,
          'entries': [
            resource(),
            {...resource(id: directoryId, directory: true), 'isLive': true},
            {
              ...resource(id: '12345678-1234-1234-1234-123456789abe'),
              'title': '合成房间直播',
              'isLive': true,
            },
          ],
        };
      },
      propose: (id, version) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SourceV2Page(controller: model, liveOnly: true),
      ),
    );
    await tester.tap(find.text('刷新房间直播'));
    await tester.pumpAndSettle();
    expect(find.text('合成影片'), findsNothing);
    expect(find.text('合成目录'), findsNothing);
    expect(find.text('合成房间直播'), findsOneWidget);
    await tester.tap(find.text('一起看'));
    await tester.pumpAndSettle();
    expect(actions, ['list']);
    expect(votes, ['12345678-1234-1234-1234-123456789abe']);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(model, enabled: false);
  });

  test('能力缺失不请求；成员配置被拒绝，其他查询仍可用', () async {
    final calls = <String>[];
    final model = SourceV2Controller(
      post: (action, body) async {
        calls.add(action);
        return listing();
      },
    );
    addTearDown(model.dispose);
    bind(model, enabled: false);
    await model.browse();
    expect(calls, isEmpty);
    expect(model.code, 'SOURCE_NOT_CONFIGURED');
    bind(model, owner: false);
    expect(await model.configure('openlist', {'token': 'synthetic'}), isFalse);
    expect(calls, isEmpty);
    expect(model.code, 'FORBIDDEN');
    await model.list();
    expect(model.entries.length, 2);
  });

  test('浏览仅传不透明ID和分页，搜索仅传provider/query', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final model = SourceV2Controller(
      post: (action, body) async {
        calls.add((action, Map.of(body)));
        return listing();
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await model.browse(entryId: directoryId, page: 2);
    expect(calls.single.$1, 'browse');
    expect(calls.single.$2, {'entryId': directoryId, 'page': 2, 'perPage': 30});
    await model.catalog('registered-source', query: ' 合成 ');
    expect(calls.last.$1, 'catalog');
    expect(calls.last.$2, {'providerId': 'registered-source', 'query': '合成'});
  });

  test('切房和同房重新登录清空，旧响应不能污染新请求', () async {
    final old = Completer<Map<String, dynamic>>();
    var request = 0;
    final model = SourceV2Controller(
      post: (_, _) => ++request == 1 ? old.future : Future.value(listing()),
    );
    addTearDown(model.dispose);
    bind(model);
    final pending = model.list();
    bind(model, scope: 'room-B');
    expect(model.busy, isFalse);
    await model.list();
    expect(model.entries, hasLength(2));
    old.complete({'success': true, 'entries': []});
    await pending;
    expect(model.entries, hasLength(2));
    bind(model, scope: 'room-B-new-login');
    expect(model.entries, isEmpty);
    expect(model.total, 0);
    expect(model.latencyMs, isNull);
  });

  test('凭据仅白名单只写且调用后清空；配置成功不冒报联通', () async {
    Map<String, dynamic>? submitted;
    Map<String, dynamic>? secrets;
    final model = SourceV2Controller(
      post: (_, body) async {
        submitted = body;
        secrets = Map.from(body['credentials']);
        return {
          'success': true,
          'configured': true,
          'platform': 'openlist',
          'credentials': {'token': 'must-never-read-back'},
        };
      },
    );
    addTearDown(model.dispose);
    bind(model);
    expect(
      await model.configure('openlist', {
        'token': 'synthetic',
        'root': '/forbidden',
      }),
      isTrue,
    );
    expect(secrets, {'token': 'synthetic'});
    expect(submitted!.keys, unorderedEquals(['platform', 'credentials']));
    expect(submitted!['credentials'], isEmpty);
    expect(model.status, '配置已提交，尚未探测连通性');
    expect(model.latencyMs, isNull);
    expect(await model.configure('openlist', {'root': '/forbidden'}), isFalse);
    expect(model.code, 'INVALID_INPUT');
  });

  test('元数据探测验证measurement，拒绝假测速与原始异常', () async {
    var measurement = 'openlist-metadata';
    final model = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'reachable': true,
        'latencyMs': 18.5,
        'measurement': measurement,
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await model.probe();
    expect(model.latencyMs, 18.5);
    measurement = 'bandwidth';
    await model.probe();
    expect(model.latencyMs, isNull);
    expect(model.code, 'SOURCE_UPSTREAM_FAILED');
  });

  test('撤权和资源过期失败清空；原始异常不进入状态', () async {
    var code = '';
    final model = SourceV2Controller(
      post: (_, _) async {
        if (code == 'throw') throw StateError('private synthetic URL');
        return code.isEmpty ? listing() : {'success': false, 'code': code};
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await model.list();
    code = 'STALE_SOURCE';
    await model.list();
    expect(model.entries, isEmpty);
    expect(model.code, 'STALE_SOURCE');
    code = 'throw';
    await model.list();
    expect(model.code, 'SOURCE_UPSTREAM_FAILED');
    expect(model.status, isEmpty);
  });

  test('目录不可提案，媒体只提案一次且不resolve，缺版本拒绝', () async {
    final votes = <(String, int)>[];
    final actions = <String>[];
    final pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(
      post: (action, _) async {
        actions.add(action);
        return listing();
      },
      propose: (id, version) {
        votes.add((id, version));
        return pending.future;
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await model.list();
    expect(await model.proposeResource(model.entries.last), isFalse);
    final movie = model.entries.first;
    final proposal = model.proposeResource(movie);
    expect(await model.proposeResource(movie), isFalse);
    expect(votes, [(resourceId, 3)]);
    expect(actions, ['list']);
    pending.complete({'success': true});
    expect(await proposal, isTrue);
    expect(model.status, '已提交一起看提案，等待房间投票');
    bind(model, version: null);
    expect(model.canPropose, isFalse);
    expect(await model.proposeResource(movie), isFalse);
  });

  test('resolve仅接收当前响应，URL严格HTTPS/Unix毫秒/120秒', () async {
    final now = DateTime.utc(2026, 12, 18);
    final good = {
      'mode': 'authorized-direct',
      'url': 'https://media.example/signed',
      'expiresAt': now.millisecondsSinceEpoch + 120000,
    };
    expect(
      SourcePlaybackAuthorization.fromJson(good, now),
      isA<SourceDirectAuthorization>(),
    );
    for (final expiry in [
      now.millisecondsSinceEpoch,
      now.millisecondsSinceEpoch + 120001,
      12.5,
      now.toIso8601String(),
    ]) {
      expect(
        () => SourcePlaybackAuthorization.fromJson({
          ...good,
          'expiresAt': expiry,
        }, now),
        throwsFormatException,
      );
    }
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        ...good,
        'url': 'http://media.example/x',
      }, now),
      throwsFormatException,
    );
    expect(
      SourcePlaybackAuthorization.fromJson({
        'mode': 'app-sync',
        'provider': 'hongguo',
        'contentId': 'synthetic-1',
      }, now),
      isA<SourceAppAuthorization>(),
    );
    final pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(
      post: (_, _) => pending.future,
      now: () => now,
    );
    addTearDown(model.dispose);
    bind(model);
    final resolving = model.resolve(resourceId);
    bind(model, scope: 'room-B');
    pending.complete({'success': true, ...good});
    expect(await resolving, isNull);
  });

  Widget page(SourceV2Controller model, {bool configuration = false}) =>
      MaterialApp(
        theme: buildTheme(),
        home: SourceV2Page(controller: model, configuration: configuration),
      );

  testWidgets('资源10分钟到期主动清空，目录点击只用ID；媒体按钮只发投票', (tester) async {
    final calls = <Map<String, dynamic>>[];
    final votes = <String>[];
    final model = SourceV2Controller(
      post: (action, body) async {
        calls.add(Map.of(body));
        return listing();
      },
      propose: (id, version) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(model.dispose);
    bind(model);
    model.providers = [SourceProvider.fromJson(providerJson())];
    await tester.pumpWidget(page(model));
    expect(find.text('扫描片库范围'), findsNothing);
    await tester.tap(find.text('浏览房间挂载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成目录'));
    await tester.pumpAndSettle();
    expect(calls.last['entryId'], directoryId);
    expect(calls.last.containsKey('path'), isFalse);
    await tester.tap(find.text('一起看'));
    await tester.pumpAndSettle();
    expect(votes, [resourceId]);
    await tester.pump(const Duration(minutes: 10));
    expect(model.entries, isEmpty);
    expect(find.text('合成影片'), findsNothing);
    expect(find.text('上级目录'), findsNothing);
  });

  testWidgets('成员不见凭据；缺能力不见配置及探测按钮', (tester) async {
    final model = SourceV2Controller(post: (_, _) async => listing());
    addTearDown(model.dispose);
    bind(model, owner: false);
    await tester.pumpWidget(page(model, configuration: true));
    expect(find.byType(TextField), findsNothing);
    expect(find.text('提交授权配置'), findsNothing);
    bind(model, enabled: false);
    await tester.pump();
    expect(find.text('探测 OpenList 元数据往返'), findsNothing);
  });

  testWidgets('房主提交即清输入，配置成功只报已提交；切房清未提交凭据', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(
      post: (action, _) => action == 'configure'
          ? pending.future
          : Future.value({
              'success': true,
              'providers': [providerJson()],
            }),
    );
    addTearDown(model.dispose);
    bind(model);
    await tester.pumpWidget(page(model, configuration: true));
    await tester.tap(find.text('刷新授权来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('房间网盘 · openlist').last);
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'synthetic-secret');
    await tester.ensureVisible(find.text('提交授权配置'));
    await tester.tap(find.text('提交授权配置'));
    await tester.pump();
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, isEmpty);
    pending.complete({
      'success': true,
      'configured': true,
      'platform': 'openlist',
      'providerId': 'openlist',
    });
    await tester.pumpAndSettle();
    expect(find.text('配置已提交，请刷新来源状态；尚未探测连通性'), findsOneWidget);
    await tester.enterText(fields.at(1), 'new-synthetic-secret');
    bind(model, scope: 'room-B');
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(model.status, isEmpty);
  });
}

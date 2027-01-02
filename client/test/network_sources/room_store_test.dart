import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/network_sources/network_source_store.dart';

import 'ui_test_support.dart';

void main() {
  final fixture = NetworkUiFixture();
  late Directory cache;
  late NetworkSourceController client;
  late NetworkRoomServer server;
  bool manage = true;
  Future<void> bind({
    String scope = 'account-a/R',
    String room = 'R',
    int generation = 1,
    NetworkGroupsRequest? request,
  }) => client.bindRoom(
    cacheScope: scope,
    roomId: room,
    roomGeneration: generation,
    request: request ?? server.request,
    canManage: () => manage,
  );
  setUp(() async {
    await fixture.setUp();
    cache = await Directory.systemTemp.createTemp('network-room-cache-');
    client = NetworkSourceController(storageDirectory: cache);
    server = NetworkRoomServer(fixture.store);
    manage = true;
  });
  tearDown(() async {
    client.dispose();
    await fixture.tearDown();
    await cache.delete(recursive: true);
  });

  test('空规则短路，按 UTF-8 实际请求体 256 KiB 分片并累加返回计数', () async {
    await bind();
    final before = server.calls.length;
    expect(await client.importRulesAsync(fixture.group.id, []), (
      added: 0,
      updated: 0,
      skipped: 0,
    ));
    expect(server.calls.length, before);
    final payloads = <Map<String, dynamic>>[];
    await bind(
      generation: 2,
      request: (fields, {write = false}) async {
        if (!write) return server.request(fields);
        payloads.add(fields);
        return {
          'success': true,
          'groups': [fixture.group.toJson()],
          'added': 1,
          'updated': 2,
          'skipped': 3,
        };
      },
    );
    final rules = List.generate(
      5,
      (i) => uiRule('规则$i')..searchURL = 'https://rules.example/${'星' * 30000}',
    );
    final counts = await client.importRulesAsync(
      fixture.group.id,
      rules,
      origin: '合成',
    );
    expect(payloads, hasLength(3));
    expect(counts, (added: 3, updated: 6, skipped: 9));
    for (final payload in payloads) {
      expect(
        utf8.encode(jsonEncode(payload)).length,
        lessThanOrEqualTo(256 * 1024),
      );
      expect(payload['origin'], '合成');
    }
    expect(
      [for (final p in payloads) ...(p['plugins'] as List)]
          .map((r) => r['name']),
      rules.map((r) => r.name),
    );
    payloads.clear();
    await client.importRulesAsync(fixture.group.id, [
      uiRule('前'),
      uiRule('超大')..searchURL = 'https://rules.example/${'星' * 100000}',
      uiRule('后'),
    ]);
    expect(payloads, hasLength(3));
    expect((payloads[1]['plugins'] as List).single['name'], '超大');
  });

  test('单规则请求超过 480 KiB 在任何分片发送前拒绝，预检包括 origin 和 JSON 包装', () async {
    await bind();
    final before = server.calls.length;
    for (final oversized in [true, false]) {
      await expectLater(
        client.importRulesAsync(fixture.group.id, [
          uiRule('首条有效'),
          uiRule('边界')
            ..searchURL =
                'https://rules.example/${'星' * (oversized ? 164000 : 163000)}',
        ], origin: oversized ? '合成' : '星' * 1000),
        throwsA(
          isA<NetworkGroupsException>().having(
            (e) => e.code,
            'code',
            'PAYLOAD_TOO_LARGE',
          ),
        ),
      );
      expect(server.calls.length, before);
    }
  });

  test('分片间切换房间或失去管理权限立即停止后续提交', () async {
    for (final switchRoom in [true, false]) {
      manage = true;
      var writes = 0;
      await bind(
        generation: switchRoom ? 2 : 4,
        request: (fields, {write = false}) async {
          if (!write) return server.request(fields);
          writes++;
          return {
            'success': true,
            'groups': [fixture.group.toJson()],
            'added': 1,
          };
        },
      );
      var reacted = false;
      void changed() {
        if (writes != 1 || reacted) return;
        reacted = true;
        if (switchRoom) {
          unawaited(
            bind(
              scope: 'account-b/S',
              room: 'S',
              generation: 3,
              request: (_, {write = false}) async => {
                'success': true,
                'groups': [],
              },
            ),
          );
        } else {
          manage = false;
        }
      }

      client.addListener(changed);
      await expectLater(
        client.importRulesAsync(fixture.group.id, [
          uiRule('前')..searchURL = 'https://rules.example/${'星' * 60000}',
          uiRule('后')..searchURL = 'https://rules.example/${'星' * 60000}',
        ]),
        throwsA(
          isA<NetworkGroupsException>().having(
            (e) => e.code,
            'code',
            switchRoom ? 'STALE_REQUEST' : 'FORBIDDEN',
          ),
        ),
      );
      client.removeListener(changed);
      expect(writes, 1);
    }
  });

  test('首次无缓存静默拉取，所有写操作使用权威全量响应', () async {
    await bind();
    expect(server.calls.single, {'op': 'list', 'write': false});
    expect(client.groups.single.name, '我的影视');
    final group = await client.createGroupAsync(' 新房间组 ');
    expect(group.name, '新房间组');
    expect(server.calls.last, {
      'op': 'createGroup',
      'name': '新房间组',
      'write': true,
    });
    await client.renameGroupAsync(group.id, '重命名');
    expect(client.groupById(group.id)!.name, '重命名');
    final counts = await client.importRulesAsync(group.id, [
      uiRule('甲'),
      uiRule('乙'),
    ], origin: '剪贴板');
    expect(counts, (added: 2, updated: 0, skipped: 0));
    final first = client.groupById(group.id)!.rules.first;
    await client.setRuleEnabledAsync(group.id, first.id, false);
    expect(client.groupById(group.id)!.enabledCount, 1);
    await client.reorderRulesAsync(group.id, 0, 2);
    expect(client.groupById(group.id)!.rules.last.id, first.id);
    expect(
      server.calls.last['ruleIds'],
      client.groupById(group.id)!.rules.map((r) => r.id).toList(),
    );
    await client.removeRuleAsync(group.id, first.id);
    expect(client.groupById(group.id)!.ruleCount, 1);
    expect(jsonDecode(client.exportGroupJson(group.id))['name'], '重命名');
    await client.deleteGroupAsync(group.id);
    expect(client.groupById(group.id), isNull);
    expect(
      client.groups.map((g) => g.toJson()),
      fixture.store.groups.map((g) => g.toJson()),
    );
    expect(
      () => client.createGroup('本地绕过'),
      throwsA(isA<NetworkGroupsException>()),
    );
  });

  test('普通成员可读，所有管理写入在发送前被拒绝', () async {
    await bind();
    manage = false;
    final before = server.calls.length;
    for (final action in <Future<void> Function()>[
      () async {
        await client.createGroupAsync('X');
      },
      () => client.renameGroupAsync(fixture.group.id, 'X'),
      () => client.deleteGroupAsync(fixture.group.id),
      () async {
        await client.importRulesAsync(fixture.group.id, [uiRule('甲')]);
      },
      () => client.setRuleEnabledAsync(fixture.group.id, 'r', false),
      () => client.removeRuleAsync(fixture.group.id, 'r'),
    ]) {
      await expectLater(
        action(),
        throwsA(
          isA<NetworkGroupsException>().having(
            (e) => e.code,
            'code',
            'FORBIDDEN',
          ),
        ),
      );
    }
    expect(server.calls.length, before);
    await client.refresh();
    expect(server.calls.last['op'], 'list');
    expect(client.groups, hasLength(1));
  });

  test('后端 FORBIDDEN / NOT_ALLOWED 不更新快照也不乐观修改', () async {
    await bind();
    final original = client.groups.single.toJson();
    for (final code in ['FORBIDDEN', 'NOT_ALLOWED']) {
      await client.bind(null);
      await bind(
        generation: code == 'FORBIDDEN' ? 2 : 3,
        request: (fields, {write = false}) async =>
            write ? {'success': false, 'code': code} : server.request(fields),
      );
      await expectLater(
        client.renameGroupAsync(fixture.group.id, '不应修改'),
        throwsA(
          isA<NetworkGroupsException>().having((e) => e.code, 'code', code),
        ),
      );
      expect(client.groups.single.toJson(), original);
    }
  });

  test('切房与 A→B→A 屏蔽旧请求，登出立即清空', () async {
    final delayed = Completer<Map<String, dynamic>>();
    final oldBind = bind(request: (_, {write = false}) => delayed.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await bind(
      scope: 'account-b/S',
      room: 'S',
      generation: 2,
      request: (_, {write = false}) async => {'success': true, 'groups': []},
    );
    expect(client.groups, isEmpty);
    await bind(generation: 3);
    delayed.complete({'success': true, 'groups': []});
    await oldBind;
    expect(client.groups.single.name, '我的影视');
    expect(client.roomGeneration, 3);
    await client.bind(null);
    expect(client.groups, isEmpty);
    expect(client.isRoomBound, isFalse);
  });

  test('旧写回包不污染新房间，同房成员独立刷新可见管理员修改', () async {
    await bind();
    final delayed = Completer<Map<String, dynamic>>();
    await bind(
      generation: 2,
      request: (fields, {write = false}) =>
          write ? delayed.future : server.request(fields),
    );
    final writing = client.renameGroupAsync(fixture.group.id, '旧请求');
    await Future<void>.delayed(Duration.zero);
    await bind(
      scope: 'account-b/S',
      room: 'S',
      generation: 3,
      request: (_, {write = false}) async => {'success': true, 'groups': []},
    );
    delayed.complete({
      'success': true,
      'groups': [fixture.group.toJson()],
    });
    await expectLater(writing, throwsA(isA<NetworkGroupsException>()));
    expect(client.groups, isEmpty);
    await bind(generation: 4);
    fixture.store.renameGroup(fixture.group.id, '其他管理员修改');
    await client.refresh();
    expect(client.groups.single.name, '其他管理员修改');
  });

  test('快照按房间缓存，重开立即显示且不自动刷新，有缓存不发 list', () async {
    await bind();
    final originalCalls = server.calls.length;
    await client.bind(null);
    final work = bind(generation: 2);
    expect(client.groups.single.name, '我的影视');
    expect(client.isLoading, isFalse);
    await work;
    expect(server.calls.length, originalCalls);
    final reader = NetworkSourceController(storageDirectory: cache);
    addTearDown(reader.dispose);
    await reader.bindRoom(
      cacheScope: 'account-a/R',
      roomId: 'R',
      roomGeneration: 9,
      request: server.request,
      canManage: () => false,
    );
    expect(reader.groups.single.name, '我的影视');
    expect(server.calls.length, originalCalls);
    await bind(
      scope: 'account-a/S',
      room: 'S',
      generation: 3,
      request: (_, {write = false}) async => {'success': true, 'groups': []},
    );
    expect(client.groups, isEmpty);
  });

  test('刷新请求合并，写入串行，响应丢 groups 不破坏旧快照', () async {
    await bind();
    final delayed = Completer<Map<String, dynamic>>();
    var calls = 0;
    await bind(
      generation: 2,
      request: (_, {write = false}) {
        calls++;
        return delayed.future;
      },
    );
    final a = client.refresh();
    final b = client.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    delayed.complete({
      'success': true,
      'groups': [fixture.group.toJson()],
    });
    await Future.wait([a, b]);
    await client.bind(null);
    await bind(
      generation: 3,
      request: (fields, {write = false}) async =>
          write ? {'success': true} : server.request(fields),
    );
    await expectLater(
      client.renameGroupAsync(fixture.group.id, 'bad'),
      throwsFormatException,
    );
    expect(client.groups.single.name, '我的影视');
  });
  test('刷新途中再次收到房间通知，在旧响应之后补拉最新快照', () async {
    await bind();
    final delayed = Completer<Map<String, dynamic>>();
    var calls = 0;
    await bind(
      generation: 2,
      request: (fields, {write = false}) {
        calls++;
        return calls == 1 ? delayed.future : server.request(fields);
      },
    );
    final first = client.refresh();
    await Future<void>.delayed(Duration.zero);
    final old = client.groups.map((g) => g.toJson()).toList();
    fixture.store.renameGroup(fixture.group.id, '最新房间分组');
    final notified = client.refresh(afterPending: true);
    delayed.complete({'success': true, 'groups': old});
    await Future.wait([first, notified]);
    expect(calls, 2);
    expect(client.groups.single.name, '最新房间分组');
  });
}

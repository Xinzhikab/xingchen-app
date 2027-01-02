import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/network_sources/network_source_group_page.dart';
import 'package:xingchen/sources.dart';
import 'package:xingchen/room_drive.dart';

import 'ui_test_support.dart';

void main() {
  final fixture = NetworkUiFixture();
  setUp(fixture.setUp);
  tearDown(fixture.tearDown);

  testWidgets('真实片源统一列表渲染房间分组，管理员加号可新建并进入详情', (tester) async {
    final auth = NetworkTestAuth()..manager = true;
    final server = NetworkRoomServer(fixture.store);
    auth.networkHandler = server.request;
    final client = NetworkUiFixture();
    await tester.runAsync(client.setUp);
    addTearDown(client.tearDown);
    await tester.runAsync(
      () => client.store.bindRoom(
        cacheScope: auth.cacheScope(auth.room.value!),
        roomId: 'R',
        roomGeneration: 1,
        request: server.request,
        canManage: () => auth.manager,
      ),
    );
    await tester.pumpWidget(
      networkTestApp(
        Scaffold(
          body: SourceTab(
            service: auth,
            networkSourceController: client.store,
            library: false,
            room: auth.room.value,
            preview: null,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的影视'), findsOneWidget);
    expect(find.text('网络片源分组 · 0/0 个源启用'), findsOneWidget);
    expect(find.text('待导入'), findsOneWidget);
    await networkTap(tester, find.byTooltip('添加片源'));
    expect(find.text('网络片源分组'), findsOneWidget);
    expect(find.text('房间共享分组 · 导入 Kazumi 规则'), findsOneWidget);
    await networkTap(tester, find.text('网络片源分组'));
    await tester.enterText(
      find.byKey(const Key('network-group-name')),
      '房间新分组',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('保存'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      client.store.groups.map((g) => g.name),
      contains('房间新分组'),
      reason:
          '${client.store.syncError} / ${server.calls} / ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
    );
    expect(find.byType(NetworkSourceGroupPage), findsOneWidget);
    expect(client.store.groups.map((g) => g.name), contains('房间新分组'));
    expect(
      server.calls.any((f) => f['op'] == 'createGroup' && f['write'] == true),
      isTrue,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('房间新分组'), findsOneWidget);
  });

  testWidgets('普通成员看得到房间分组，菜单可见但详情管理操作禁用', (tester) async {
    final auth = NetworkTestAuth()..control = false;
    final server = NetworkRoomServer(fixture.store);
    final client = NetworkUiFixture();
    await tester.runAsync(client.setUp);
    addTearDown(client.tearDown);
    await tester.runAsync(
      () => client.store.bindRoom(
        cacheScope: auth.cacheScope(auth.room.value!),
        roomId: 'R',
        roomGeneration: 1,
        request: server.request,
        canManage: () => false,
      ),
    );
    await tester.pumpWidget(
      networkTestApp(
        Scaffold(
          body: SourceTab(
            service: auth,
            networkSourceController: client.store,
            library: false,
            room: auth.room.value,
            preview: null,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await networkTap(tester, find.byTooltip('添加片源'));
    final tile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '网络片源分组'),
    );
    expect(tile.enabled, isFalse);
    expect(find.text('仅房主或管理员可管理'), findsOneWidget);
    expect(tile.onTap, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await networkTap(tester, find.text('我的影视'));
    expect(find.byTooltip('导入规则'), findsNothing);
    expect(find.byTooltip('分组更多操作'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('粘贴 JSON / Base64'), findsNothing);
    expect(find.text('等待房主或管理员导入片源规则。'), findsOneWidget);
  });

  testWidgets('房间更新通知刷新一次，普通播放快照不自动刷新', (tester) async {
    final auth = NetworkTestAuth();
    final server = NetworkRoomServer(fixture.store);
    final client = NetworkUiFixture();
    await tester.runAsync(client.setUp);
    addTearDown(client.tearDown);
    await tester.runAsync(
      () => client.store.bindRoom(
        cacheScope: auth.cacheScope(auth.room.value!),
        roomId: 'R',
        roomGeneration: 1,
        request: server.request,
        canManage: () => false,
      ),
    );
    await tester.pumpWidget(
      networkTestApp(
        Scaffold(
          body: SourceTab(
            service: auth,
            networkSourceController: client.store,
            library: false,
            room: auth.room.value,
            preview: null,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final before = server.calls.length;
    fixture.store.renameGroup(fixture.group.id, '房间同步更新');
    await tester.runAsync(() async {
      auth.networkGroupsRevision.value++;
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      find.text('房间同步更新'),
      findsOneWidget,
      reason:
          '${client.store.syncError} / ${server.calls} / ${client.store.groups.map((g) => g.name).toList()}',
    );
    expect(server.calls.length, before + 1);
    auth.room.notifyListeners();
    await tester.pumpAndSettle();
    expect(server.calls.length, before + 1);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('刷新网络片源分组'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(server.calls.length, before + 2);
  });

  for (final lostBinding in [false, true]) {
    testWidgets('恢复没有房间新快照时${lostBinding ? '重建' : '保留'}绑定并刷新分组', (
      tester,
    ) async {
      final auth = NetworkTestAuth();
      final server = NetworkRoomServer(fixture.store);
      auth.networkHandler = server.request;
      final client = NetworkUiFixture();
      await tester.runAsync(client.setUp);
      addTearDown(client.tearDown);
      await tester.pumpWidget(
        networkTestApp(
          Scaffold(
            body: SourceTab(
              service: auth,
              networkSourceController: client.store,
              library: false,
              room: auth.room.value,
              preview: null,
              openLibrary: () {},
              openSources: () {},
              openRoom: () {},
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
      final before = server.calls.length;
      final active = auth.room.value;
      auth.recovering.value = true;
      fixture.store.renameGroup(fixture.group.id, '恢复后的共享分组');
      await tester.pump();
      await tester.runAsync(() async {
        if (lostBinding) await client.store.bind(auth.accountScope);
        auth.recovering.value = false;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pumpAndSettle();
      expect(auth.room.value, same(active));
      expect(client.store.isRoomBound, isTrue);
      expect(find.text('恢复后的共享分组'), findsOneWidget);
      expect(server.calls.length, greaterThan(before));
      final refreshed = server.calls.length;
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('刷新网络片源分组'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(server.calls.length, refreshed + 1);
    });
  }

  testWidgets('RoomDrive 原 network 调用方保留旧入口，新回调进入分组创建', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      networkTestApp(
        Scaffold(
          body: RoomDrive(
            request: (_) async => {},
            owner: true,
            roomId: 'R',
            openLibrary: () => fail('不应进入片库'),
            openNetworkGroupCreate: () => created++,
          ),
        ),
      ),
    );
    await networkTap(tester, find.byTooltip('添加片源'));
    await networkTap(tester, find.text('网络片源分组'));
    expect(created, 1);
  });
}

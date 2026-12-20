import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/admin_console.dart';
import 'package:sw_app/session_admin.dart';

class _SearchAdmin extends SessionAdmin {
  _SearchAdmin() : super(() => 'http://127.0.0.1');
  bool signed = true, reject = false;
  int revision = 1, reads = 0;
  final approved = <String>[];
  final banned = <String>[];
  final deleted = <String>[];
  final limits = <(String, int)>[];
  final accountList = <Map<String, dynamic>>[
    {'username': 'sample-alpha', 'status': 'pending'},
    {'username': 'sample-beta', 'status': 'pending'},
    {'username': 'sample-active', 'status': 'active'},
    {'username': 'sample-banned', 'status': 'banned'},
  ];
  final roomList = <Map<String, dynamic>>[
    {'id': 'LOBBY', 'name': '合成大厅', 'maxUsers': 10},
    {'id': 'ROOM-A', 'name': '合成月亮', 'maxUsers': 10},
    {'id': 'ROOM-B', 'name': '合成星星', 'maxUsers': 20},
    {'id': 'LOCKED', 'name': '合成保护房', 'protected': true},
  ];
  @override
  bool get authenticated => signed;
  @override
  int get identityRevision => revision;
  @override
  Future<Map<String, dynamic>> accounts() async {
    reads++;
    return {'success': !reject, 'accounts': accountList};
  }

  @override
  Future<Map<String, dynamic>> rooms() async {
    reads++;
    return {'success': true, 'rooms': roomList};
  }

  @override
  Future<Map<String, dynamic>> siteSettings({
    String? siteNotice,
    bool? maintenance,
  }) async {
    reads++;
    return {'success': true, 'siteNotice': '', 'maintenance': false};
  }

  @override
  Future<Map<String, dynamic>> approveAccount(String username) async {
    approved.add(username);
    if (reject) return {'success': false};
    accountList.firstWhere((a) => a['username'] == username)['status'] =
        'active';
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> banAccount(String username) async {
    banned.add(username);
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> deleteRoom(String roomId) async {
    deleted.add(roomId);
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> setRoomLimit(String roomId, int maxUsers) async {
    limits.add((roomId, maxUsers));
    roomList.firstWhere((r) => r['id'] == roomId)['maxUsers'] = maxUsers;
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> logout() async {
    signed = false;
    revision++;
    return {'success': true};
  }
}

Widget _page(_SearchAdmin admin, {String server = 'A', double scale = 1}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: AdminConsolePage(admin: admin, server: server),
      ),
    );

Finder _field(String kind) => find.byKey(ValueKey('admin-$kind-search'));

Future<void> _reveal(WidgetTester t, Finder target) async {
  if (target.evaluate().isNotEmpty) {
    await t.ensureVisible(target);
  } else {
    final scroll = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    t.state<ScrollableState>(scroll).position.jumpTo(0);
    await t.pump();
    await t.scrollUntilVisible(target, 150, scrollable: scroll);
  }
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String text) async {
  await _reveal(t, find.text(text));
  await t.tap(find.text(text));
  await t.pumpAndSettle();
}

Future<void> _search(WidgetTester t, String kind, String value) async {
  await _reveal(t, _field(kind));
  await t.enterText(_field(kind), value);
  await t.pumpAndSettle();
}

Future<void> _clear(WidgetTester t, String kind) async {
  final button = find.byTooltip(kind == 'account' ? '清空账号搜索' : '清空房间搜索');
  await _reveal(t, button);
  await t.tap(button);
  await t.pumpAndSettle();
}

Future<void> _count(
  WidgetTester t,
  String kind,
  int visible,
  int loaded,
) async {
  final count = find.byKey(ValueKey('admin-$kind-count'));
  await _reveal(t, count);
  expect(t.widget<Text>(count).data, '当前筛选 $visible / 已加载 $loaded');
}

Future<void> _sort(WidgetTester t, String kind, String order) async {
  final button = find.byKey(ValueKey('admin-$kind-sort'));
  await _reveal(t, button);
  await t.tap(button);
  await t.pumpAndSettle();
  await t.tap(find.widgetWithText(CheckedPopupMenuItem<int>, order));
  await t.pumpAndSettle();
}

Future<void> _expectOrder(WidgetTester t, List<String> labels) async {
  double previous = -double.infinity;
  for (final label in labels) {
    final target = find.text(label);
    await _reveal(t, target);
    final scroll = t.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final position = t.getTopLeft(target).dy + scroll.position.pixels;
    expect(position, greaterThan(previous), reason: label);
    previous = position;
  }
}

void main() {
  testWidgets('账号名与房号三态排序独立且不改变源列表，筛选计数刷新和重置联动', (t) async {
    final admin = _SearchAdmin();
    final accounts = admin.accountList.map((a) => a['username']).toList();
    final rooms = admin.roomList.map((r) => r['id']).toList();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _expectOrder(t, accounts.cast<String>());
    await _expectOrder(t, ['合成大厅', '合成月亮', '合成星星', '合成保护房']);
    await _sort(t, 'account', '升序');
    await _expectOrder(t, [
      'sample-active',
      'sample-alpha',
      'sample-banned',
      'sample-beta',
    ]);
    await _sort(t, 'room', '降序');
    await _expectOrder(t, ['合成星星', '合成月亮', '合成保护房', '合成大厅']);
    await _sort(t, 'account', '降序');
    await _expectOrder(t, [
      'sample-beta',
      'sample-banned',
      'sample-alpha',
      'sample-active',
    ]);
    await _sort(t, 'room', '升序');
    await _expectOrder(t, ['合成大厅', '合成保护房', '合成月亮', '合成星星']);
    expect(admin.reads, reads);
    expect(admin.accountList.map((a) => a['username']), accounts);
    expect(admin.roomList.map((r) => r['id']), rooms);
    await _tap(t, '仅看待审');
    await _search(t, 'account', 'sample-');
    await _tap(t, '仅看可调整人数房间');
    await _search(t, 'room', 'ROOM-');
    await _count(t, 'account', 2, 4);
    await _count(t, 'room', 2, 4);
    await _tap(t, '刷新管理数据');
    await _expectOrder(t, ['sample-beta', 'sample-alpha']);
    await _expectOrder(t, ['合成月亮', '合成星星']);
    await _tap(t, '重置账号筛选');
    await _expectOrder(t, accounts.cast<String>());
    await _count(t, 'room', 2, 4);
    await _expectOrder(t, ['合成月亮', '合成星星']);
    await _tap(t, '重置房间筛选');
    await _expectOrder(t, ['合成大厅', '合成月亮', '合成星星', '合成保护房']);
    for (final kind in ['account', 'room']) {
      await _sort(t, kind, '降序');
      await _sort(t, kind, '默认原序');
    }
    await _expectOrder(t, accounts.cast<String>());
    await _expectOrder(t, ['合成大厅', '合成月亮', '合成星星', '合成保护房']);
  });

  testWidgets('排序后批准封号删房和人数确认提交对应目标', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _sort(t, 'account', '降序');
    Future<void> action(String label, String button) async {
      await _reveal(t, find.text(label));
      final row = find
          .ancestor(of: find.text(label), matching: find.byType(Column))
          .first;
      final target = find.descendant(
        of: row,
        matching: find.widgetWithText(TextButton, button),
      );
      await _reveal(t, target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await action('sample-beta', '批准');
    expect(find.textContaining('目标：sample-beta。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.approved, ['sample-beta']);
    await action('sample-alpha', '封号');
    expect(find.textContaining('目标：sample-alpha。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.banned, ['sample-alpha']);
    await _sort(t, 'room', '降序');
    await action('合成星星', '删房');
    expect(find.textContaining('目标：ROOM-B。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.deleted, ['ROOM-B']);
    await action('合成月亮', '调整人数上限');
    expect(find.textContaining('房号：ROOM-A。'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('room-limit-input')), '7');
    await _tap(t, '确认执行');
    expect(admin.limits, [('ROOM-A', 7)]);
  });

  testWidgets('320两倍字排序空态刷新保留，换身份换服登出清除且旧确认失效', (t) async {
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin, scale: 2));
    await t.pumpAndSettle();
    for (final change in ['identity', 'server', 'logout']) {
      for (final kind in ['account', 'room']) {
        await _sort(t, kind, '降序');
        await _search(t, kind, 'missing');
        await _count(t, kind, 0, 4);
      }
      await _tap(t, '刷新账号列表');
      for (final kind in ['account', 'room']) {
        final button = find.byKey(ValueKey('admin-$kind-sort'));
        await _reveal(t, button);
        expect(t.widget<PopupMenuButton<int>>(button).initialValue, 2);
        await _clear(t, kind);
      }
      if (change == 'identity') {
        await _search(t, 'account', 'beta');
        await _tap(t, '批准');
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
        await _tap(t, '确认执行');
        expect(admin.approved, isEmpty);
      } else if (change == 'server') {
        await t.pumpWidget(_page(admin, server: 'B', scale: 2));
        await t.pumpWidget(_page(admin, scale: 2));
      } else {
        await _tap(t, '退出管理员');
        admin.signed = true;
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
      }
      await t.pumpAndSettle();
      await _tap(t, '刷新管理数据');
      for (final kind in ['account', 'room']) {
        final button = find.byKey(ValueKey('admin-$kind-sort'));
        await _reveal(t, button);
        expect(t.widget<PopupMenuButton<int>>(button).initialValue, 0);
        await _count(t, kind, 4, 4);
      }
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('封禁和保护筛选复用判断、互斥、搜索计数与独立重置', (t) async {
    final admin = _SearchAdmin();
    admin.accountList.add({'username': 'flag-banned', 'banned': true});
    admin.roomList.first['id'] = 'lobby';
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _tap(t, '仅看待审');
    await _tap(t, '仅看封禁');
    await _count(t, 'account', 2, 5);
    await _reveal(t, find.text('仅看待审'));
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看待审')).selected,
      isFalse,
    );
    expect(find.text('封号'), findsNothing);
    await _search(t, 'account', 'flag');
    await _count(t, 'account', 1, 5);
    await _tap(t, '仅看可调整人数房间');
    await _tap(t, '仅看受保护');
    await _count(t, 'room', 2, 4);
    await _reveal(t, find.text('仅看可调整人数房间'));
    expect(
      t
          .widget<FilterChip>(find.widgetWithText(FilterChip, '仅看可调整人数房间'))
          .selected,
      isFalse,
    );
    expect(find.text('删房'), findsNothing);
    expect(find.text('调整人数上限'), findsNothing);
    await _search(t, 'room', '保护房');
    await _count(t, 'room', 1, 4);
    expect(admin.reads, reads);
    await _tap(t, '刷新管理数据');
    await _count(t, 'account', 1, 5);
    await _count(t, 'room', 1, 4);
    await _tap(t, '重置账号筛选');
    await _count(t, 'account', 5, 5);
    await _count(t, 'room', 1, 4);
    await _tap(t, '仅看封禁');
    await _tap(t, '仅看待审');
    await _count(t, 'account', 2, 5);
    await _reveal(t, find.text('仅看封禁'));
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看封禁')).selected,
      isFalse,
    );
    await _tap(t, '重置房间筛选');
    await _count(t, 'room', 4, 4);
    await _count(t, 'account', 2, 5);
    await _tap(t, '仅看受保护');
    await _tap(t, '仅看可调整人数房间');
    await _count(t, 'room', 2, 4);
    await _reveal(t, find.text('仅看受保护'));
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看受保护')).selected,
      isFalse,
    );
    expect(admin.banned, isEmpty);
    expect(admin.deleted, isEmpty);
    expect(admin.limits, isEmpty);
  });

  testWidgets('封禁保护空态刷新与身份清理，320两倍字无溢出', (t) async {
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final admin = _SearchAdmin();
    admin.accountList.removeLast();
    admin.roomList.removeWhere(
      (r) => r['id'] == 'LOBBY' || r['protected'] == true,
    );
    await t.pumpWidget(_page(admin, scale: 2));
    await t.pumpAndSettle();
    await _tap(t, '仅看封禁');
    await _count(t, 'account', 0, 3);
    await _reveal(t, find.text('暂无封禁账号'));
    await _tap(t, '刷新账号列表');
    await _count(t, 'account', 0, 3);
    await _tap(t, '仅看受保护');
    await _count(t, 'room', 0, 2);
    await _reveal(t, find.text('暂无受保护房间'));
    await _tap(t, '刷新房间列表');
    await _count(t, 'room', 0, 2);
    for (final change in ['identity', 'server', 'logout']) {
      if (change == 'identity') {
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
      } else if (change == 'server') {
        await t.pumpWidget(_page(admin, server: 'B', scale: 2));
        await t.pumpWidget(_page(admin, scale: 2));
      } else {
        await _tap(t, '退出管理员');
        admin.signed = true;
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
      }
      await t.pumpAndSettle();
      await _tap(t, '刷新管理数据');
      await _count(t, 'account', 3, 3);
      await _count(t, 'room', 2, 2);
      for (final label in ['仅看封禁', '仅看受保护']) {
        await _reveal(t, find.text(label));
        expect(
          t.widget<FilterChip>(find.widgetWithText(FilterChip, label)).selected,
          isFalse,
        );
        await _tap(t, label);
      }
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('两区重置独立且普通房筛选随刷新权限与计数联动', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _search(t, 'account', 'beta');
    await _tap(t, '仅看待审');
    await _search(t, 'room', 'ROOM-B');
    await _tap(t, '仅看可调整人数房间');
    await _count(t, 'room', 1, 4);
    await _tap(t, '重置账号筛选');
    await _count(t, 'account', 4, 4);
    await _count(t, 'room', 1, 4);
    await _reveal(t, _field('account'));
    expect(t.widget<TextField>(_field('account')).controller!.text, isEmpty);
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看待审')).selected,
      isFalse,
    );
    await _search(t, 'account', 'alpha');
    await _tap(t, '仅看待审');
    await _tap(t, '重置房间筛选');
    await _count(t, 'room', 4, 4);
    await _count(t, 'account', 1, 4);
    await _reveal(t, _field('room'));
    expect(t.widget<TextField>(_field('room')).controller!.text, isEmpty);
    await _tap(t, '仅看可调整人数房间');
    await _count(t, 'room', 2, 4);
    await _search(t, 'room', 'lobby');
    await _count(t, 'room', 0, 4);
    await _reveal(t, find.text('无匹配房间'));
    expect(admin.reads, reads);
    await _tap(t, '刷新房间列表');
    await _count(t, 'room', 0, 4);
    await _count(t, 'account', 1, 4);
    await _clear(t, 'room');
    admin.roomList.firstWhere((r) => r['id'] == 'ROOM-B')['protected'] = true;
    await _tap(t, '刷新管理数据');
    await _count(t, 'room', 1, 4);
    await _reveal(t, find.text('合成月亮'));
    expect(find.text('合成星星'), findsNothing);
    await _tap(t, '调整人数上限');
    expect(find.textContaining('房号：ROOM-A。'), findsOneWidget);
    await _tap(t, '取消');
    expect(admin.limits, isEmpty);
    await _tap(t, '重置房间筛选');
    await _count(t, 'room', 4, 4);
    expect(admin.deleted, isEmpty);
  });

  testWidgets('普通房空态刷新和身份清除，320两倍字重置无溢出', (t) async {
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final admin = _SearchAdmin();
    admin.roomList.removeWhere((r) => r['id'].toString().startsWith('ROOM-'));
    await t.pumpWidget(_page(admin, scale: 2));
    await t.pumpAndSettle();
    await _tap(t, '仅看可调整人数房间');
    await _count(t, 'room', 0, 2);
    await _reveal(t, find.text('暂无可调整人数的房间'));
    await _tap(t, '刷新房间列表');
    await _count(t, 'room', 0, 2);
    await _tap(t, '重置房间筛选');
    await _count(t, 'room', 2, 2);
    await _search(t, 'account', 'missing');
    await _tap(t, '仅看待审');
    await _tap(t, '重置账号筛选');
    await _count(t, 'account', 4, 4);
    for (final change in ['identity', 'server', 'logout']) {
      await _tap(t, '仅看可调整人数房间');
      if (change == 'identity') {
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
      } else if (change == 'server') {
        await t.pumpWidget(_page(admin, server: 'B', scale: 2));
        await t.pumpWidget(_page(admin, scale: 2));
      } else {
        await _tap(t, '退出管理员');
        admin.signed = true;
        admin.revision++;
        await t.pumpWidget(_page(admin, scale: 2));
      }
      await t.pumpAndSettle();
      await _tap(t, '刷新管理数据');
      await _count(t, 'room', 2, 2);
      await _reveal(t, find.text('仅看可调整人数房间'));
      expect(
        t
            .widget<FilterChip>(find.widgetWithText(FilterChip, '仅看可调整人数房间'))
            .selected,
        isFalse,
      );
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('筛选计数以已加载列表为总数，搜索清空与待审组合实时联动', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _count(t, 'account', 4, 4);
    await _count(t, 'room', 4, 4);
    await _search(t, 'account', 'sample-a');
    await _count(t, 'account', 2, 4);
    await _tap(t, '仅看待审');
    await _count(t, 'account', 1, 4);
    await _search(t, 'account', 'active');
    await _count(t, 'account', 0, 4);
    await _clear(t, 'account');
    await _count(t, 'account', 2, 4);
    await _tap(t, '仅看待审');
    await _count(t, 'account', 4, 4);
    await _search(t, 'room', 'ROOM-');
    await _count(t, 'room', 2, 4);
    await _search(t, 'room', '月亮');
    await _count(t, 'room', 1, 4);
    await _search(t, 'room', 'missing');
    await _count(t, 'room', 0, 4);
    await _clear(t, 'room');
    await _count(t, 'room', 4, 4);
    expect(admin.reads, reads);
  });

  testWidgets('无匹配空态刷新保留搜索待审，成功更新分子分母，拒绝后可重试', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _search(t, 'account', 'new');
    await _tap(t, '仅看待审');
    await _search(t, 'room', 'new');
    await _count(t, 'account', 0, 4);
    await _count(t, 'room', 0, 4);
    final reads = admin.reads;
    admin.accountList.addAll([
      {'username': 'new-pending', 'status': 'pending'},
      {'username': 'new-active', 'status': 'active'},
    ]);
    admin.roomList.add({'id': 'NEW-ROOM', 'name': '合成新房'});
    admin.reject = true;
    await _tap(t, '刷新账号列表');
    expect(admin.reads, reads + 1);
    await _count(t, 'account', 0, 4);
    await _count(t, 'room', 0, 4);
    admin.reject = false;
    await _tap(t, '刷新房间列表');
    expect(admin.reads, reads + 4);
    await _count(t, 'account', 1, 6);
    await _count(t, 'room', 1, 5);
    await _reveal(t, _field('account'));
    expect(t.widget<TextField>(_field('account')).controller!.text, 'new');
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看待审')).selected,
      isTrue,
    );
    await _reveal(t, _field('room'));
    expect(t.widget<TextField>(_field('room')).controller!.text, 'new');
  });

  testWidgets('已加载空列表与暂无待审空态均可就地刷新恢复', (t) async {
    final admin = _SearchAdmin();
    admin.accountList.clear();
    admin.roomList.clear();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _count(t, 'account', 0, 0);
    await _reveal(t, find.text('暂无已加载账号'));
    await _count(t, 'room', 0, 0);
    await _reveal(t, find.text('暂无已加载房间'));
    admin.accountList.add({'username': 'new-active', 'status': 'active'});
    await _tap(t, '刷新账号列表');
    await _tap(t, '仅看待审');
    await _count(t, 'account', 0, 1);
    await _reveal(t, find.text('暂无待审账号'));
    admin.accountList.add({'username': 'new-pending', 'status': 'pending'});
    admin.roomList.add({'id': 'NEW-ROOM', 'name': '合成新房'});
    await _tap(t, '刷新账号列表');
    await _count(t, 'account', 1, 2);
    await _count(t, 'room', 1, 1);
  });

  testWidgets('账号搜索只筛已授权账号，与待审组合且清空恢复，无额外读取', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _search(t, 'account', '  SAMPLE-A  ');
    expect(find.text('sample-alpha'), findsOneWidget);
    expect(find.text('sample-active'), findsOneWidget);
    expect(find.text('sample-beta'), findsNothing);
    await _tap(t, '仅看待审');
    expect(find.text('sample-alpha'), findsOneWidget);
    expect(find.text('sample-active'), findsNothing);
    await _search(t, 'account', 'active');
    expect(find.text('无匹配账号'), findsOneWidget);
    await _clear(t, 'account');
    expect(find.text('sample-alpha'), findsOneWidget);
    expect(find.text('sample-beta'), findsOneWidget);
    expect(find.text('sample-active'), findsNothing);
    await _tap(t, '仅看待审');
    await _reveal(t, find.text('sample-active'));
    expect(find.text('sample-active'), findsOneWidget);
    await _search(t, 'account', 'never-authorized');
    expect(find.text('无匹配账号'), findsOneWidget);
    expect(admin.reads, reads);
  });

  testWidgets('房间按房号或房名搜索，空态与清空恢复，不读取或改变账号筛选', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    final reads = admin.reads;
    await _search(t, 'account', 'beta');
    await _search(t, 'room', ' room-b ');
    expect(find.text('合成星星'), findsOneWidget);
    expect(find.text('合成月亮'), findsNothing);
    await _search(t, 'room', '月亮');
    expect(find.text('合成月亮'), findsOneWidget);
    expect(find.text('合成星星'), findsNothing);
    await _search(t, 'room', 'never-authorized');
    expect(find.text('无匹配房间'), findsOneWidget);
    await _clear(t, 'room');
    await _reveal(t, find.text('合成月亮'));
    expect(find.text('合成月亮'), findsOneWidget);
    await _reveal(t, find.text('合成星星'));
    expect(find.text('合成星星'), findsOneWidget);
    await _reveal(t, _field('account'));
    expect(t.widget<TextField>(_field('account')).controller!.text, 'beta');
    expect(admin.reads, reads);
  });

  testWidgets('搜索结果保留大厅和显式保护房权限，已封号无写入口', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _search(t, 'account', 'banned');
    expect(find.text('已封禁'), findsOneWidget);
    expect(find.text('封号'), findsNothing);
    expect(find.text('批准'), findsNothing);
    for (final query in ['lobby', '保护房']) {
      await _search(t, 'room', query);
      expect(find.text('受保护房间'), findsOneWidget);
      expect(find.text('删房'), findsNothing);
      expect(find.text('调整人数上限'), findsNothing);
    }
    expect(admin.deleted, isEmpty);
    expect(admin.limits, isEmpty);
  });

  testWidgets('筛选后批准封号删房及限额确认保持动作与真实目标，失败可重试', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _search(t, 'account', 'alpha');
    await _tap(t, '批准');
    expect(find.textContaining('目标：sample-alpha。'), findsOneWidget);
    await _tap(t, '取消');
    expect(admin.approved, isEmpty);
    await _search(t, 'account', 'beta');
    admin.reject = true;
    await _tap(t, '批准');
    expect(find.textContaining('目标：sample-beta。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.approved, ['sample-beta']);
    admin.reject = false;
    await _tap(t, '批准');
    await _tap(t, '确认执行');
    expect(admin.approved, ['sample-beta', 'sample-beta']);
    await _tap(t, '封号');
    expect(find.textContaining('目标：sample-beta。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.banned, ['sample-beta']);
    await _search(t, 'room', 'room-a');
    await _tap(t, '删房');
    expect(find.textContaining('目标：ROOM-A。'), findsOneWidget);
    await _tap(t, '取消');
    expect(admin.deleted, isEmpty);
    await _search(t, 'room', '星星');
    await _tap(t, '删房');
    expect(find.textContaining('目标：ROOM-B。'), findsOneWidget);
    await _tap(t, '确认执行');
    expect(admin.deleted, ['ROOM-B']);
    await _tap(t, '调整人数上限');
    expect(find.textContaining('ROOM-B'), findsWidgets);
    await t.enterText(find.byKey(const ValueKey('room-limit-input')), '7');
    await _tap(t, '确认执行');
    expect(admin.limits, [('ROOM-B', 7)]);
    await _reveal(t, find.text('房号 ROOM-B · 上限 7 人'));
    expect(find.text('房号 ROOM-B · 上限 7 人'), findsOneWidget);
  });

  testWidgets('身份变化和A到B到A切服清空两类搜索，旧确认不发送', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    Future<void> verifyCleared() async {
      await _count(t, 'account', 0, 0);
      await _count(t, 'room', 0, 0);
      await _tap(t, '刷新管理数据');
      await _count(t, 'account', 4, 4);
      await _count(t, 'room', 4, 4);
      for (final kind in ['account', 'room']) {
        await _reveal(t, _field(kind));
        expect(t.widget<TextField>(_field(kind)).controller!.text, isEmpty);
      }
      await _reveal(t, find.text('仅看待审'));
      expect(
        t.widget<FilterChip>(find.widgetWithText(FilterChip, '仅看待审')).selected,
        isFalse,
      );
    }

    await _search(t, 'room', 'room-b');
    await _search(t, 'account', 'beta');
    await _tap(t, '仅看待审');
    await _tap(t, '批准');
    admin.revision++;
    await t.pumpWidget(_page(admin));
    await _tap(t, '确认执行');
    expect(admin.approved, isEmpty);
    await verifyCleared();
    await _search(t, 'account', 'alpha');
    await _search(t, 'room', 'room-a');
    await _tap(t, '删房');
    await t.pumpWidget(_page(admin, server: 'B'));
    await t.pumpWidget(_page(admin));
    await _tap(t, '确认执行');
    expect(admin.deleted, isEmpty);
    await verifyCleared();
    await _search(t, 'account', 'beta');
    await _search(t, 'room', '星星');
    await _tap(t, '退出管理员');
    expect(find.byKey(const ValueKey('admin-account-search')), findsNothing);
    admin.signed = true;
    admin.revision++;
    await t.pumpWidget(_page(admin));
    await verifyCleared();
  });

  testWidgets('授权列表刷新仍按当前搜索和待审筛选，不补入列表外结果', (t) async {
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin));
    await t.pumpAndSettle();
    await _search(t, 'account', 'beta');
    await _tap(t, '仅看待审');
    await _search(t, 'room', 'room-b');
    admin.accountList.removeWhere((a) => a['username'] == 'sample-beta');
    admin.roomList.removeWhere((r) => r['id'] == 'ROOM-B');
    await _tap(t, '刷新管理数据');
    await _reveal(t, _field('account'));
    expect(find.text('无匹配账号'), findsOneWidget);
    await _reveal(t, _field('room'));
    expect(find.text('无匹配房间'), findsOneWidget);
    expect(admin.approved, isEmpty);
    expect(admin.deleted, isEmpty);
  });

  testWidgets('320宽两倍字体搜索清空和确认关闭恢复不溢出', (t) async {
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final admin = _SearchAdmin();
    await t.pumpWidget(_page(admin, scale: 2));
    await t.pumpAndSettle();
    await _search(t, 'account', 'sample-beta' * 12);
    expect(find.text('无匹配账号'), findsOneWidget);
    await _count(t, 'account', 0, 4);
    await _tap(t, '刷新账号列表');
    await _count(t, 'account', 0, 4);
    expect(t.takeException(), isNull);
    await _clear(t, 'account');
    await _search(t, 'account', 'beta');
    await _tap(t, '批准');
    expect(t.takeException(), isNull);
    await _tap(t, '取消');
    await _search(t, 'room', '合成星星' * 12);
    expect(find.text('无匹配房间'), findsOneWidget);
    await _count(t, 'room', 0, 4);
    await _tap(t, '刷新房间列表');
    await _count(t, 'room', 0, 4);
    expect(t.takeException(), isNull);
    await _clear(t, 'room');
    await _search(t, 'room', 'room-b');
    await _tap(t, '调整人数上限');
    expect(t.takeException(), isNull);
    await _tap(t, '取消');
    await _reveal(t, _field('room'));
    expect(t.widget<TextField>(_field('room')).controller!.text, 'room-b');
    expect(admin.limits, isEmpty);
    expect(t.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/admin_console.dart';
import 'package:sw_app/session_admin.dart';

class FakeAdmin extends SessionAdmin {
  FakeAdmin() : super(() => 'http://127.0.0.1');
  bool signed = true, approved = false, reject = false;
  int revision = 1, approvals = 0, invites = 0, limits = 0, reads = 0;
  int maxUsers = 9;
  Completer<Map<String, dynamic>>? pendingInvite;
  Completer<Map<String, dynamic>>? pendingApproval;
  Map<String, dynamic>? inviteResponse;
  bool ignoreLimitWrite = false;
  @override
  bool get authenticated => signed;
  @override
  int get identityRevision => revision;
  @override
  Future<Map<String, dynamic>> accounts() async {
    reads++;
    return {
      'success': true,
      'accounts': [
        {
          'username': 'synthetic-pending',
          'status': approved ? 'active' : 'pending',
        },
        {'username': 'synthetic-active', 'status': 'active'},
        {'username': 'synthetic-banned', 'status': 'banned'},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> rooms() async => {
    'success': true,
    'rooms': [
      {'id': 'LOBBY', 'maxUsers': 9},
      {'id': 'SYNTHETIC', 'name': '合成房间', 'maxUsers': maxUsers},
    ],
  };
  @override
  Future<Map<String, dynamic>> siteSettings({
    String? siteNotice,
    bool? maintenance,
  }) async => {'success': true, 'siteNotice': '', 'maintenance': false};
  @override
  Future<Map<String, dynamic>> approveAccount(String username) async {
    approvals++;
    if (pendingApproval != null) return pendingApproval!.future;
    if (reject) return {'success': false};
    approved = true;
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> generateInvite(String kind) async {
    invites++;
    if (pendingInvite != null) return pendingInvite!.future;
    if (reject) return {'success': false};
    return inviteResponse ?? invite(kind);
  }

  static Map<String, dynamic> invite(String kind) => {
    'success': true,
    'kind': kind,
    'code': List.filled(64, 'a').join(),
    'expiresAt': DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
  };
  @override
  Future<Map<String, dynamic>> setRoomLimit(String roomId, int maxUsers) async {
    limits++;
    if (reject) return {'success': false};
    if (!ignoreLimitWrite) this.maxUsers = maxUsers;
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> logout() async {
    signed = false;
    revision++;
    return {'success': true};
  }
}

Widget page(FakeAdmin admin, {String server = 'A', double scale = 1}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: AdminConsolePage(admin: admin, server: server),
      ),
    );
Future<void> reveal(WidgetTester t, Finder target, {double delta = 200}) async {
  if (target.evaluate().isNotEmpty) {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    return;
  }
  t
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position
      .jumpTo(0);
  await t.pump();
  await t.scrollUntilVisible(
    target,
    delta,
    scrollable: find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await t.pumpAndSettle();
}

Future<void> tapText(WidgetTester t, String label) async {
  await reveal(t, find.text(label));
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('待审筛选、取消无请求、批准读回且失败可重试', (t) async {
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '仅看待审');
    expect(find.text('synthetic-active'), findsNothing);
    await tapText(t, '批准');
    expect(admin.approvals, 0);
    expect(find.textContaining('synthetic-pending'), findsWidgets);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(admin.approvals, 0);
    admin.reject = true;
    await tapText(t, '批准');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.approvals, 1);
    admin.reject = false;
    await tapText(t, '批准');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.approvals, 2);
    expect(admin.reads, greaterThan(1));
    expect(find.text('批准'), findsNothing);
    expect(find.text('暂无待审账号'), findsOneWidget);
  });

  testWidgets('两类码用途有效期、仅显式复制、失败清旧结果、退出清理', (t) async {
    final copies = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '生成注册码');
    expect(copies.isEmpty, isTrue);
    await reveal(t, find.byKey(const ValueKey('invite-code')));
    expect(find.textContaining('有效期至'), findsOneWidget);
    await tapText(t, '复制注册码');
    expect(copies.length, 1);
    expect(copies.single == FakeAdmin.invite('register')['code'], isTrue);
    admin.reject = true;
    await tapText(t, '生成建房码');
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
    admin.reject = false;
    await tapText(t, '生成建房码');
    await reveal(t, find.text('复制建房码'));
    expect(find.text('复制建房码'), findsOneWidget);
    expect(copies.length, 1);
    await tapText(t, '退出管理员');
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
  });

  testWidgets('生成防重复、切服A到B到A及退出重登迟到结果丢弃', (t) async {
    final admin = FakeAdmin()..pendingInvite = Completer();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '生成注册码');
    await t.tap(find.text('生成注册码'));
    await t.pump();
    expect(admin.invites, 1);
    await t.pumpWidget(page(admin, server: 'B'));
    await t.pumpWidget(page(admin));
    admin.pendingInvite!.complete(FakeAdmin.invite('register'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
    admin.pendingInvite = Completer();
    await tapText(t, '生成注册码');
    admin.revision++;
    await t.pumpWidget(page(admin));
    admin.pendingInvite!.complete(FakeAdmin.invite('register'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
  });

  testWidgets('上限严格整数校验、确认取消、拒绝重试、服务端读回和大厅保护', (t) async {
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '调整人数上限');
    final input = find.byKey(const ValueKey('room-limit-input'));
    for (final value in ['', '0', '10001', '1.5', '-2', '1e2']) {
      await t.enterText(input, value);
      await t.tap(find.text('确认执行'));
      await t.pumpAndSettle();
      expect(admin.limits, 0);
      expect(find.text('请输入 1～10000 的整数'), findsOneWidget);
    }
    await t.enterText(input, '1');
    expect(find.textContaining('SYNTHETIC'), findsWidgets);
    expect(find.textContaining('不主动移出'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(admin.limits, 0);
    admin.reject = true;
    await tapText(t, '调整人数上限');
    await t.enterText(input, '10000');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.limits, 1);
    admin.reject = false;
    await tapText(t, '调整人数上限');
    await t.enterText(input, '1');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.maxUsers, 1);
    await reveal(t, find.text('房号 SYNTHETIC · 上限 1 人'));
    expect(find.text('房号 SYNTHETIC · 上限 1 人'), findsOneWidget);
    expect(find.text('调整人数上限'), findsOneWidget);
  });

  testWidgets('批准与限额旧身份旧站确认不发送', (t) async {
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '批准');
    admin.revision++;
    await t.pumpWidget(page(admin));
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.approvals, 0);
    await tapText(t, '刷新管理数据');
    await tapText(t, '调整人数上限');
    await t.enterText(find.byKey(const ValueKey('room-limit-input')), '2');
    await t.pumpWidget(page(admin, server: 'B'));
    await t.pumpWidget(page(admin));
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(admin.limits, 0);
  });

  testWidgets('320宽两倍字体管理操作不溢出', (t) async {
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(page(FakeAdmin(), scale: 2));
    await t.pumpAndSettle();
    await tapText(t, '批准');
    expect(t.takeException(), isNull);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    await tapText(t, '调整人数上限');
    expect(t.takeException(), isNull);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    await tapText(t, '生成注册码');
    await reveal(t, find.byKey(const ValueKey('invite-code')));
    expect(t.takeException(), isNull);
  });

  testWidgets('生成拒绝无效用途秒级时间及过期码，到期自动清除', (t) async {
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    for (final response in [
      {...FakeAdmin.invite('create')},
      {...FakeAdmin.invite('register'), 'expiresAt': 2000000000},
      {...FakeAdmin.invite('register'), 'code': 'invalid'},
    ]) {
      admin.inviteResponse = response;
      await tapText(t, '生成注册码');
      expect(find.byKey(const ValueKey('invite-code')), findsNothing);
    }
    admin.inviteResponse = {
      ...FakeAdmin.invite('register'),
      'expiresAt': DateTime.now()
          .add(const Duration(seconds: 3))
          .millisecondsSinceEpoch,
    };
    await tapText(t, '生成注册码');
    await reveal(t, find.byKey(const ValueKey('invite-code')));
    expect(find.byKey(const ValueKey('invite-code')), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
    expect(find.text('复制注册码'), findsNothing);
  });

  testWidgets('身份失效即清可见码，新身份不接旧批准响应且防重复', (t) async {
    final admin = FakeAdmin();
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '生成注册码');
    await reveal(t, find.byKey(const ValueKey('invite-code')));
    admin.signed = false;
    admin.revision++;
    await t.pumpWidget(page(admin));
    expect(find.byKey(const ValueKey('invite-code')), findsNothing);
    admin.signed = true;
    admin.revision++;
    await t.pumpWidget(page(admin));
    await tapText(t, '刷新管理数据');
    admin.pendingApproval = Completer();
    await tapText(t, '批准');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    await t.tap(find.text('批准'));
    await t.pumpAndSettle();
    expect(admin.approvals, 1);
    admin.revision++;
    await t.pumpWidget(page(admin));
    admin.pendingApproval!.complete({'success': true});
    await t.pumpAndSettle();
    expect(find.text('管理员操作已确认'), findsNothing);
    expect(find.text('synthetic-pending'), findsNothing);
  });

  testWidgets('人数上限读回不一致不声称保存成功', (t) async {
    final admin = FakeAdmin()..ignoreLimitWrite = true;
    await t.pumpWidget(page(admin));
    await t.pumpAndSettle();
    await tapText(t, '调整人数上限');
    await t.enterText(find.byKey(const ValueKey('room-limit-input')), '2');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    await reveal(t, find.text('人数上限读回不一致，请刷新后核实'));
    expect(find.text('人数上限读回不一致，请刷新后核实'), findsOneWidget);
    expect(admin.maxUsers, 9);
  });
}

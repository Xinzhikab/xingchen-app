import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/admin_console.dart';
import 'package:sw_app/screens/site_notice.dart';
import 'package:sw_app/session_admin.dart';

class _Admin extends SessionAdmin {
  _Admin() : super(() => 'http://127.0.0.1');
  bool signed = false;
  bool accept = true;
  bool maintenance = true;
  int bans = 0, deletes = 0;
  @override
  bool get authenticated => signed;
  @override
  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
  }) async {
    signed = accept;
    return {'success': accept};
  }

  @override
  Future<Map<String, dynamic>> accounts() async => {
    'success': signed,
    'accounts': [
      {
        'username': 'synthetic-active',
        'status': bans > 0 ? 'banned' : 'active',
      },
      {'username': 'synthetic-banned', 'status': 'banned'},
    ],
  };
  @override
  Future<Map<String, dynamic>> rooms() async => {
    'success': signed,
    'rooms': [
      {'id': 'LOBBY'},
      {'id': 'SYNTHETIC'},
    ],
  };
  @override
  Future<Map<String, dynamic>> siteSettings({
    String? siteNotice,
    bool? maintenance,
  }) async {
    if (maintenance != null) this.maintenance = maintenance;
    return {
      'success': signed,
      'siteNotice': '合成站点公告',
      'maintenance': this.maintenance,
    };
  }

  @override
  Future<Map<String, dynamic>> banAccount(String username) async {
    bans++;
    return {'success': signed};
  }

  @override
  Future<Map<String, dynamic>> deleteRoom(String roomId) async {
    deletes++;
    return {'success': signed};
  }

  @override
  Future<Map<String, dynamic>> logout() async {
    signed = false;
    return {'success': true};
  }
}

class _DelayedAdmin extends _Admin {
  final reply = Completer<Map<String, dynamic>>();
  int roomReads = 0;
  @override
  Future<Map<String, dynamic>> accounts() => reply.future;
  @override
  Future<Map<String, dynamic>> rooms() {
    roomReads++;
    return super.rooms();
  }
}

void main() {
  testWidgets('切服后同名地址也不能接受旧管理数据或确认旧目标', (tester) async {
    final delayed = _DelayedAdmin()..signed = true;
    Widget page(SessionAdmin admin, String server) => MaterialApp(
      home: AdminConsolePage(admin: admin, server: server),
    );
    await tester.pumpWidget(page(delayed, 'A'));
    await tester.pumpWidget(page(delayed, 'B'));
    await tester.pumpWidget(page(delayed, 'A'));
    delayed.reply.complete({
      'success': true,
      'accounts': [
        {'username': 'old-target'},
      ],
    });
    await tester.pumpAndSettle();
    expect(delayed.roomReads, 0);
    expect(find.text('old-target'), findsNothing);
    final admin = _Admin()..signed = true;
    await tester.pumpWidget(page(admin, 'A'));
    await tester.tap(find.text('刷新管理数据'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('封号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('封号'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(admin, 'B'));
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();
    expect(admin.bans, 0);
  });

  testWidgets('独立管理员拒绝可重试、维护可解除、封号删房确认前无请求', (tester) async {
    final admin = _Admin()..accept = false;
    await tester.pumpWidget(
      MaterialApp(
        home: AdminConsolePage(admin: admin, server: 'synthetic'),
      ),
    );
    Future<void> login() async {
      await tester.enterText(find.byType(TextField).at(0), 'synthetic-admin');
      await tester.enterText(find.byType(TextField).at(1), 'synthetic-secret');
      await tester.tap(find.text('管理员登录'));
      await tester.pumpAndSettle();
    }

    await login();
    expect(find.text('请求未成功，请验证独立管理员身份后重试'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byType(TextField).at(1))
          .controller!
          .text
          .isEmpty,
      isTrue,
    );
    expect(find.text('封号'), findsNothing);
    admin.accept = true;
    await login();
    await tester.scrollUntilVisible(
      find.text('已封禁'),
      150,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('已封禁'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('受保护房间'),
      150,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('受保护房间'), findsOneWidget);
    expect(find.text('封号'), findsOneWidget);
    await tester.ensureVisible(find.text('封号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('封号'));
    await tester.pumpAndSettle();
    expect(admin.bans, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(admin.bans, 0);
    await tester.tap(find.text('封号'));
    await tester.pumpAndSettle();
    expect(find.textContaining('synthetic-active。'), findsOneWidget);
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();
    expect(admin.bans, 1);
    expect(find.text('封号'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('删房'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('删房'), findsOneWidget);
    await tester.tap(find.text('删房'));
    await tester.pumpAndSettle();
    expect(admin.deletes, 0);
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();
    expect(admin.deletes, 1);
    await tester.ensureVisible(find.text('维护模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('维护模式'));
    await tester.pumpAndSettle();
    expect(admin.maintenance, isTrue);
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();
    expect(admin.maintenance, isFalse);
    await tester.scrollUntilVisible(
      find.text('退出管理员'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('退出管理员'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出管理员'));
    await tester.pumpAndSettle();
    expect(admin.authenticated, isFalse);
    expect(find.text('已退出独立管理员'), findsOneWidget);
    expect(find.text('管理员登录'), findsOneWidget);
    await login();
    expect(admin.authenticated, isTrue);
    expect(find.text('退出管理员'), findsOneWidget);
  });

  testWidgets('公共公告失败重试、限行展开、空公告不占首屏', (tester) async {
    var calls = 0;
    final key = GlobalKey<SiteNoticePanelState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteNoticePanel(
            key: key,
            server: 'synthetic',
            fetch: () async {
              calls++;
              if (calls == 1) return {'success': false};
              return {
                'success': true,
                'siteNotice': calls == 2 ? '合成公告' * 35 : '',
                'maintenance': false,
              };
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试配置'));
    await tester.pumpAndSettle();
    expect(find.text('展开公告'), findsOneWidget);
    await tester.tap(find.text('展开公告'));
    await tester.pumpAndSettle();
    expect(find.text('收起公告'), findsOneWidget);
    await key.currentState!.refresh();
    await tester.pumpAndSettle();
    expect(find.text('站点公告'), findsNothing);
  });

  testWidgets('无公告到推送公告再清空无需重复拉取，多行短公告可展开', (tester) async {
    var fetches = 0;
    Widget panel(String notice) => MaterialApp(
      home: Scaffold(
        body: SiteNoticePanel(
          server: 'synthetic',
          liveNotice: notice,
          liveMaintenance: false,
          fetch: () async {
            fetches++;
            return {'success': true, 'siteNotice': ''};
          },
        ),
      ),
    );
    await tester.pumpWidget(panel(''));
    await tester.pumpAndSettle();
    expect(find.text('站点公告'), findsNothing);
    await tester.pumpWidget(panel('甲\n乙\n丙\n丁'));
    expect(find.text('站点公告'), findsOneWidget);
    expect(find.text('展开公告'), findsOneWidget);
    await tester.tap(find.text('展开公告'));
    await tester.pump();
    final notice = tester.widget<Text>(find.text('甲\n乙\n丙\n丁'));
    expect(notice.maxLines, isNull);
    await tester.pumpWidget(panel(''));
    expect(find.text('站点公告'), findsNothing);
    expect(fetches, 1);
  });

  testWidgets('站点公告切服迟到响应不可显示', (tester) async {
    final late = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteNoticePanel(server: 'A', fetch: () => late.future),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteNoticePanel(
            server: 'B',
            fetch: () async => {'success': true, 'siteNotice': '合成新站公告'},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    late.complete({'success': true, 'siteNotice': '旧站公告'});
    await tester.pumpAndSettle();
    expect(find.text('旧站公告'), findsNothing);
    expect(find.text('合成新站公告'), findsOneWidget);
  });

  testWidgets('公共配置版本已过期静默忽略并保留新推送', (tester) async {
    final late = Completer<Map<String, dynamic>>();
    Widget panel(String text) => MaterialApp(
      home: Scaffold(
        body: SiteNoticePanel(
          server: 'A',
          fetch: () => late.future,
          liveNotice: text,
          liveMaintenance: false,
        ),
      ),
    );
    await tester.pumpWidget(panel(''));
    await tester.pumpWidget(panel('合成最新公告'));
    late.complete({'success': false, 'code': 'STALE_REQUEST'});
    await tester.pumpAndSettle();
    expect(find.text('合成最新公告'), findsOneWidget);
    expect(find.text('配置暂不可用，请重试'), findsNothing);
  });
}

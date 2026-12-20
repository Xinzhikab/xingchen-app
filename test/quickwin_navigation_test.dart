import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/admin_console.dart';
import 'package:sw_app/screens/growth.dart';
import 'package:sw_app/screens/home.dart';
import 'package:sw_app/home_tab.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/screens/room_management.dart';
import 'package:sw_app/session_admin.dart';
import 'package:sw_app/update_service.dart';
import 'package:sw_app/widgets.dart';

class _NarrowAdmin extends SessionAdmin {
  _NarrowAdmin() : super(() => 'synthetic');
  @override
  bool get authenticated => true;
  @override
  Future<Map<String, dynamic>> accounts() async => {
    'success': true,
    'accounts': [],
  };
  @override
  Future<Map<String, dynamic>> rooms() async => {'success': true, 'rooms': []};
  @override
  Future<Map<String, dynamic>> siteSettings({
    String? siteNotice,
    bool? maintenance,
  }) async => {'success': true, 'siteNotice': '', 'maintenance': false};
}

void main() {
  late Directory storage;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    storage = await Directory.systemTemp.createTemp('app05-quickwin-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => storage.path);
    SharedPreferences.setMockInitialValues({'update_auto_check': false});
    await UpdateService.I.ensureLoaded();
    await UpdateService.I.setAutoCheckEnabled(false);
    // 片库的磁盘读取放在真实异步区，且仅可读本测试新建的空目录。
    await LibraryStore.I.load();
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    await storage.delete(recursive: true);
  });

  testWidgets('首次我的到收藏登记片库，离开后再次定位保持真实路由', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(onLogout: () {}, onChangeServer: () {}),
      ),
    );
    expect(find.byType(LibraryScreen, skipOffstage: false), findsNothing);
    tester
        .widget<CapsuleTabBar>(find.byType(CapsuleTabBar))
        .onChanged(HomeTab.profile);
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen, skipOffstage: false), findsNothing);
    await tester.ensureVisible(find.text('我的收藏'));
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).initialSection,
      'favorites',
    );
    tester
        .widget<CapsuleTabBar>(find.byType(CapsuleTabBar))
        .onChanged(HomeTab.profile);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('我的收藏'));
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibraryScreen>(find.byType(LibraryScreen)).initialSection,
      'favorites',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('320宽两倍字管理与成长新页面可滚动且不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Widget wrap(Widget page) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: page,
    );
    await tester.pumpWidget(
      wrap(AdminConsolePage(admin: _NarrowAdmin(), server: 'synthetic')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      wrap(
        GrowthPage(
          scope: 'A',
          enabled: true,
          action: (_) async => {
            'success': true,
            'profile': {'level': 1, 'xp': 0, 'checkedIn': false},
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      wrap(
        RoomManagementPage(
          scope: 'A',
          enabled: true,
          username: 'owner',
          room: const {'owner': 'owner'},
          users: const [
            {'username': 'member'},
          ],
          action: (_, {username, text}) async => {'success': false},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

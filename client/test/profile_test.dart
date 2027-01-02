import 'package:xingchen/drive_cache.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';

void main() {
  test('清除仅影响当前账号房间的两种角色列表', () async {
    final own = DriveCache('a', '1', true).key,
        member = DriveCache('a', '1', false).key,
        other = DriveCache('b', '1', false).key,
        second = DriveCache('a', '2', true).key;
    SharedPreferences.setMockInitialValues({
      for (final k in [
        own,
        member,
        other,
        second,
        'login',
        'room',
        'library.local.a',
      ])
        k: 'kept',
    });
    await DriveCache.clearRoom('a', '1');
    expect((await SharedPreferences.getInstance()).getKeys(), {
      other,
      second,
      'login',
      'room',
      'library.local.a',
    });
  });
  test('没有缓存时清理仍成功且保留账号和房间数据', () async {
    SharedPreferences.setMockInitialValues({
      'login': 'saved',
      'room': 'ROOM1',
      'library.local.account': 'catalog',
    });
    await expectLater(DriveCache.clearRoom('account', 'ROOM1'), completes);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'login', 'room', 'library.local.account'});
    expect(prefs.getString('login'), 'saved');
    expect(prefs.getString('room'), 'ROOM1');
  });
  test('续播偏好重载与账号隔离', () async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackPreferences('a').save(false);
    await (await SharedPreferences.getInstance()).reload();
    expect(await PlaybackPreferences('a').read(), false);
    expect(await PlaybackPreferences('b').read(), true);
  });
  testWidgets('窄屏我的页与完整设置往返，偏好开关只在设置页出现', (t) async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackPreferences('profile-test').save(false);
    await t.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(room: null, join: () {}, activity: (_) {}),
        ),
      ),
    );
    expect(find.byType(LiquidSwitchTile), findsNothing);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    await t.scrollUntilVisible(find.text('完整设置'), 220);
    await Scrollable.ensureVisible(
      t.element(find.text('完整设置')),
      alignment: .35,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('完整设置').hitTestable());
    await t.pumpAndSettle();
    expect(find.text('自动续播'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('网络诊断'),
      240,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('网络诊断'), findsOneWidget);
    expect(find.text('清除当前房间片源缓存'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.byType(LiquidSwitchTile), findsNothing);
    expect(await PlaybackPreferences('profile-test').read(), isFalse);
    expect(t.takeException(), isNull);
  });
}

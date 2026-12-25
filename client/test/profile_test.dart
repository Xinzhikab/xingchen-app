import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/settings_page.dart';

void main() {
  test('续播偏好重载与账号隔离', () async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackPreferences('a').save(false);
    await (await SharedPreferences.getInstance()).reload();
    expect(await PlaybackPreferences('a').read(), false);
    expect(await PlaybackPreferences('b').read(), true);
  });
  testWidgets('窄屏我的和设置往返', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(room: null, join: () {}, activity: (_) {}),
        ),
      ),
    );
    await t.tap(find.text('设置'));
    await t.pumpAndSettle();
    for (final title in ['自动续播', '网络诊断', '清除片源缓存', '应用版本']) {
      expect(find.text(title), findsOneWidget);
    }
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('退出登录'), findsOneWidget);
  });
}

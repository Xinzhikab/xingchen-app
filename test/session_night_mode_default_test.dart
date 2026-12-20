import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool previousTheme;

  setUp(() => previousTheme = AppThemeColor.nightMode);
  tearDown(() => AppThemeColor.nightMode = previousTheme);

  for (final saved in <bool?>[null, false, true]) {
    test('load night mode preserves preference $saved and synchronizes theme', () async {
      SharedPreferences.setMockInitialValues(
        saved == null ? {} : {'night_mode': saved},
      );
      final expected = saved ?? true;
      AppThemeColor.nightMode = !expected;
      final session = AppSession.forTesting();
      addTearDown(session.dispose);

      await session.loadPrefs();

      expect(session.nightMode, expected);
      expect(AppThemeColor.nightMode, expected);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getBool('night_mode'), saved);
      expect(preferences.containsKey('night_mode'), saved != null);
    });
  }

  test('default dark allows manual light and dark choices', () async {
    SharedPreferences.setMockInitialValues({});
    final session = AppSession.forTesting();
    addTearDown(session.dispose);
    await session.loadPrefs();

    session.setNightMode(false);
    expect(session.nightMode, isFalse);
    expect(AppThemeColor.nightMode, isFalse);
    expect((await SharedPreferences.getInstance()).getBool('night_mode'), isFalse);

    session.setNightMode(true);
    expect(session.nightMode, isTrue);
    expect(AppThemeColor.nightMode, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('night_mode'), isTrue);
  });
}

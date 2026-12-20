import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/app_visual_preferences.dart';
import 'package:sw_app/screens/festival_palette_setting.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppThemeColor.setFestival(FestivalPalette.off);
    AppThemeColor.select(1);
  });
  testWidgets('节日配色覆盖基础色，关闭时显示最新基础色', (tester) async {
    final prefs = AppVisualPreferences.forTesting();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FestivalPaletteSetting(preferences: prefs)),
      ),
    );
    await tester.tap(find.text('新春红'));
    await tester.pumpAndSettle();
    expect(AppThemeColor.primary, const Color(0xffb93045));
    expect(AppThemeColor.index, 1);
    AppThemeColor.select(6);
    expect(AppThemeColor.primary, const Color(0xffb93045));
    await tester.tap(find.text('跟随基础色'));
    await tester.pumpAndSettle();
    expect(AppThemeColor.primary, AppThemeColor.palette[6]);
  });
  test('重载恢复选择，损坏的本机值回退基础色', () async {
    final prefs = AppVisualPreferences.forTesting();
    await prefs.setFestival(FestivalPalette.winter);
    AppThemeColor.setFestival(FestivalPalette.off);
    await AppVisualPreferences.forTesting().load();
    expect(AppThemeColor.festival, FestivalPalette.winter);
    SharedPreferences.setMockInitialValues({'festival_palette': 123});
    await AppVisualPreferences.forTesting().load();
    expect(AppThemeColor.festival, FestivalPalette.off);
    expect(AppThemeColor.index, 1);
  });
}

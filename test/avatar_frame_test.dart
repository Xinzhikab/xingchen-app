import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_visual_preferences.dart';
import 'package:sw_app/screens/avatar_frame.dart';

void main() {
  testWidgets('本机选框立即预览，重建偏好后可恢复，也能关闭', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = AppVisualPreferences.forTesting();
    await prefs.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AvatarFrameSetting(preferences: prefs),
              FramedAvatar(preferences: prefs, child: const CircleAvatar()),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.auto_awesome), findsNothing);
    await tester.tap(find.text('星芒'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.auto_awesome), findsWidgets);
    final restored = AppVisualPreferences.forTesting();
    await restored.load();
    expect(restored.frame.value, AvatarFrame.stars);
    await tester.tap(find.text('无框'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.auto_awesome), findsNothing);
    expect(prefs.frame.value, AvatarFrame.none);
  });

  test('未知偏好安全回退，快速切换保留最后一项', () async {
    SharedPreferences.setMockInitialValues({'avatar_frame': 'unknown'});
    final prefs = AppVisualPreferences.forTesting();
    await prefs.load();
    expect(prefs.frame.value, AvatarFrame.none);
    await Future.wait([
      prefs.setFrame(AvatarFrame.stars),
      prefs.setFrame(AvatarFrame.moon),
    ]);
    final restored = AppVisualPreferences.forTesting();
    await restored.load();
    expect(restored.frame.value, AvatarFrame.moon);
  });
}

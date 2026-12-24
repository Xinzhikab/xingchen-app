import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sw_app/main.dart';

void main() {
  testWidgets('启动页进入四个导航页', (tester) async {
    await tester.pumpWidget(const SwApp());
    expect(find.text('星辰'), findsOneWidget);
    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('首页'), findsNWidgets(2));
    expect(find.text('片库'), findsOneWidget);
    expect(find.text('房间'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);

    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    expect(find.text('片库页面占位'), findsOneWidget);
  });
}

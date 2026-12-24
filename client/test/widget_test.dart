import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sw_app/main.dart';

void main() {
  testWidgets('登录页校验账号密码并进入主界面', (tester) async {
    await tester.pumpWidget(const SwApp());

    expect(find.text('登录房间'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);

    await tester.tap(find.text('登录'));
    await tester.pump();
    expect(find.text('请输入账号或邮箱'), findsOneWidget);
    expect(find.text('请输入密码'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'demo-user');
    await tester.enterText(find.byType(TextFormField).at(1), 'demo-password');
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('房间'), findsNWidgets(2));
    expect(find.text('片库'), findsOneWidget);
    expect(find.text('片源'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
  });

  testWidgets('密码可以切换显示状态', (tester) async {
    await tester.pumpWidget(const SwApp());
    final passwordField = find.byType(EditableText).at(1);

    expect(tester.widget<EditableText>(passwordField).obscureText, isTrue);
    await tester.tap(find.byTooltip('显示密码'));
    await tester.pump();
    expect(tester.widget<EditableText>(passwordField).obscureText, isFalse);
  });
}

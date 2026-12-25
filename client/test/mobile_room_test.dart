import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/room_dialog.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';

void main() {
  testWidgets('手机窄屏入房模式与空值校验', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: RoomDialog())));
    await t.pumpAndSettle();
    await t.tap(find.text('加入'));
    await t.pumpAndSettle();
    expect(find.text('请输入房间号'), findsOneWidget);
    await t.tap(find.text('口令'));
    await t.pumpAndSettle();
    expect(find.text('邀请口令'), findsOneWidget);
    await t.tap(find.text('创建'));
    await t.pumpAndSettle();
    expect(find.text('房间名称'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('手机首页长房号、成员名单和房主', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final room = Room.parse({
      'id': 'ABCDEFG123456789123456789',
      'ownerUsername': 'Alex',
      'users': [
        {'username': 'Alex'},
      ],
    });
    AuthService.instance.room.value = room;
    addTearDown(() => AuthService.instance.room.value = null);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomHomePage(
            room: room,
            isAuthenticated: true,
            onJoinRoom: () {},
            onCardTap: () {},
            onLogin: () {},
          ),
        ),
      ),
    );
    final recovering = AuthService.instance.recovering;
    addTearDown(() => recovering.value = false);
    recovering.value = true;
    await t.pump();
    expect(find.text('正在重连…'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == const Color(0xFF9CA3AF),
      ),
      findsOneWidget,
    );
    expect(find.text('1 人在线'), findsOneWidget);
    recovering.value = false;
    await t.pump();
    expect(find.text('正在重连…'), findsNothing);
    expect(find.text('1 人在线'), findsOneWidget);
    await t.tap(find.text('房间成员'));
    await t.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('房主'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

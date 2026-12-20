import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/home.dart';
import 'package:sw_app/screens/home_room_panel.dart';
import 'package:sw_app/screens/notifications.dart';
import 'package:sw_app/screens/profile.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/update_service.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'update_auto_check': false});
    await UpdateService.I.ensureLoaded();
    await UpdateService.I.setAutoCheckEnabled(false);
  });
  test('房型来自当前房间，未知或空房不能默认为情侣房', () {
    expect(isCoupleHomeRoom({}), isFalse);
    expect(isCoupleHomeRoom({'type': 'ordinary'}), isFalse);
    expect(isCoupleHomeRoom({'type': 'couple'}), isTrue);
    expect(isCoupleHomeRoom({'template': 'couple'}), isTrue);
    expect(isCoupleHomeRoom({'type': 'ordinary', 'template': 'couple'}), isFalse);
  });

  testWidgets('普通房展示当前成员与公告，进入按钮可执行', (tester) async {
    var entered = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeRoomPanel(
      room: const {'id': 'SYNTH_A', 'type': 'ordinary',
        'marqueeEnabled': true, 'marqueeText': '合成公告 A'},
      members: const [{'username': 'synthetic-a'}, {'username': 'synthetic-b'}],
      onEnter: () => entered++,
    ))));
    expect(find.text('2 人在线'), findsOneWidget);
    expect(tester.widgetList<UserAvatar>(find.byType(UserAvatar)).map((w) => w.displayName), containsAll(['synthetic-a', 'synthetic-b']));
    expect(find.text('合成公告 A'), findsOneWidget);
    await tester.tap(find.text('进入房间'));
    expect(entered, 1);
  });

  testWidgets('普通房投票引导只认可协商后的当前房间能力，不展示投票结果', (tester) async {
    for (final fixture in [
      (negotiated: false, capability: true, enabled: false),
      (negotiated: true, capability: null, enabled: false),
      (negotiated: true, capability: false, enabled: false),
      (negotiated: true, capability: 'true', enabled: false),
      (negotiated: true, capability: true, enabled: true),
    ]) {
      var entered = 0;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeRoomPanel(
        room: {'id': 'SYNTH_A', 'type': 'ordinary',
          'capabilities': {'selectionVote': fixture.capability},
          'activeVote': {'id': 'synthetic-vote'}},
        members: const [], roomEventEnvelopeEnabled: fixture.negotiated,
        onEnter: () => entered++,
      ))));
      expect(find.text('本房有换片投票，进入房间查看'), fixture.enabled ? findsOneWidget : findsNothing);
      expect(find.text('去投票'), fixture.enabled ? findsOneWidget : findsNothing);
      expect(find.text('进入房间查看换片方式'), fixture.enabled ? findsNothing : findsOneWidget);
      expect(find.text('投票状态暂未接入'), findsNothing);
      expect(find.textContaining('已投'), findsNothing);
      await tester.tap(find.text('进入房间'));
      expect(entered, 1);
    }
  });

  testWidgets('切换快照后不残留旧房成员公告', (tester) async {
    Widget panel(Map<String, dynamic> room, List<Map<String, dynamic>> users) =>
      MaterialApp(home: Scaffold(body: HomeRoomPanel(
        room: room, members: users, onEnter: () {},
      )));
    await tester.pumpWidget(panel(
      {'id': 'A', 'type': 'ordinary', 'marqueeEnabled': true, 'marqueeText': 'A 私有公告'},
      [{'username': 'A 私有成员'}],
    ));
    await tester.pumpWidget(panel({'id': 'B', 'type': 'couple'}, []));
    expect(find.text('A 私有公告'), findsNothing);
    expect(find.text('A 私有成员'), findsNothing);
    expect(tester.widgetList<UserAvatar>(find.byType(UserAvatar)).any((w) => w.displayName == 'A 私有成员'), isFalse);
    expect(find.text('成员状态暂未同步'), findsOneWidget);
    expect(find.text('暂无可显示的公告'), findsOneWidget);
  });

  testWidgets('未入房时没有可执行的进入按钮', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomeRoomPanel(
      room: {}, members: [], onEnter: null,
    ))));
    expect(find.text('尚未进入房间，请从上方选择房间'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('我的旧账户操作迁入设置后换服与退出仍实际可达', (tester) async {
    var changed = 0;
    var loggedOut = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProfileScreen(
      onLogout: () => loggedOut++, onChangeServer: () => changed++,
    ))));
    expect(find.text('更换服务器'), findsNothing);
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('账号与安全'), findsOneWidget);
    await tester.tap(find.text('账号与安全'));
    await tester.pumpAndSettle();
    expect(find.text('修改密码'), findsOneWidget);
    expect(find.text('登录设备管理'), findsOneWidget);
    await tester.tap(find.text('更换服务器'));
    await tester.pumpAndSettle();
    expect(changed, 1);
    await tester.tap(find.text('账号与安全'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(loggedOut, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('房间浮层取消及失败均保留当前房间，允许再次打开', (tester) async {
    final s = AppSession.I;
    final room = s.roomState;
    final rooms = s.onlineRooms;
    final users = s.users;
    final partner = s.couplePartner;
    final error = s.lastError;
    s.roomState = {'id': 'SYNTH_A', 'name': '合成房 A', 'type': 'ordinary'};
    s.onlineRooms = [];
    s.users = [];
    // 普通房即使账号有伴侣，也不应显示跨房伴侣状态或强制绑定。
    s.couplePartner = 'synthetic-partner';
    addTearDown(() {
      s.roomState = room;
      s.onlineRooms = rooms;
      s.users = users;
      s.couplePartner = partner;
      s.lastError = error;
    });
    await tester.pumpWidget(MaterialApp(home: HomeScreen(
      onLogout: () {}, onChangeServer: () {},
    )));
    expect(find.text('先找到 TA'), findsNothing);
    expect(find.text('情侣空间'), findsNothing);
    await tester.tap(find.text('合成房 A'));
    await tester.pumpAndSettle();
    expect(find.text('切换房间'), findsOneWidget);
    Navigator.of(tester.element(find.text('切换房间'))).pop();
    await tester.pumpAndSettle();
    expect(s.roomState['id'], 'SYNTH_A');
    await tester.tap(find.text('合成房 A'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'SYNTH_B');
    await tester.tap(find.text('切换'));
    await tester.pumpAndSettle();
    // 未连接的合成会话应拒绝切换，不进入播放器，不覆盖当前快照。
    expect(s.roomState['id'], 'SYNTH_A');
    expect(find.text('操作未成功，请核对房号、码类别、有效期和访问权限后重试'), findsOneWidget);
    Navigator.of(tester.element(find.text('切换房间'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成房 A'));
    await tester.pumpAndSettle();
    expect(find.text('切换房间'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  for (final type in ['ordinary', 'couple']) {
    testWidgets('我的按 $type 展示记录且无下载和旧管理归档入口', (tester) async {
      final s = AppSession.I;
      final room = s.roomState;
      final me = s.me;
      final history = s.history;
      final stats = s.coupleStats;
      final partner = s.couplePartner;
      final partnerProfile = s.couplePartnerProfile;
      s.roomState = {'id': 'SYNTH', 'type': type};
      s.me = {'username': 'synthetic'};
      s.history = [];
      s.coupleStats = {};
      s.couplePartner = 'synthetic-partner';
      s.couplePartnerProfile = {'roomId': 'SYNTH', 'online': true};
      addTearDown(() {
        s.roomState = room;
        s.me = me;
        s.history = history;
        s.coupleStats = stats;
        s.couplePartner = partner;
        s.couplePartnerProfile = partnerProfile;
      });
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProfileScreen(
        onLogout: () {}, onChangeServer: () {},
      ))));
      expect(find.text('我们的记录'), type == 'couple' ? findsOneWidget : findsNothing);
      // 未获本房角色的普通成员不能看到管理入口。
      expect(find.text('房间管理'), findsNothing);
      expect(find.text('房间信息'), type == 'ordinary' ? findsOneWidget : findsNothing);
      expect(find.text('弹幕与聊天归档'), findsNothing);
      expect(find.text('修改密码'), findsNothing);
      expect(find.text('更换服务器'), findsNothing);
      expect(find.text('退出登录'), findsNothing);
      expect(find.text('我的收藏'), findsOneWidget);
      final savedAction = find.ancestor(of: find.text('我的收藏'), matching: find.byType(InkWell)).first;
      expect(tester.widget<InkWell>(savedAction).onTap, isNull);
      final awardAction = find.ancestor(of: find.text('等级与签到'), matching: find.byType(InkWell)).first;
      expect(tester.widget<InkWell>(awardAction).onTap, isNull);
      expect(find.text('—'), findsWidgets);
      expect(find.byTooltip('设置'), findsOneWidget);
      if (type == 'ordinary') {
        await tester.ensureVisible(find.text('房间信息'));
        await tester.tap(find.text('房间信息'));
        await tester.pumpAndSettle();
        expect(find.text('仅本房房主及房管可管理；公告对所有成员可见'), findsOneWidget);
        expect(find.text('发布公告'), findsNothing);
        expect(find.text('禁言'), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('通知'));
      await tester.pumpAndSettle();
      expect(find.text('通知').hitTestable(), findsOneWidget);
      await tester.tap(find.text('通知'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsScreen), findsOneWidget);
      expect(find.text('通知记录暂未接入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

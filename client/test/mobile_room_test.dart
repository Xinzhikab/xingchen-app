import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/room_dialog.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/profile/profile_components.dart';
import 'package:xingchen/room.dart';

class _OwnerAuth extends AuthService {
  _OwnerAuth() : super.forTest(const MethodChannel('test/room-rename'));

  @override
  String get accountScope => 'room-owner';

  @override
  Uri get adminPage => Uri.https('room.invalid');

  @override
  bool canControl(Room room) => true;

  @override
  Future<void> restore() async {}
}

void main() {
  testWidgets('首页和房卡随改名推送刷新，旧菜单打开编辑时使用最新房名', (t) async {
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auth = _OwnerAuth();
    final initial = Room.parse({'id': 'A', 'generation': 2, 'name': '旧房名'})!;
    auth.room.value = initial;
    auth.signedIn.value = true;
    await t.pumpWidget(MaterialApp(home: MainPage(auth: auth)));
    await t.pumpAndSettle();
    expect(find.text('旧房名'), findsNWidgets(2));
    await t.tap(find.widgetWithText(TextButton, '旧房名'));
    await t.pumpAndSettle();
    auth.room.value = initial.apply('room-renamed', {
      'roomId': 'A',
      'name': '最新房名',
    }, envelope: false);
    await t.pumpAndSettle();
    expect(find.text('旧房名'), findsNothing);
    expect(find.text('最新房名'), findsNWidgets(2));
    await t.tap(find.text('修改房间名称'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      '最新房名',
    );
  });

  testWidgets('入房和建房时键盘避让只影响弹窗，首页保持原位', (t) async {
    final view = t.view;
    addTearDown(view.reset);
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(360, 780);
    view.viewPadding = view.padding = const FakeViewPadding(
      top: 32,
      bottom: 20,
    );
    await t.pumpWidget(const SwApp());
    await t.pumpAndSettle();
    List<Rect> positions() => [
      for (final label in ['未加入房间', '房间成员', '观影相册', '直播', '观影日历', '片库'])
        t.getRect(find.text(label)),
    ];
    final original = positions();
    for (final create in [false, true]) {
      showDialog<void>(
        context: t.element(find.byType(RoomHomePage)),
        builder: (_) => RoomDialog(startCreating: create),
      );
      await t.pumpAndSettle();
      view.padding = const FakeViewPadding(top: 32);
      view.viewInsets = const FakeViewPadding(bottom: 290);
      await t.pumpAndSettle();
      expect(positions(), original);
      final password = find.byType(TextField).last;
      await t.ensureVisible(password);
      await t.pumpAndSettle();
      expect(password.hitTestable(), findsOneWidget);
      expect(
        t.getBottomLeft(find.text(create ? '创建并进入' : '加入')).dy,
        lessThan(490),
      );
      await t.tap(find.text('取消'));
      view.viewInsets = const FakeViewPadding();
      view.padding = const FakeViewPadding(top: 32, bottom: 20);
      await t.pumpAndSettle();
      expect(positions(), original);
      expect(t.takeException(), isNull);
    }
  });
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
    expect(find.text('建房码'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '我的房间');
    await t.tap(find.text('创建并进入'));
    await t.pumpAndSettle();
    expect(find.textContaining('请输入管理员发放的建房码'), findsOneWidget);
    await t.tap(find.text('房间号'));
    await t.pumpAndSettle();
    expect(find.text('建房码'), findsNothing);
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
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    await t.tap(find.text('房间 ABCDEFG123456789123456789').first);
    await t.pumpAndSettle();
    await t.tap(find.text('复制房号'));
    await t.pumpAndSettle();
    expect(copied, room!.id);
    expect(find.text('房号已复制'), findsOneWidget);
    await t.tap(find.text('房间 ABCDEFG123456789123456789').first);
    await t.pumpAndSettle();
    expect(find.text('创建房间'), findsOneWidget);
    await t.tap(find.text('删除房间'));
    await t.pumpAndSettle();
    expect(find.textContaining('房号无法复用'), findsOneWidget);
    expect(find.text('前往管理页'), findsNothing);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(AuthService.instance.room.value, same(room));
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
    final sheet = find.byType(BottomSheet);
    Finder inSheet(Finder target) =>
        find.descendant(of: sheet, matching: target);
    expect(inSheet(find.text('1 人在线')), findsOneWidget);
    expect(inSheet(find.text('在线成员')), findsNothing);
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('房主'), findsOneWidget);
    final profile = room.apply('users-list', {
      'roomId': room.id,
      'users': [
        {
          'username': 'Alex',
          'nickname': '星河',
          'avatarUrl': '/api/avatars/01234567-1234-abcd-1234-0123456789ab.png',
          'avatarPalette': 2,
          'avatarGlyph': 3,
        },
      ],
    }, envelope: false);
    AuthService.instance.room.value = profile;
    await t.pumpAndSettle();
    final avatar = t.widget<UserAvatar>(find.byType(UserAvatar));
    expect(avatar.displayName, '星河');
    expect(avatar.avatarUrl, profile.members.single['avatarUrl']);
    expect((avatar.palette, avatar.glyph), (2, 3));
    expect(find.text('星河'), findsOneWidget);
    expect(avatar.size, 44);
    expect(find.text('在线'), findsOneWidget);
    expect(find.textContaining('离线成员'), findsNothing);
    expect(t.getBottomLeft(find.byType(BottomSheet)).dy, 740);
    AuthService.instance.room.value = profile.apply('users', {
      'members': [
        {'username': 'Alex', 'activity': 'source'},
      ],
      'offlineMembers': [
        {
          'username': 'guest',
          'name': '星光',
          'role': 'admin',
          'lastSeenAt': DateTime.now()
              .subtract(const Duration(minutes: 7))
              .toIso8601String(),
        },
        {'username': 'Alex'},
      ],
    }, envelope: false);
    await t.pumpAndSettle();
    for (final label in ['1/2 在线', '在挑片源', '星光', '管理员', '离线 · 7 分钟前']) {
      expect(inSheet(find.text(label)), findsOneWidget);
    }
    expect(inSheet(find.textContaining('在线成员')), findsNothing);
    expect(inSheet(find.textContaining('离线成员')), findsNothing);
    final list = inSheet(find.byType(ListView));
    expect(list, findsOneWidget);
    final avatars = find.descendant(
      of: list,
      matching: find.byType(UserAvatar),
    );
    expect(avatars, findsNWidgets(2));
    expect(t.widget<UserAvatar>(avatars.last).displayName, '星光');
    expect(
      t.getTopLeft(avatars.first).dy,
      lessThan(t.getTopLeft(avatars.last).dy),
    );
    final filter = find.descendant(
      of: list,
      matching: find.byType(ColorFiltered),
    );
    expect(filter, findsOneWidget);
    expect(
      find.descendant(of: filter, matching: find.byType(UserAvatar)),
      findsOneWidget,
    );
    expect(
      t.widget<UserAvatar>(
        find.descendant(of: filter, matching: find.byType(UserAvatar)),
      ),
      same(t.widget<UserAvatar>(avatars.last)),
    );
    final fade = find
        .ancestor(of: filter, matching: find.byType(Opacity))
        .first;
    expect(t.widget<Opacity>(fade).opacity, inInclusiveRange(.55, .65));
    copied = null;
    await t.tap(find.text('复制房间码邀请好友'));
    await t.pumpAndSettle();
    expect(copied, room.id);
    await t.tap(find.byTooltip('关闭'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
  });
  testWidgets('口令仅点击后读取，空剪贴板不覆盖，切换失败保留输入', (t) async {
    final auth = AuthService.instance;
    auth.room.value = Room.parse({'id': 'A'});
    auth.recovering.value = true;
    addTearDown(() {
      auth.room.value = null;
      auth.recovering.value = false;
    });
    String value = '  invite  ';
    int reads = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.getData') return null;
        reads++;
        return {'text': value};
      },
    );
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: RoomDialog())));
    await t.pumpAndSettle();
    expect(find.text('粘贴'), findsNothing);
    await t.tap(find.text('口令'));
    await t.pumpAndSettle();
    expect(reads, 0);
    await t.tap(find.text('粘贴'));
    await t.pumpAndSettle();
    expect(find.text('invite'), findsOneWidget);
    value = ' ';
    await t.tap(find.text('粘贴'));
    await t.pumpAndSettle();
    expect(find.textContaining('剪贴板里没有口令'), findsOneWidget);
    await t.tap(find.text('切换'));
    await t.pumpAndSettle();
    expect(find.textContaining('当前房间仍为 A'), findsOneWidget);
    expect(find.text('invite'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'new');
    await t.pumpAndSettle();
    expect(find.textContaining('当前房间仍为'), findsNothing);
  });
}

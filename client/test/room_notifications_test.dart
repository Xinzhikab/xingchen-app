import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/background_keepalive.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_notifications.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

const _channel = MethodChannel('test/alerts');

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('test/auth'));
  @override
  String accountScope = 'scope';
  @override
  Uri? adminPage;
  @override
  String username = '我';
}

Room _room({
  String id = 'TEST',
  String owner = '房主',
  List<String> users = const ['房主'],
  String title = '旧片',
  bool playing = false,
  String? vote,
  String? actor,
}) => Room.parse({
  'id': id,
  'ownerUsername': owner,
  'users': [
    for (final user in users) {'username': user},
  ],
  'playback': {
    'fileId': title,
    'title': title,
    'playing': playing,
    if (actor != null) 'updatedBy': actor,
  },
  if (vote != null) 'activeVote': {'voteId': vote},
})!;

Map<String, dynamic> _chat(
  int seq, {
  String name = '朋友',
  String text = '你好',
  String channel = 'chat',
}) => {
  '_clientSequence': seq,
  'username': name,
  'text': text,
  'destination': channel,
};

class _ShareSocket extends io.Socket {
  _ShareSocket(String url, Map<String, dynamic> options)
    : super(io.io(url, options).io, '/', options);
  Map? envelope;
  String code = 'ab' * 32;
  Map<String, dynamic>? failure;
  @override
  io.Socket connect() {
    connected = true;
    emitReserved('connect');
    return this;
  }

  @override
  void dispose() {
    connected = false;
    clearListeners();
  }

  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    if (failure != null) {
      ack?.call(failure);
      return;
    }
    if (event == 'room-share') envelope = data;
    ack?.call({
      'success': true,
      if (event == 'user-login') ...{
        'username': '房主',
        'roomId': 'TEST',
        'generation': 7,
        'room': {'ownerUsername': '房主'},
      },
      if (event == 'room-share') 'code': code,
    });
  }
}

Widget _home(
  AuthService auth,
  RoomNotificationCenter center, {
  VoidCallback? play,
}) => MaterialApp(
  home: Scaffold(
    body: RoomHomePage(
      notifications: center,
      watchAuth: auth,
      room: auth.room.value,
      isAuthenticated: true,
      onJoinRoom: () {},
      onCardTap: play ?? () {},
      onLogin: () {},
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Auth auth;
  late RoomNotificationCenter center;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    auth.signedIn.value = true;
    center = RoomNotificationCenter(auth: auth);
  });
  tearDown(() => center.dispose());

  test('初始快照与重连只建基线，房间动态去重并按时间倒序排列', () {
    auth.danmaku.value = [_chat(1)];
    auth.room.value = _room(vote: '旧');
    expect(center.items, isEmpty);
    auth.room.value = _room(users: ['我', '房主', '朋友'], title: '新片', vote: '新');
    auth.danmaku.value = [_chat(1), _chat(2)];
    auth.room.value = _room(users: ['房主', '朋友'], title: '新片', vote: '新');
    expect(center.items.map((i) => i.type), [
      RoomNotificationType.chat,
      RoomNotificationType.vote,
      RoomNotificationType.playback,
      RoomNotificationType.member,
    ]);
    expect(center.unreadCount, 4);
    auth.recovering.value = true;
    auth.room.value = _room(title: '恢复', vote: '恢复');
    auth.danmaku.value = [_chat(3)];
    auth.recovering.value = false;
    expect(center.unreadCount, 4);
    auth.room.value = _room(title: '恢复', playing: true, vote: '恢复');
    expect(center.items.first.title, '开始播放');
    auth.room.value = _room(title: '恢复', playing: true, users: []);
    expect(center.items.first.body, '房主离开了房间');
    expect(center.unreadCount, 6);
  });

  test('本人操作、视频弹幕、其他房间与重复回声不通知', () {
    auth.room.value = _room();
    auth.room.value = _room(users: ['我', '房主'], owner: '我', title: '我的选片');
    auth.room.value = _room(playing: true, actor: '我');
    auth.danmaku.value = [
      _chat(1, name: '我'),
      _chat(2, channel: 'video'),
      {..._chat(3), '_mine': true},
      {..._chat(4), 'roomId': 'OTHER'},
    ];
    expect(center.unreadCount, 0);
    auth.danmaku.value = [
      {..._chat(5)..remove('destination'), 'channel': 'chat'},
    ];
    expect(center.unreadCount, 1);
    center.clear();
    auth.danmaku.value = [_chat(5)];
    expect(center.items, isEmpty);
  });

  test('直播与 B 站取安全标题，不展示直链及口令，正文按字符截断，最多 50 条', () {
    auth.room.value = _room();
    for (final (path, name) in [
      ('live://huya/123', '直播间'),
      ('bili://BV1234567890/123/1', '短片'),
    ]) {
      auth.room.value = Room.parse({
        'id': 'TEST',
        'playback': {
          'fileId': 'remote:$path',
          'remote': {'name': name},
        },
      });
      expect(center.items.first.body, name);
    }
    expect(center.items.first.title, contains('B 站'));
    auth.danmaku.value = [
      _chat(1, text: 'https://example.invalid/video'),
      _chat(2, text: 'b' * 64),
    ];
    expect(center.items.take(2).every((i) => i.body == '收到一条房间消息'), isTrue);
    auth.danmaku.value = [
      for (var i = 3; i <= 60; i++) _chat(i, text: '🌟' * 81),
    ];
    expect(center.items.length, 50);
    expect(center.items.first.body.characters.length, 80);
    expect(center.unreadCount, 50);
    center.markAllRead();
    auth.danmaku.value = [_chat(61)];
    expect(center.unreadCount, 1);
    expect(center.items.length, 50);
  });

  test('换账号、换房与登出均清空，旧聊天不重放', () {
    auth.room.value = _room();
    auth.danmaku.value = [_chat(1)];
    auth.accountScope = 'other';
    auth.room.value = _room(title: '其他账号');
    expect(center.items, isEmpty);
    auth.danmaku.value = [_chat(2)];
    expect(center.unreadCount, 1);
    auth.room.value = _room(id: 'B');
    expect(center.items, isEmpty);
    auth.danmaku.value = [_chat(3)];
    expect(center.unreadCount, 1);
    auth.signedIn.value = false;
    expect(center.unreadCount, 0);
    expect(center.items, isEmpty);
  });

  testWidgets('同账号同房切换主备服务器清理系统提醒和未读，首帧只建基线', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call.method);
      return true;
    });
    final keepAlive = BackgroundKeepAlive(_channel);
    final alerts = RoomNotificationCenter(
      auth: auth,
      keepAlive: keepAlive,
      channel: _channel,
    );
    addTearDown(alerts.dispose);
    auth.adminPage = Uri.parse('https://primary.test/admin');
    auth.room.value = _room();
    await t.pumpAndSettle();
    keepAlive.didChangeAppLifecycleState(AppLifecycleState.paused);
    alerts.onLifecycle(AppLifecycleState.paused);
    auth.danmaku.value = [_chat(1)];
    await t.pump();
    expect(alerts.unreadCount, 1);
    expect(calls, contains('postRoomAlert'));
    calls.clear();
    auth.adminPage = Uri.parse('https://backup.test/admin');
    auth.room.value = _room(users: ['新成员'], title: '新片', vote: '新投票');
    await t.pump();
    expect(alerts.items, isEmpty);
    expect(alerts.unreadCount, 0);
    expect(calls, ['clearRoomAlerts']);
    auth.danmaku.value = [_chat(1), _chat(2)];
    await t.pump();
    expect(alerts.unreadCount, 1);
    expect(calls.last, 'postRoomAlert');
  });

  testWidgets('后台、授权和偏好同时满足才发提醒，回前台和登出只清理提醒', (t) async {
    final calls = <MethodCall>[];
    var allowed = true;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call);
      return allowed;
    });
    final keepAlive = BackgroundKeepAlive(_channel);
    final alerts = RoomNotificationCenter(
      auth: auth,
      keepAlive: keepAlive,
      channel: _channel,
    );
    addTearDown(alerts.dispose);
    await t.pumpAndSettle();
    void state(AppLifecycleState value) {
      alerts.onLifecycle(value);
      keepAlive.didChangeAppLifecycleState(value);
    }

    auth.room.value = _room();
    auth.danmaku.value = [_chat(1)];
    await t.pump();
    expect(calls.where((c) => c.method == 'postRoomAlert'), isEmpty);
    state(AppLifecycleState.paused);
    auth.danmaku.value = [_chat(2)];
    await t.pump();
    expect(calls.last.method, 'postRoomAlert');
    expect(calls.last.arguments['body'], '你好');
    await alerts.setAlertsEnabled(false);
    expect(
      (await SharedPreferences.getInstance()).getBool('roomAlertsEnabled'),
      false,
    );
    auth.danmaku.value = [_chat(3)];
    allowed = false;
    await alerts.refreshPermission();
    await alerts.setAlertsEnabled(true);
    auth.danmaku.value = [_chat(4)];
    expect(calls.where((c) => c.method == 'postRoomAlert'), hasLength(1));
    calls.clear();
    state(AppLifecycleState.resumed);
    await t.pump();
    expect(calls.first.method, 'clearRoomAlerts');
    auth.signedIn.value = false;
    await t.pump();
    expect(calls.last.method, 'clearRoomAlerts');
    expect(alerts.items, isEmpty);
  });

  testWidgets('窄屏通知抽屉支持后台提醒开关和关闭', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    final alerts = RoomNotificationCenter(
      auth: auth,
      keepAlive: BackgroundKeepAlive(_channel),
      channel: _channel,
    );
    addTearDown(alerts.dispose);
    auth.room.value = _room();
    await t.pumpWidget(_home(auth, alerts));
    await t.tap(find.byTooltip('通知'));
    await t.pumpAndSettle();
    expect(find.text('暂无房间通知'), findsOneWidget);
    await t.tap(find.text('后台系统提醒'));
    await t.pumpAndSettle();
    expect(alerts.alertsEnabled, isFalse);
    await t.tap(find.byTooltip('关闭'));
    await t.pumpAndSettle();
    expect(find.text('房间通知'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('铃铛未读数随列表更新，抽屉保留未读、可标记、清空和进入播放页', (t) async {
    auth.room.value = _room();
    var opened = false;
    await t.pumpWidget(_home(auth, center, play: () => opened = true));
    final bell = find.byTooltip('通知');
    final badge = find.descendant(of: bell, matching: find.byType(Badge));
    expect(badge, findsNothing);
    auth.danmaku.value = [_chat(1)];
    await t.pump();
    expect(badge, findsOneWidget);
    await t.tap(bell);
    await t.pumpAndSettle();
    expect(find.text('房间通知'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(
      t.getBottomLeft(find.byType(BottomSheet)).dy,
      t.view.physicalSize.height / t.view.devicePixelRatio,
    );
    expect(find.text('1 条未读'), findsOneWidget);
    expect(find.text('刚刚'), findsOneWidget);
    expect(center.unreadCount, 1);
    auth.danmaku.value = [_chat(2, text: '新消息')];
    await t.pumpAndSettle();
    expect(find.text('2 条未读'), findsOneWidget);
    await t.tap(find.byTooltip('全部已读'));
    await t.pumpAndSettle();
    expect(center.unreadCount, 0);
    await t.tap(find.byTooltip('清空'));
    await t.pumpAndSettle();
    expect(find.text('暂无房间通知'), findsOneWidget);
    auth.danmaku.value = [_chat(3, text: '一起看')];
    await t.pumpAndSettle();
    await t.tap(find.text('一起看'));
    await t.pumpAndSettle();
    expect(opened, isTrue);
    expect(find.text('房间通知'), findsNothing);
  });

  testWidgets('深色普通提示与宽屏 Kazumi 提示实际绘制悬浮圆角深色卡片', (t) async {
    final mode = AuthService.instance.themeMode;
    final original = mode.value;
    mode.value = ThemeMode.dark;
    addTearDown(() => mode.value = original);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(960, 760);
    addTearDown(t.view.reset);
    await t.pumpWidget(const SwApp());
    await t.pumpAndSettle();
    final context = t.element(find.byType(RoomHomePage));
    for (final wide in [false, true]) {
      if (wide) {
        KazumiDialog.showToast(context: context, message: '宽屏提示');
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('房号已复制')));
      }
      await t.pumpAndSettle();
      final bar = t.widget<SnackBar>(find.byType(SnackBar));
      final theme = Theme.of(context).snackBarTheme;
      expect(bar.behavior ?? theme.behavior, SnackBarBehavior.floating);
      expect(bar.width, wide ? 600 : null);
      expect(theme.insetPadding, const EdgeInsets.fromLTRB(18, 0, 18, 16));
      final card = find.descendant(
        of: find.byType(SnackBar),
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.color == const Color(0xEB182238),
        ),
      );
      final material = t.widget<Material>(card);
      expect(material.elevation, 0);
      expect(
        (material.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(18),
      );
      expect(t.getSize(card).width, wide ? 600 : 924);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('仅房主可生成，room-share 携带房间信息，口令只复制不进入诊断', (t) async {
    late _ShareSocket socket;
    for (final name in ['test/vault', 'xingchen/bili', 'xingchen/douyin']) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => null,
      );
    }
    final owner = AuthService.forTest(
      const MethodChannel('test/vault'),
      socketFactory: (url, options) => socket = _ShareSocket(url, options),
    );
    final result = await owner.login(
      serverUrl: 'https://example.invalid',
      username: '房主',
      password: '',
      roomId: 'TEST',
    );
    expect(result.success, isTrue);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('xingchen/background_keepalive'),
      (call) async {
        if (call.method == 'copySensitiveText') {
          copied = call.arguments['text'];
          return true;
        }
        return null;
      },
    );
    await t.pumpWidget(_home(owner, center));
    await t.tap(find.text('房间 TEST').first);
    await t.pumpAndSettle();
    await t.tap(find.text('生成邀请口令'));
    await t.pumpAndSettle();
    expect(socket.envelope?['roomId'], 'TEST');
    expect(socket.envelope?['generation'], 7);
    expect(copied == socket.code, isTrue);
    expect(find.text('房间邀请口令已复制（7 天内一次有效）'), findsOneWidget);
    expect(
      jsonEncode(RemoteDiagnostics.build(auth: owner)).contains(socket.code),
      isFalse,
    );
    expect(
      NetworkLogController.instance.entries.any(
        (e) => e.message.contains(socket.code),
      ),
      isFalse,
    );
    socket.code = '';
    await expectLater(
      owner.createRoomShareCode(owner.room.value!),
      throwsA(isA<SourceFailure>()),
    );
    await owner.logout();
    auth.room.value = _room();
    await t.pumpWidget(_home(auth, center));
    await t.tap(find.text('房间 TEST').first);
    await t.pumpAndSettle();
    expect(find.text('生成邀请口令'), findsNothing);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('账号弹窗复用玻璃表面，360dp 注册与重置完整展示 8 位数字（$mode）', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      final current = AuthService.instance.themeMode;
      final previous = current.value;
      current.value = mode;
      addTearDown(() => current.value = previous);
      await t.pumpWidget(
        SwApp(
          loginAction: ({
            required serverUrl,
            required username,
            required password,
            required roomId,
            required roomPassword,
          }) async => const LoginResult(success: false),
          accountAction:
              ({
                required kind,
                required serverUrl,
                required username,
                required email,
                required password,
                required verificationCode,
                required inviteCode,
              }) async => const LoginResult(
                success: false,
                message: 'VERIFICATION_INVALID',
              ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap('未加入房间');
      final glass = find.descendant(
        of: find.byType(LoginDialog),
        matching: find.byType(GlassSurface),
      );
      expect(t.widget<GlassSurface>(glass).radius, 24);
      expect(t.widget<GlassSurface>(glass).useBackdropBlur, isTrue);
      expect(
        Theme.of(t.element(glass)).brightness,
        mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
      );
      expect(find.text('登录星辰'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
      Finder field(String id) => find.byKey(ValueKey('$id-field'));
      for (final action in ['注册账号', '找回密码']) {
        await tap(action);
        expect(glass, findsOneWidget);
        await t.enterText(field('account-action-username'), 'demo');
        await t.enterText(field('email'), 'demo@example.invalid');
        final code = field('verification');
        await t.ensureVisible(code);
        await t.enterText(code, '03264290');
        await t.pumpAndSettle();
        final editable = find.descendant(
          of: code,
          matching: find.byType(EditableText),
        );
        final state = t.state<EditableTextState>(editable);
        final render = state.renderEditable;
        expect(state.widget.controller.text, '03264290');
        expect(render.offset.pixels, 0);
        final first = render.getLocalRectForCaret(
          const TextPosition(offset: 0),
        );
        final last = render.getLocalRectForCaret(const TextPosition(offset: 8));
        expect(first.left, greaterThanOrEqualTo(0));
        expect(last.right, lessThanOrEqualTo(render.size.width));
        expect(last.top, first.top);
        expect(
          t.getTopLeft(find.text('发送验证码')).dy,
          greaterThan(t.getBottomLeft(code).dy),
        );
        await tap('发送验证码');
        expect(find.text('验证码已失效或与当前用户名/邮箱不匹配，请重新获取'), findsOneWidget);
        expect(find.text('VERIFICATION_INVALID'), findsNothing);
        await tap('返回登录');
        expect(t.takeException(), isNull);
      }
    });
  }

  test('账号响应优先翻译 code，并兼容 message 和 error 中的协议码', () async {
    const cases = {
      'VERIFICATION_INVALID': '验证码已失效或与当前用户名/邮箱不匹配，请重新获取',
      'VERIFICATION_INCORRECT': '验证码不正确，请核对邮件中的 8 位数字',
      'RESET_INVALID': '重置密码验证码无效或已过期，请重新获取',
      'ACCOUNT_EXISTS': '用户名已存在',
      'EMAIL_EXISTS': '邮箱已被注册',
      'INVALID_CREDENTIALS': '账号或密码错误',
      'ACCOUNT_INACTIVE': '账号正在审核中或已被禁用',
      'RATE_LIMITED': '操作频繁，请稍后再试',
      'UNTRANSLATED_CODE': '账号操作失败，请稍后重试',
    };
    for (final entry in cases.entries) {
      for (final key in ['code', 'message', 'error']) {
        final service = AuthService.forTest(
          const MethodChannel('test/account'),
          socketFactory: (url, options) => _ShareSocket(url, options)
            ..failure = {
              'success': false,
              key: entry.key,
              if (key == 'code') 'message': 'API_ERROR',
            },
        );
        final result = await service.requestPasswordReset(
          serverUrl: 'https://example.invalid',
          username: 'demo',
          email: 'demo@example.invalid',
        );
        expect(result.success, isFalse);
        expect(result.message, entry.value);
      }
    }
  });
}

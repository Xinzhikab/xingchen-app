import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/decorations/decoration_controller.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_service.dart';
import 'package:xingchen/decorations/decoration_widgets.dart';
import 'package:xingchen/kazumi/pages/player/room_chat_panel.dart';
import 'package:xingchen/main.dart' show AccountDecorationScope;
import 'package:xingchen/profile/profile_overview.dart';
import 'package:xingchen/profile_store.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_sheets.dart';
import 'package:xingchen/theme_pack/theme_pack_page.dart';

import 'decoration_fixtures.dart';

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('test/decoration'));
  @override
  String username = 'alice';
  @override
  Uri adminPage = Uri.parse('https://primary.example/admin');
  @override
  String get accountScope => 'official/$username';
}

void main() {
  late FakeDecorationServer server;
  late DecorationController c;
  late _Auth auth;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    server = FakeDecorationServer(stardust: 20);
    c = DecorationController(
      service: server.service(),
      store: FakeDecorationStore(Directory.systemTemp, items: const []),
    );
  });
  tearDown(() => c.dispose());

  Widget app(Widget body) => DecorationScope(
    controller: c,
    child: MaterialApp(home: Scaffold(body: body)),
  );
  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label).last;
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('登录、切换通道、换号、退出时钱包和请求跟随有效会话', (t) async {
    late DecorationController active;
    await t.pumpWidget(
      AccountDecorationScope(
        auth: auth,
        store: c.store,
        child: Builder(
          builder: (context) {
            active = DecorationScope.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    final requests = <http.Request>[];
    void signal(void Function() callback) => http.runWithClient(
      callback,
      () => MockClient((request) async {
        if (request.url.path != '/api/decorations/state') {
          return http.Response('', 404);
        }
        requests.add(request);
        return http.Response(
          jsonEncode({
            'success': true,
            'stardust': auth.username == 'alice' ? 80 : 5,
          }),
          200,
        );
      }),
    );
    auth.sessionToken = 'first';
    signal(() => auth.signedIn.value = true);
    await t.pumpAndSettle();
    expect(active.walletState.stardust, 80);
    expect(requests.single.url.host, 'primary.example');
    final first = active.storageScope;
    auth.recovering.value = true;
    auth.adminPage = Uri.parse('https://backup.example/admin');
    auth.sessionToken = 'renewed';
    signal(() => auth.recovering.value = false);
    await t.pumpAndSettle();
    expect(active.storageScope, first);
    expect(requests.last.url.host, 'backup.example');
    expect(requests.last.headers['Authorization'] == 'Bearer renewed', isTrue);
    final old = active;
    auth.username = 'bob';
    signal(() => auth.room.value = Room.parse({'id': 'B'}));
    expect(old.walletState.stardust, 0);
    await t.pumpAndSettle();
    expect(active.storageScope, isNot(first));
    expect(active.walletState.stardust, 5);
    auth.signedIn.value = false;
    await t.pumpAndSettle();
    expect(active.service, isNull);
    expect(active.walletState.stardust, 0);
    expect(
      (await SharedPreferences.getInstance()).getKeys().where(
        (key) => key.startsWith('decorations.'),
      ),
      isEmpty,
    );
  });

  test('退出后的迟到签到响应不能重新写入缓存', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final delayed = DecorationController(
      store: c.store,
      storageScope: ':alice',
      service: DecorationService(
        baseUrlProvider: () => 'https://example.org',
        authHeadersProvider: () => {},
        client: MockClient((request) {
          started.complete();
          return response.future;
        }),
      ),
    );
    await delayed.initialize();
    final checkIn = delayed.checkIn();
    await started.future;
    await delayed.reset();
    delayed.dispose();
    response.complete(
      http.Response(
        jsonEncode({'success': true, 'awarded': 10, 'stardust': 30}),
        200,
      ),
    );
    expect(await checkIn, isNull);
    expect(delayed.walletState.stardust, 0);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  testWidgets('佩戴成功前手动收起抽屉，迟到回包不会退出装扮中心', (t) async {
    await t.pumpWidget(app(const Text('入口')));
    unawaited(
      Navigator.push<void>(
        t.element(find.text('入口')),
        MaterialPageRoute(builder: (_) => const ThemePackPage()),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, '头像框');
    await tap(t, '免费');
    final button = find.widgetWithText(FilledButton, '佩戴');
    final context = t.element(button);
    t.widget<FilledButton>(button).onPressed!();
    Navigator.pop(context);
    await t.pumpAndSettle();
    expect(c.equipped.avatarFrame, 'frame:starlight_ring');
    expect(find.byType(ThemePackPage), findsOneWidget);
    expect(find.text('佩戴中'), findsOneWidget);
  });

  testWidgets('小屏双列商店从余额不足去签到、购买、佩戴和卸下', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 710);
    addTearDown(t.view.reset);
    await t.pumpWidget(app(const ThemePackPage()));
    await t.pumpAndSettle();
    expect(find.text('今日签到 +10'), findsOneWidget);
    await tap(t, '头像框');
    expect(find.byType(DecorationPreview), findsNWidgets(4));
    await tap(t, '樱风花环');
    expect(find.textContaining('星尘不足'), findsOneWidget);
    await tap(t, '去签到');
    for (final n in kDefaultCheckInRewards) {
      expect(find.text('+$n'), findsOneWidget);
    }
    await tap(t, '签到领取 10 星尘');
    expect(find.text('+10 星尘已到账'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, '购买 · 30 星尘');
    expect(c.walletState.stardust, 0);
    await tap(t, '佩戴');
    expect(find.text('佩戴中'), findsOneWidget);
    expect(server.equipped['avatarFrame'], 'frame:sakura_petal');
    await tap(t, '樱风花环');
    await tap(t, '卸下，恢复默认');
    expect(server.equipped['avatarFrame'], isNull);
    expect(find.text('已拥有'), findsOneWidget);
    for (final label in ['卡面', '气泡']) {
      await tap(t, label);
      expect(find.byType(DecorationPreview), findsNWidgets(4));
      await tap(t, '免费');
      await tap(t, '佩戴');
      expect(find.text('佩戴中'), findsOneWidget);
    }
    expect(c.equipped.profileCard, 'card:mist_velvet');
    expect(c.equipped.chatBubble, 'bubble:cloud_soft');
    expect(t.takeException(), isNull);
  });

  testWidgets('过日重新打开日历会核对服务端状态，第七天领 60', (t) async {
    server
      ..checkedIn = true
      ..streak = 6;
    await t.pumpWidget(app(const ThemePackPage()));
    await t.pumpAndSettle();
    server.checkedIn = false;
    await tap(t, '已签到');
    await tap(t, '签到领取 60 星尘');
    expect(find.text('+60 星尘已到账'), findsOneWidget);
    expect(c.walletState.checkInStreak, 7);
  });

  testWidgets('消息快照、旧消息、明确卸下和本人回退互相隔离', (t) async {
    server.equipped.addAll({
      'avatarFrame': 'frame:starlight_ring',
      'chatBubble': 'bubble:cloud_soft',
    });
    await c.refresh();
    final room = Room.parse({
      'id': 'R',
      'members': [
        {
          'username': 'bob',
          'avatarFrameId': 'frame:sakura_petal',
          'chatBubbleId': 'bubble:sakura_whisper',
        },
      ],
      'offlineMembers': [
        {'username': 'carol', 'avatarFrameId': 'frame:golden_film'},
      ],
    })!;
    auth.room.value = room.apply('users-list', [
      {'username': 'bob'},
    ], envelope: false);
    auth.danmaku.value = [
      for (final sender in [
        'alice',
        'bob',
        'carol',
        'unknown',
        'snapshot',
        'removed',
      ])
        {
          'roomId': 'R',
          'destination': 'chat',
          'username': sender,
          'text': 'msg-$sender',
          if (sender == 'unknown') 'from': 'alice',
          if (sender == 'snapshot') ...{
            'avatarFrameId': 'frame:aurora_prism',
            'chatBubbleId': 'bubble:aurora_ribbon',
          },
          if (sender == 'removed') ...{
            'username': 'bob',
            'avatarFrameId': null,
            'chatBubbleId': null,
          },
        },
    ];
    await t.pumpWidget(app(RoomChatPanel(room: room, auth: auth)));
    await t.pumpAndSettle();
    final frames = t
        .widgetList<DecoratedAvatarFrame>(find.byType(DecoratedAvatarFrame))
        .toList()
        .reversed;
    expect(
      frames.every((f) => !f.useOwnEquipped && !f.fallbackToTheme),
      isTrue,
    );
    expect(frames.map((f) => f.frameIdOverride), [
      'frame:starlight_ring',
      'frame:sakura_petal',
      'frame:golden_film',
      null,
      'frame:aurora_prism',
      null,
    ]);
    final bubbles = t
        .widgetList<DecoratedChatBubble>(find.byType(DecoratedChatBubble))
        .toList()
        .reversed;
    expect(bubbles.map((b) => b.bubbleId), [
      'bubble:cloud_soft',
      'bubble:sakura_whisper',
      null,
      null,
      'bubble:aurora_ribbon',
      null,
    ]);
    auth.room.value = room.apply('users', [
      {'username': 'bob', 'avatarFrameId': null, 'chatBubbleId': null},
    ], envelope: false);
    await t.pump();
    expect(
      t
          .widgetList<DecoratedAvatarFrame>(find.byType(DecoratedAvatarFrame))
          .where((f) => f.frameIdOverride == 'frame:sakura_petal'),
      isEmpty,
    );
    auth.room.value = room;
    await t.pumpWidget(app(RoomMembersSheet(auth: auth)));
    await t.pumpAndSettle();
    final members = t.widgetList<DecoratedAvatarFrame>(
      find.byType(DecoratedAvatarFrame),
    );
    expect(members.map((m) => (m.frameIdOverride, m.offline)), [
      ('frame:sakura_petal', false),
      ('frame:golden_film', true),
    ]);
  });

  testWidgets('个人卡面和头像按 108 与 72 显示，卸下恢复主题层', (t) async {
    server.equipped.addAll({
      'profileCard': 'card:mist_velvet',
      'avatarFrame': 'frame:starlight_ring',
    });
    await c.refresh();
    await t.pumpWidget(
      app(
        ProfileHero(
          auth: auth,
          profile: const UserProfile(),
          saved: false,
          role: '成员',
          onEdit: null,
        ),
      ),
    );
    final cover = find.byType(DecoratedProfileCardCanvas);
    expect(
      t.widget<DecoratedProfileCardCanvas>(cover).cardId,
      'card:mist_velvet',
    );
    expect(t.getSize(cover).height, 108);
    expect(t.getSize(find.byType(DecoratedAvatarFrame)), const Size.square(72));
    await c.equip(DecorationCategory.profileCard, null);
    await t.pump();
    expect(t.widget<DecoratedProfileCardCanvas>(cover).cardId, isNull);
  });
}

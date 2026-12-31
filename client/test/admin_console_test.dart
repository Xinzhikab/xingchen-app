import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/admin_console_page.dart';
import 'package:xingchen/admin_console_service.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/decorations/decoration_controller.dart';
import 'package:xingchen/decorations/decoration_widgets.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';

import 'decorations/decoration_fixtures.dart';

const _accountToken = 'test-account-session';
const _adminToken = 'test-short-admin-session';
const _invite = 'TEST-REGISTER-CODE';
const _entry = '服务器管理后台';

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('test/admin_auth'));

  @override
  String? username;
  @override
  Uri? adminPage;

  void signIn({
    String name = 'root',
    String token = _accountToken,
    String server = 'https://example.test',
  }) {
    username = name;
    sessionToken = token;
    adminPage = Uri.parse('$server/admin');
    signedIn.value = true;
  }
}

typedef _Call = ({
  String action,
  String? authorization,
  String host,
  Map<String, dynamic> body,
});

class _Server {
  _Server() {
    client = _Transport((request) async {
      // A response can dispatch another request during a widget pump.
      expectSync(request.method, 'POST');
      expectSync(request.url.path, startsWith('/api/admin/'));
      expectSync(request.followRedirects, isFalse);
      expectSync(request.headers['Content-Type'], 'application/json');
      final call = (
        action: request.url.pathSegments.last,
        authorization: request.headers['Authorization'],
        host: request.url.host,
        body: jsonDecode(request.body) as Map<String, dynamic>,
      );
      calls.add(call);
      if (override != null) {
        final response = await override!(call);
        if (response != null) return response;
      }
      if (call.action == 'eligibility') {
        final root = call.authorization == 'Bearer $_accountToken';
        return ok({'isAdmin': root, 'username': root ? 'root' : 'viewer'});
      }
      if (call.action == 'session-from-account') {
        expectSync(call.authorization == 'Bearer $_accountToken', isTrue);
        return ok({
          'username': 'root',
          'token': _adminToken,
          'expiresAt': expiry,
        });
      }
      expectSync(call.authorization == 'Bearer $_adminToken', isTrue);
      return switch (call.action) {
        'accounts' => ok({
          'accounts': [
            {'username': 'root', 'status': 'active'},
            {
              'username': 'z-pending',
              'status': approved ? 'active' : 'pending',
            },
          ],
        }),
        'approve' => _approve(call.body),
        'ban' => ok(),
        'rooms' => ok({
          'rooms': [
            {'id': 'LOBBY', 'name': '大厅', 'maxUsers': 9},
            if (!deleted)
              {
                'id': 'FILM',
                'name': '周末影院',
                'owner': 'owner',
                'maxUsers': limit,
                'memberCount': 2,
              },
          ],
        }),
        'set-room-limit' => _changeLimit(call.body),
        'delete-room' => _deleteRoom(call.body),
        'generate-invite' => ok({'code': _invite, 'expiresAt': expiry}),
        'site-settings' => _site(call.body),
        'feedback' =>
          feedbackUnavailable
              ? http.Response('offline', 503)
              : ok({
                  'items': [
                    {'title': '反馈示例', 'description': '希望增加字幕设置'},
                  ],
                }),
        'logout' => ok(),
        _ => throw StateError('Unexpected endpoint'),
      };
    });
  }

  late final http.Client client;
  final calls = <_Call>[];
  Future<http.Response?> Function(_Call)? override;
  bool approved = false, deleted = false, feedbackUnavailable = false;
  int limit = 8;
  String notice = '今晚观影';
  bool maintenance = false;

  int get expiry =>
      DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch;

  static http.Response ok([Map<String, Object?> data = const {}]) =>
      http.Response.bytes(
        utf8.encode(jsonEncode({'success': true, ...data})),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  http.Response _approve(Map<String, dynamic> body) {
    expectSync(body, {'username': 'z-pending'});
    approved = true;
    return ok();
  }

  http.Response _changeLimit(Map<String, dynamic> body) {
    expectSync(body['roomId'], 'FILM');
    limit = body['maxUsers'] as int;
    return ok();
  }

  http.Response _deleteRoom(Map<String, dynamic> body) {
    expectSync(body, {'roomId': 'FILM'});
    deleted = true;
    return ok();
  }

  http.Response _site(Map<String, dynamic> body) {
    if (body.isNotEmpty) {
      notice = body['siteNotice'] as String;
      maintenance = body['maintenance'] as bool;
    }
    return ok({'siteNotice': notice, 'maintenance': maintenance});
  }

  List<_Call> requests(String action) =>
      calls.where((call) => call.action == action).toList();
}

class _Transport extends http.BaseClient {
  _Transport(this.handle);

  final Future<http.Response> Function(http.Request) handle;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await handle(request as http.Request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Auth auth;
  late _Server server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NetworkLogController.instance.clear();
    auth = _Auth();
    server = _Server();
  });

  tearDown(() {
    server.client.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  Future<void> settings(WidgetTester tester, {bool dark = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: SettingsPage(
          scope: null,
          room: null,
          auth: auth,
          adminService: AdminConsoleService(client: server.client),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openConsole(WidgetTester tester, {bool dark = false}) async {
    auth.signIn();
    await settings(tester, dark: dark);
    expect(
      tester
          .widget<DecoratedAvatarFrame>(find.byType(DecoratedAvatarFrame))
          .radius,
      22,
    );
    await tap(tester, find.text(_entry));
  }

  Finder inCard(String id, String text) =>
      find.descendant(of: find.byKey(ValueKey(id)), matching: find.text(text));

  testWidgets('管理员快捷和自定义发放同步刷新账号列表与本人钱包', (t) async {
    auth.signIn();
    final wallet = FakeDecorationServer(stardust: 50);
    final controller = DecorationController(
      service: wallet.service(),
      store: FakeDecorationStore(Directory.systemTemp, items: const []),
    );
    addTearDown(controller.dispose);
    server.override = (call) async {
      if (call.action == 'accounts') {
        return _Server.ok({
          'accounts': [
            {
              'username': 'root',
              'status': 'active',
              'stardust': wallet.stardust,
              'checkInStreak': 3,
              'totalCheckIns': 14,
            },
            {'username': 'other', 'status': 'active'},
          ],
        });
      }
      if (call.action == 'grant-stardust') {
        expectSync(call.authorization == 'Bearer $_adminToken', isTrue);
        if (call.body['username'] == 'root') {
          wallet.stardust += call.body['delta'] as int;
        }
        return _Server.ok({
          'ok': true,
          ...call.body,
          'stardust': wallet.stardust,
        });
      }
      return null;
    };
    await t.pumpWidget(
      DecorationScope(
        controller: controller,
        child: MaterialApp(
          home: AdminConsolePage(
            auth: auth,
            account: AdminAccount.current(auth)!,
            service: AdminConsoleService(client: server.client),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(inCard('root', '50 星尘 · 连签 3 天'), findsOneWidget);
    await tap(t, inCard('root', '发星尘'));
    expect(find.textContaining('累计签到 14 天'), findsOneWidget);
    for (final amount in [100, 500, 1000]) {
      expect(find.text('+$amount'), findsOneWidget);
    }
    await tap(t, find.text('+500'));
    expect(server.requests('grant-stardust').single.body, {
      'username': 'root',
      'delta': 500,
    });
    expect(controller.walletState.stardust, 550);
    expect(inCard('root', '550 星尘 · 连签 3 天'), findsOneWidget);
    await tap(t, inCard('other', '发星尘'));
    await t.enterText(find.byType(TextField), '-5');
    await t.pump();
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确认发放'))
          .onPressed,
      isNull,
    );
    await t.enterText(find.byType(TextField), '227');
    await t.pump();
    await tap(t, find.text('确认发放'));
    expect(server.requests('grant-stardust').last.body, {
      'username': 'other',
      'delta': 227,
    });
    expect(wallet.requests, hasLength(1));
    expect(server.requests('accounts'), hasLength(3));
  });

  testWidgets('未登录和无账号身份的游客均不发资格请求', (tester) async {
    await settings(tester);
    expect(find.text(_entry), findsNothing);
    auth.sessionToken = 'guest-placeholder';
    auth.adminPage = Uri.parse('https://example.test/admin');
    auth.signedIn.value = true;
    await tester.pump();
    expect(find.text(_entry), findsNothing);
    expect(server.calls, isEmpty);
  });

  testWidgets('普通账号、网络故障、401 均静默隐藏入口', (tester) async {
    auth.signIn(name: 'viewer', token: 'ordinary-account');
    await settings(tester);
    expect(server.requests('eligibility'), hasLength(1));
    expect(find.text(_entry), findsNothing);
    server.override = (call) async => throw http.ClientException('offline');
    auth.sessionToken = 'offline-account';
    await tester.pump(const Duration(milliseconds: 250));
    expect(server.requests('eligibility'), hasLength(2));
    expect(find.text(_entry), findsNothing);
    server.override = (call) async => http.Response('unauthorized', 401);
    auth.sessionToken = 'expired-account';
    await tester.pump(const Duration(milliseconds: 250));
    expect(server.requests('eligibility'), hasLength(3));
    expect(find.text(_entry), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('切换令牌、账号名、服务器和退出会清空旧的资格', (tester) async {
    auth.signIn();
    await settings(tester);
    expect(find.text(_entry), findsOneWidget);
    auth.sessionToken = 'ordinary-account';
    server.override = (call) async =>
        _Server.ok({'isAdmin': true, 'username': 'different-user'});
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsNothing);
    server.override = null;
    auth.sessionToken = _accountToken;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsOneWidget);
    auth.username = 'viewer';
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsNothing);
    auth.username = 'root';
    server.override = (call) async =>
        call.host == 'different.test' ? http.Response('', 401) : null;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsOneWidget);
    auth.adminPage = Uri.parse('https://different.test/admin');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsNothing);
    auth.adminPage = Uri.parse('https://example.test/admin');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(_entry), findsOneWidget);
    auth.signedIn.value = false;
    await tester.pump();
    expect(find.text(_entry), findsNothing);
  });

  testWidgets('迟到的旧管理员资格不会恢复入口', (tester) async {
    final delayed = Completer<http.Response>();
    server.override = (call) async =>
        call.authorization == 'Bearer $_accountToken' ? delayed.future : null;
    auth.signIn();
    await settings(tester);
    auth.signedIn.value = false;
    auth.signIn(name: 'viewer', token: 'ordinary-account');
    delayed.complete(_Server.ok({'isAdmin': true, 'username': 'root'}));
    await tester.pumpAndSettle();
    expect(server.requests('eligibility'), hasLength(2));
    expect(find.text(_entry), findsNothing);
  });

  testWidgets('会话换取失败显示中文提示并可重试', (tester) async {
    server.override = (call) async => call.action == 'session-from-account'
        ? http.Response('{"success":false,"error":"FORBIDDEN"}', 403)
        : null;
    await openConsole(tester);
    expect(find.textContaining('管理员权限已失效'), findsOneWidget);
    expect(server.requests('accounts'), isEmpty);
    server.override = null;
    await tap(tester, find.text('重试'));
    expect(find.text('当前管理员'), findsOneWidget);
  });

  testWidgets('加载并刷新数据，审批置顶，封禁前确认且不能自封', (tester) async {
    await openConsole(tester);
    expect(server.calls.take(2).map((call) => call.action), [
      'eligibility',
      'session-from-account',
    ]);
    for (final action in ['accounts', 'rooms', 'site-settings', 'feedback']) {
      expect(server.requests(action), hasLength(1));
    }
    expect(
      tester.getTopLeft(find.text('z-pending')).dy,
      lessThan(tester.getTopLeft(find.text('root')).dy),
    );
    expect(find.text('总账号 2'), findsOneWidget);
    expect(find.text('待审批 1'), findsOneWidget);
    expect(find.text('正常 1'), findsOneWidget);
    expect(find.text('待审批'), findsOneWidget);
    expect(inCard('root', '当前管理员'), findsOneWidget);
    expect(inCard('root', '封禁'), findsNothing);
    await tap(tester, inCard('z-pending', '通过'));
    expect(server.requests('approve').single.body, {'username': 'z-pending'});
    expect(find.text('待审批'), findsNothing);
    expect(find.text('正常 2'), findsOneWidget);
    await tap(tester, inCard('z-pending', '封禁'));
    expect(find.byType(GlassDialogFrame), findsOneWidget);
    expect(find.text('确认封禁'), findsOneWidget);
    expect(server.requests('ban'), isEmpty);
    await tap(tester, find.text('取消'));
    expect(server.requests('ban'), isEmpty);
    await tap(tester, inCard('z-pending', '封禁'));
    await tap(tester, find.text('确认封禁'));
    expect(server.requests('ban').single.body, {'username': 'z-pending'});
    await tap(tester, find.byTooltip('刷新'));
    expect(server.requests('rooms'), hasLength(2));
    expect(server.requests('site-settings'), hasLength(2));
  });

  testWidgets('深色窄屏可调上限和确认删房，大厅禁止删除', (tester) async {
    await openConsole(tester, dark: true);
    await tap(tester, find.text('房间'));
    expect(find.text('在线 2 / 8'), findsOneWidget);
    expect(inCard('FILM', '房号 FILM'), findsOneWidget);
    expect(inCard('FILM', '房主 owner'), findsOneWidget);
    expect(inCard('LOBBY', '系统保留大厅'), findsOneWidget);
    expect(inCard('LOBBY', '人数上限 9 人'), findsOneWidget);
    expect(find.textContaining('房主 未知'), findsNothing);
    expect(find.textContaining('在线 —'), findsNothing);
    expect(inCard('LOBBY', '删除房间'), findsNothing);
    await tap(tester, inCard('FILM', '修改上限'));
    expect(find.byType(GlassDialogFrame), findsOneWidget);
    await tester.enterText(find.byType(TextField), '0');
    await tap(tester, find.text('保存上限'));
    expect(find.text('请输入大于 0 的整数'), findsOneWidget);
    expect(server.requests('set-room-limit'), isEmpty);
    await tester.enterText(find.byType(TextField), '12');
    await tap(tester, find.text('保存上限'));
    expect(server.requests('set-room-limit').single.body, {
      'roomId': 'FILM',
      'maxUsers': 12,
    });
    expect(find.text('在线 2 / 12'), findsOneWidget);
    await tap(tester, inCard('FILM', '删除房间'));
    expect(server.requests('delete-room'), isEmpty);
    await tap(tester, find.text('确认删除'));
    expect(server.requests('delete-room').single.body, {'roomId': 'FILM'});
    expect(find.text('周末影院'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('站点公告显示字数和反馈数量', (tester) async {
    await openConsole(tester, dark: true);
    await tap(tester, find.text('站点'));
    expect(find.text('4'), findsOneWidget);
    expect(find.text('用户反馈'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
  });

  testWidgets('反馈读取失败不影响站点公告与维护模式的读写', (tester) async {
    server.feedbackUnavailable = true;
    await openConsole(tester);
    await tap(tester, find.text('站点'));
    expect(find.text('今晚观影'), findsOneWidget);
    expect(find.text('用户反馈'), findsNothing);
    await tester.enterText(find.byType(TextField), '维修完成');
    await tap(tester, find.text('维护模式'));
    await tap(tester, find.text('保存站点设置'));
    expect(server.requests('site-settings').last.body, {
      'siteNotice': '维修完成',
      'maintenance': true,
    });
    expect(find.text('站点设置已保存'), findsOneWidget);
  });

  testWidgets('复制注册码，日志无令牌和邀请码，退出吊销后台会话', (tester) async {
    final clipboard = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('xingchen/background_keepalive'),
      (call) async {
        if (call.method == 'copySensitiveText') {
          clipboard.add((call.arguments as Map)['text'] as String);
          return true;
        }
        return null;
      },
    );
    await openConsole(tester);
    await tap(tester, find.text('邀请码'));
    await tap(tester, find.text('生成注册码（免审批开通）'));
    expect(server.requests('generate-invite').single.body, {
      'kind': 'register',
    });
    expect(find.text(_invite), findsOneWidget);
    expect(find.textContaining('过期时间'), findsOneWidget);
    await tap(tester, find.text('复制邀请码'));
    expect(clipboard.length, 1);
    expect(clipboard.single == _invite, isTrue);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.pop();
    await tester.pumpAndSettle();
    expect(server.requests('logout'), hasLength(1));
    final log = NetworkLogController.instance.entries
        .map((entry) => entry.message)
        .join('\n');
    expect(log, isNot(contains(_adminToken)));
    expect(log, isNot(contains(_accountToken)));
    expect(log, isNot(contains(_invite)));
  });

  testWidgets('确认弹窗打开时切号，立即撤销后台并丢弃弹窗', (tester) async {
    await openConsole(tester);
    await tap(tester, inCard('z-pending', '封禁'));
    auth.signedIn.value = false;
    auth.signIn(name: 'viewer', token: 'ordinary-account');
    await tester.pumpAndSettle();
    expect(find.text('确认封禁'), findsNothing);
    expect(find.textContaining('管理会话已关闭'), findsOneWidget);
    expect(find.text('当前管理员'), findsNothing);
    expect(server.requests('ban'), isEmpty);
    expect(server.requests('logout'), hasLength(1));
    await tap(tester, find.text('返回设置'));
    expect(find.text(_entry), findsNothing);
  });

  void lifecycle(WidgetTester tester, AppLifecycleState state) {
    final observer =
        tester.state(find.byType(AdminConsolePage)) as WidgetsBindingObserver;
    observer.didChangeAppLifecycleState(state);
  }

  testWidgets('隐藏立即清除邀请码，暂停不重复注销，恢复重新核验并换取', (tester) async {
    await openConsole(tester);
    await tap(tester, find.text('邀请码'));
    await tap(tester, find.text('生成注册码（免审批开通）'));
    expect(find.text(_invite), findsOneWidget);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    // Flutter stops rendering hidden frames. Inspect the first visible frame
    // before resume is allowed to start the next exchange.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text(_invite), findsNothing);
    expect(find.byTooltip('刷新'), findsNothing);
    expect(server.requests('logout'), hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(server.requests('logout'), hasLength(1));
    expect(server.requests('eligibility'), hasLength(2));
    expect(server.requests('session-from-account').length, 2);
    expect(server.requests('accounts').length, 2);
    expect(find.text(_invite), findsNothing);
    expect(find.byTooltip('刷新'), findsOneWidget);
  });

  testWidgets('暂停关闭确认弹窗，恢复时权限撤销不能重新换取', (tester) async {
    await openConsole(tester);
    await tap(tester, inCard('z-pending', '封禁'));
    lifecycle(tester, AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(find.text('确认封禁'), findsNothing);
    expect(find.text('当前管理员'), findsNothing);
    expect(server.requests('logout'), hasLength(1));
    server.override = (call) async => call.action == 'eligibility'
        ? _Server.ok({'isAdmin': false, 'username': 'root'})
        : null;
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('管理员权限已失效'), findsOneWidget);
    expect(server.requests('session-from-account'), hasLength(1));
    expect(server.requests('ban'), isEmpty);
  });

  testWidgets('分离前在途的换取晚于恢复返回，只注销旧会话', (tester) async {
    final delayed = Completer<http.Response>();
    server.override = (call) async =>
        call.action == 'session-from-account' ? delayed.future : null;
    auth.signIn();
    await settings(tester);
    await tester.ensureVisible(find.text(_entry));
    await tester.tap(find.text(_entry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(server.requests('session-from-account'), hasLength(1));
    lifecycle(tester, AppLifecycleState.detached);
    server.override = null;
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(server.calls.map((call) => call.action).take(4), [
      'eligibility',
      'session-from-account',
      'eligibility',
      'session-from-account',
    ]);
    expect(server.requests('accounts').length, 1);
    expect(server.requests('logout'), isEmpty);
    delayed.complete(
      _Server.ok({
        'username': 'root',
        'token': _adminToken,
        'expiresAt': server.expiry,
      }),
    );
    await tester.pumpAndSettle();
    expect(server.requests('logout'), hasLength(1));
    expect(server.requests('accounts'), hasLength(1));
    expect(find.text('当前管理员'), findsOneWidget);
  });

  testWidgets('退出后迟到的后台会话仍会被注销', (tester) async {
    final delayed = Completer<http.Response>();
    server.override = (call) async =>
        call.action == 'session-from-account' ? delayed.future : null;
    auth.signIn();
    await settings(tester);
    final entry = find.text(_entry);
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在验证管理员会话'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    delayed.complete(
      _Server.ok({
        'username': 'root',
        'token': _adminToken,
        'expiresAt': server.expiry,
      }),
    );
    await tester.pumpAndSettle();
    expect(server.requests('logout'), hasLength(1));
    expect(server.requests('accounts'), isEmpty);
  });

  testWidgets('返回设置会重新确认管理员资格', (tester) async {
    await openConsole(tester);
    server.override = (call) async => call.action == 'eligibility'
        ? _Server.ok({'isAdmin': false, 'username': 'root'})
        : null;
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(server.requests('eligibility'), hasLength(2));
    expect(find.text(_entry), findsNothing);
  });

  testWidgets('后台会话过期立即清空页面并注销', (tester) async {
    server.override = (call) async => call.action == 'session-from-account'
        ? _Server.ok({
            'username': 'root',
            'token': _adminToken,
            'expiresAt': DateTime.now()
                .add(const Duration(seconds: 4))
                .millisecondsSinceEpoch,
          })
        : null;
    await openConsole(tester);
    expect(find.text('当前管理员'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('当前管理员'), findsNothing);
    expect(find.textContaining('会话已过期'), findsOneWidget);
    expect(server.requests('logout'), hasLength(1));
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The platform fake exercises a real SharedPreferences.remove false result.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:xingchen/app_update.dart';
import 'package:xingchen/app_update_dialog.dart';
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/drive_cache.dart';
import 'package:xingchen/profile/profile_components.dart';
import 'package:xingchen/profile/profile_overview.dart';
import 'package:xingchen/profile/profile_sheets.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/profile_store.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
import 'package:xingchen/video_log.dart';

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('xingchen/profile_test')) {
    signedIn.value = true;
  }

  @override
  String? username = 'alice';
  @override
  Uri? adminPage = Uri.https('watch.example.test', '/admin');
  @override
  String? ownedRoomId;
  int logouts = 0;
  int retries = 0;

  @override
  String? get accountScope => username == null || adminPage == null
      ? null
      : jsonEncode([adminPage!.origin, username]);

  @override
  String? cacheScope(Room expected) =>
      accountScope == null ||
          expected.id != room.value?.id ||
          expected.data['generation'] != room.value?.data['generation']
      ? null
      : jsonEncode([
          adminPage!.origin,
          username,
          expected.id,
          expected.data['ownerUsername'],
        ]);

  @override
  bool get ownsRoom => ownedRoomId != null;

  @override
  Future<void> retryNow() async => retries++;

  @override
  Future<void> logout() async => logouts++;
}

class _DelayedProfileRepository implements ProfileRepository {
  _DelayedProfileRepository(this.local, this.delayedScope);
  final LocalProfileRepository local;
  final String delayedScope;
  final firstAccount = Completer<UserProfile?>();

  @override
  Future<UserProfile?> load(String scope) =>
      scope == delayedScope ? firstAccount.future : local.load(scope);

  @override
  Future<void> save(String scope, UserProfile profile) =>
      local.save(scope, profile);

  @override
  Future<int?> loadFavoriteCount(String? scope, Room room) =>
      local.loadFavoriteCount(scope, room);
}

class _FailingRemovalStore extends InMemorySharedPreferencesStore {
  _FailingRemovalStore(super.data, this.blockedKey) : super.withData();

  final String blockedKey;
  bool reject = true;

  @override
  Future<bool> remove(String key) async =>
      reject && key == blockedKey ? false : super.remove(key);
}

Room _room({
  String id = 'CINEMA7',
  String title = '月面放映',
  List<Map<String, Object?>>? files,
}) => Room.parse({
  'id': id,
  'generation': 1,
  'ownerUsername': 'alice',
  'users': [
    for (final name in ['alice', 'bob', 'chen', 'ding', 'eve', 'fang'])
      {'username': name},
  ],
  'files':
      files ??
      [
        for (final id in ['a', 'b', 'c', 'd', 'e']) {'id': id},
      ],
  'playback': {
    'isPlaying': true,
    'remote': {'name': title},
  },
})!;

Finder _shortcut(String name) => find.byKey(ValueKey('profile.shortcut.$name'));
Finder _detail(String name) =>
    find.byKey(ValueKey('profile.shortcut.$name.detail'));
final _logout = find.widgetWithIcon(FilledButton, Icons.logout_rounded);

class _UpdateMetadata implements UpdateHttp {
  final requests = <Uri>[];

  @override
  Future<UpdateHttpResponse> get(Uri uri) async {
    requests.add(uri);
    final bytes = utf8.encode(
      jsonEncode({
        'version': '1.1.22',
        'buildNumber': 138,
        'tag': 'client-release-20261229-v1.1.22',
        'apkName': 'xingchen-v1.1.22-arm64-v8a.apk',
        'apkSize': 100,
        'sha256': 'a' * 64,
        'downloadUrl':
            'https://github.com/Xinzhikab/xingchen-app/releases/download/'
            'client-release-20261229-v1.1.22/xingchen-v1.1.22-arm64-v8a.apk',
      }),
    );
    return UpdateHttpResponse(bytes.length, Stream.value(bytes));
  }

  @override
  void close() {}
}

final _page = find.byKey(const PageStorageKey('profile.scroll'));
final _sheet = find.byKey(const ValueKey('profile.sheet.scroll'));
final _dock = find.byType(OriginLiquidDock);

Future<void> _show(
  WidgetTester tester,
  Finder target, {
  bool sheet = false,
}) async {
  if (target.hitTestable().evaluate().isEmpty) {
    final scrollable = find
        .descendant(
          of: sheet ? _sheet : _page,
          matching: find.byType(Scrollable),
        )
        .first;
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 140, scrollable: scrollable);
    }
    await Scrollable.ensureVisible(tester.element(target), alignment: .35);
  }
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> _tap(
  WidgetTester tester,
  Finder target, {
  bool sheet = false,
}) async {
  await _show(tester, target, sheet: sheet);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  late _Auth auth;
  late List<String> activities;
  late int joins;
  late int opened;
  late String? clipboard;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: '星辰',
      packageName: 'top.syncwe.xingchen',
      version: '1.1.21',
      buildNumber: '137',
      buildSignature: '',
    );
    NetworkLogController.instance.setConnected(false);
    auth = _Auth();
    activities = [];
    joins = 0;
    opened = 0;
    clipboard = null;
  });

  Widget app({
    ProfileRepository? repository,
    Color? sheetBg,
    Brightness brightness = Brightness.light,
    bool dock = false,
    bool routeToRoom = true,
    double textScale = 1,
    int? historyCount,
    int? albumCount,
    VoidCallback? openHistory,
    VoidCallback? openAlbum,
    AppUpdate? appUpdate,
  }) => MaterialApp(
    theme: ThemeData(
      bottomSheetTheme: BottomSheetThemeData(modalBackgroundColor: sheetBg),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF356AE6),
        brightness: brightness,
      ),
      scaffoldBackgroundColor: brightness == Brightness.light
          ? const Color(0xFFF7F8FC)
          : null,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      extendBody: dock,
      bottomNavigationBar: dock
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: SizedBox(
                  height: OriginLiquidDock.height,
                  child: OriginLiquidDock(
                    selected: 3,
                    pages: const [
                      (title: '房间', icon: Icons.meeting_room_outlined),
                      (title: '片库', icon: Icons.video_library_outlined),
                      (title: '片源', icon: Icons.link_outlined),
                      (title: '我的', icon: Icons.person_outline),
                    ],
                    onSelect: (_) {},
                  ),
                ),
              ),
            )
          : null,
      body: ValueListenableBuilder<Room?>(
        valueListenable: auth.room,
        builder: (_, room, _) => ProfilePage(
          auth: auth,
          repository: repository,
          room: room,
          join: () => joins++,
          openRoom: routeToRoom ? () => opened++ : null,
          activity: activities.add,
          openHistory: openHistory,
          openAlbum: openAlbum,
          historyCount: historyCount,
          albumCount: albumCount,
          appUpdate: appUpdate,
        ),
      ),
    ),
  );

  void mockClipboard(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  testWidgets('个人卡只显示线路标签，切换主备不暴露服务器地址', (t) async {
    NetworkLogController.instance.setConnected(true);
    for (final (host, label) in [
      ('watch.xin0703.xyz', '主通道'),
      ('watch.xzkb0703.xyz', '备用通道'),
    ]) {
      auth.adminPage = Uri.https(host, '/admin');
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(find.textContaining(host), findsNothing);
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(host))), findsNothing);
    }
  });

  testWidgets('设置账号卡立即复用本机昵称和头像，保存后联动，退出不残留', (t) async {
    final local = LocalProfileRepository(auth: auth);
    auth.room.value = _room();
    await local.save(
      auth.accountScope!,
      const UserProfile(displayName: '月光', avatarGlyph: 2),
    );
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _tap(t, find.byTooltip('设置'));
    expect(find.text('月光'), findsOneWidget);
    expect(find.text('@alice · CINEMA7'), findsOneWidget);
    expect(t.widget<UserAvatar>(find.byType(UserAvatar)).glyph, 2);
    await local.save(
      auth.accountScope!,
      const UserProfile(displayName: '星光', avatarGlyph: 4),
    );
    await t.pump();
    expect(find.text('星光'), findsOneWidget);
    expect(t.widget<UserAvatar>(find.byType(UserAvatar)).glyph, 4);
    auth.signedIn.value = false;
    await t.pump();
    expect(find.text('星光'), findsNothing);
  });

  testWidgets('星海主卡、2×2 无边框磁贴和连接恢复入口', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    final pageContext = tester.element(_page);
    final theme = Theme.of(tester.element(find.byType(ProfilePage)));
    expect(theme.colorScheme.surface, isNot(theme.scaffoldBackgroundColor));
    expect(
      pageContext.findAncestorWidgetOfExactType<ColoredBox>()?.color,
      theme.colorScheme.surface,
    );
    final hero = find.byType(ProfileHero);
    final decorations = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: hero, matching: find.byType(DecoratedBox)),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .toList();
    final cover = tester.getRect(find.byKey(const ValueKey('profile.cover')));
    final avatar = tester.getRect(find.byType(UserAvatar));
    expect(cover.height, 108);
    expect(avatar.size, const Size.square(72));
    expect(avatar.center.dy, cover.bottom);
    expect(find.textContaining('watch.example.test'), findsNothing);
    expect(find.text('尚未设置签名'), findsNothing);
    expect(decorations.any((d) => d.gradient is LinearGradient), isTrue);
    expect(decorations.any((d) => d.gradient is RadialGradient), isTrue);
    for (final label in ['alice', '@alice', '个人账号', '编辑', '随时开播']) {
      expect(
        find.descendant(of: hero, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.byTooltip('本机已保存 · 待云端同步'), findsNothing);
    expect(find.text('未连接'), findsOneWidget);

    final rects = [
      for (final id in ['history', 'album', 'favorites', 'room'])
        tester.getRect(_shortcut(id)),
    ];
    expect(rects.map((rect) => rect.width).toSet(), hasLength(1));
    expect(rects[0].top, rects[1].top);
    expect(rects[2].top, rects[3].top);
    expect(rects[0].left, rects[2].left);
    expect(rects[1].left, rects[3].left);
    expect(rects[0].bottom, lessThan(rects[2].top));
    for (final id in ['history', 'album', 'favorites', 'room']) {
      expect(tester.widget<Material>(_shortcut(id)).shape, isNull);
    }
    for (final (id, label) in [
      ('history', '查看记录'),
      ('album', '暂未开放'),
      ('favorites', '入房后查看'),
      ('room', '加入房间'),
    ]) {
      expect(tester.widget<Text>(_detail(id)).data, label);
    }

    NetworkLogController.instance.setConnected(true);
    await tester.pumpAndSettle();
    expect(find.text('自定义通道'), findsOneWidget);
    final dot = find.byKey(const ValueKey('profile.connection.dot'));
    expect(tester.widget<Icon>(dot).color, const Color(0xFF70F6CA));
    auth.recovering.value = true;
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(dot).color, const Color(0xFFBAC4D8));
    await _tap(tester, find.byTooltip('立即重连'));
    expect(auth.retries, 1);

    await _tap(tester, find.text('观影相册'));
    expect(find.text('观影相册暂未开放'), findsOneWidget);
    await _tap(tester, find.text('观影历史'));
    await _tap(tester, find.text('我的收藏'));
    await _tap(tester, find.text('加入房间'));
    expect(joins, 3);
    expect(activities, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('历史与相册可独立打开，真实数量含零并随父组件更新', (tester) async {
    var historyOpens = 0;
    var albumOpens = 0;
    Widget withCounts(int history, int album) => app(
      historyCount: history,
      albumCount: album,
      openHistory: () => historyOpens++,
      openAlbum: () => albumOpens++,
    );
    await tester.pumpWidget(withCounts(12, 0));
    expect(tester.widget<Text>(_detail('history')).data, '12 条记录');
    expect(tester.widget<Text>(_detail('album')).data, '0 张照片');
    expect(tester.widget<Text>(_detail('history')).style!.fontFeatures, const [
      FontFeature.tabularFigures(),
    ]);
    await _tap(tester, find.text('观影历史'));
    await _tap(tester, find.text('观影相册'));
    expect((historyOpens, albumOpens, joins), (1, 1, 0));
    expect(activities, isEmpty);

    await tester.pumpWidget(withCounts(0, 7));
    expect(tester.widget<Text>(_detail('history')).data, '0 条记录');
    expect(tester.widget<Text>(_detail('album')).data, '7 张照片');
  });

  testWidgets('房号、在线人数与去重收藏使用真实数据，磁贴可复制和管理', (tester) async {
    mockClipboard(tester);
    auth.room.value = _room();
    auth.ownedRoomId = 'CINEMA7';
    final cacheScope = auth.cacheScope(auth.room.value!)!;
    SharedPreferences.setMockInitialValues({
      'library.local.$cacheScope': ['film-1', 'film-1', 'film-2'],
      'library.local.other-account': ['x', 'y', 'z'],
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('房主'), findsOneWidget);
    expect(find.text('CINEMA7 · 6 人在线'), findsOneWidget);
    expect(find.text('2 部收藏'), findsOneWidget);
    await _tap(tester, find.text('我的收藏'));
    await _tap(tester, find.text('观影历史'));
    expect(activities, ['我的收藏', '观看历史']);
    await _tap(tester, find.byTooltip('复制房号'));
    expect(clipboard, 'CINEMA7');
    expect(find.text('房号已复制'), findsOneWidget);

    await _tap(tester, find.text('我的放映室'));
    expect(find.text('月面放映'), findsOneWidget);
    await _tap(tester, find.text('进入放映室'), sheet: true);
    expect(opened, 1);
    await _tap(tester, find.text('我的放映室'));
    await _tap(tester, find.text('切换房间'), sheet: true);
    expect(joins, 1);

    auth.room.value = _room(id: 'OTHER2', files: []);
    await tester.pumpAndSettle();
    expect(find.text('0 部收藏'), findsOneWidget);
    expect(find.textContaining('CINEMA7'), findsNothing);
    expect(find.text('OTHER2 · 6 人在线'), findsOneWidget);

    await tester.pumpWidget(app(routeToRoom: false));
    await _tap(tester, find.text('我的放映室'));
    await _tap(tester, find.text('进入放映室'), sheet: true);
    expect(joins, 2);
  });

  testWidgets('疑似片源链接整段替换，正常片名保留', (tester) async {
    await tester.pumpWidget(app());
    for (final title in [
      'HTTPS://viewer:private@cdn.example.test/path?signature=old#fragment',
      '播放 s3://cdn.example.test/item',
      '//cdn.example.test/opaque',
      'cdn.example.test/item',
      'viewer:private@localhost',
      'movie.mp4?x=old',
      'movie.mp4#fragment',
      'file:/private/item',
      'content:/media/private/item',
      'access_token=demo',
      'token=demo',
      'signature=demo',
      'auth_key=demo',
      'https%253A%252F%252Fcdn.example.test%252Fitem',
      '   ',
    ]) {
      auth.room.value = _room(title: title);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('我的放映室'));
      expect(find.text('房间 CINEMA7'), findsOneWidget);
      expect(find.text(title, skipOffstage: false), findsNothing);
      await _tap(tester, find.byTooltip('关闭'), sheet: true);
    }
    for (final title in ['谁在月球？', '#Alive', 'What?Ever', '电影 #重映']) {
      auth.room.value = _room(title: title);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('我的放映室'));
      expect(find.text(title), findsOneWidget);
      await _tap(tester, find.byTooltip('关闭'), sheet: true);
    }
  });

  testWidgets('HTTP 切号前后账号域为空，也会关闭旧房间管理弹窗', (tester) async {
    auth.adminPage = null;
    auth.ownedRoomId = 'HTTP-OLD-ROOM';
    await tester.pumpWidget(app());
    final manage = find.byTooltip('我的房间管理');
    await _show(tester, manage);
    await tester.tap(manage.hitTestable());
    // Only the username changes before the first sheet build.
    auth.username = 'bob';
    auth.ownedRoomId = 'HTTP-BOB-ROOM';
    expect(auth.accountScope, isNull);
    await tester.pump();
    expect(find.text('HTTP-OLD-ROOM', skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);

    await _tap(tester, manage);
    expect(find.text('HTTP-BOB-ROOM'), findsOneWidget);
    auth.username = 'carol';
    auth.ownedRoomId = 'HTTP-CAROL-ROOM';
    auth.recovering.value = true;
    await tester.pumpAndSettle();
    expect(find.text('HTTP-BOB-ROOM'), findsNothing);
    expect(_sheet, findsNothing);
    await _tap(tester, manage);
    expect(find.text('HTTP-CAROL-ROOM'), findsOneWidget);
  });

  testWidgets('弹窗首帧前切号，旧资料和旧自建房不构建且路由关闭', (tester) async {
    final repository = LocalProfileRepository(auth: auth);
    await repository.save(
      auth.accountScope!,
      const UserProfile(displayName: '旧账号专属资料'),
    );
    auth.ownedRoomId = 'OLD-PRIVATE-ROOM';
    await tester.pumpWidget(app(repository: repository));
    await tester.pumpAndSettle();

    final edit = find.byTooltip('编辑资料');
    await _show(tester, edit);
    await tester.tap(edit);
    // No pump between pushing the route and changing the account.
    auth.username = 'bob';
    auth.recovering.value = true;
    await tester.pump();
    expect(find.byType(ProfileEditor, skipOffstage: false), findsNothing);
    expect(find.byType(TextField, skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    expect(find.text('bob'), findsOneWidget);

    final manage = find.byTooltip('我的房间管理');
    await _show(tester, manage);
    await tester.tap(manage);
    auth.adminPage = Uri.https('other.example.test', '/admin');
    auth.ownedRoomId = null;
    auth.recovering.value = false;
    await tester.pump();
    expect(find.text('OLD-PRIVATE-ROOM', skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    final scroll = find.descendant(
      of: _page,
      matching: find.byType(Scrollable),
    );
    tester.state<ScrollableState>(scroll).position.jumpTo(0);
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('编辑资料'));
    expect(find.byType(ProfileEditor), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
  });

  testWidgets('编辑资料贴底并沿用主题实底，头像、外置标签和双列状态适配窄屏', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    const sheetBg = Color(0xff202128);
    await t.pumpWidget(app(brightness: Brightness.dark, sheetBg: sheetBg));
    await t.pumpAndSettle();
    await _tap(t, find.byTooltip('编辑资料'));
    final surface = find.ancestor(
      of: _sheet,
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.color == sheetBg,
      ),
    );
    expect(t.getBottomLeft(surface).dy, closeTo(780, .01));
    expect(
      find.ancestor(of: _sheet, matching: find.byType(GlassSurface)),
      findsNothing,
    );
    Finder inside(Finder target) =>
        find.descendant(of: _sheet, matching: target);
    final avatar = inside(find.byType(UserAvatar));
    expect(t.getSize(avatar), const Size.square(88));
    expect(t.getCenter(avatar).dx, 180);
    expect(inside(find.byIcon(Icons.camera_alt_rounded)), findsOneWidget);
    expect(find.text('图片头像会立即同步到云端'), findsNothing);
    expect(find.text('头像配色'), findsOneWidget);
    expect(find.text('预设图标'), findsOneWidget);
    final fields = inside(find.byType(TextField));
    for (final (i, label) in ['昵称', '个人签名'].indexed) {
      expect(
        t.getBottomLeft(inside(find.text(label))).dy,
        lessThan(t.getTopLeft(fields.at(i)).dy),
      );
    }
    await t.enterText(fields.first, '小🌙');
    await t.pumpAndSettle();
    expect(find.text('2/20'), findsOneWidget);
    final positions = [
      for (final status in ProfileStatus.values)
        t.getCenter(inside(find.text(status.label))),
    ];
    expect(positions[0].dy, positions[1].dy);
    expect(positions[2].dy, positions[3].dy);
    expect(positions[0].dx, positions[2].dx);
    expect(positions[1].dx, positions[3].dx);
    expect(positions[0].dy, lessThan(positions[2].dy));
    await _tap(t, find.byTooltip('关闭'), sheet: true);
    expect(find.text('小🌙'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('编辑资料即时呈现，重新读取仍保留且账号和服务器各自隔离', (tester) async {
    final alice = auth.accountScope!;
    final repository = LocalProfileRepository(auth: auth);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('编辑头像'));

    expect(find.text('编辑资料'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(tester.widget<TextField>(fields.at(0)).maxLength, 20);
    expect(tester.widget<TextField>(fields.at(1)).maxLength, 40);
    await tester.enterText(fields.at(0), '月光');
    await tester.enterText(fields.at(1), '等一场周五电影');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('寻片中'), sheet: true);
    await _tap(tester, find.byTooltip('极光绿'), sheet: true);
    await _tap(tester, find.byTooltip('月亮头像'), sheet: true);
    await _tap(tester, find.text('保存资料'), sheet: true);

    expect(_sheet, findsNothing);
    for (final label in ['月光', '等一场周五电影', '寻片中']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('本机已保存 · 待云端同步'), findsOneWidget);
    final avatar = tester.widget<ProfileAvatar>(find.byType(ProfileAvatar));
    expect((avatar.palette, avatar.glyph), (2, 2));

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final stored = await repository.load(alice);
    expect(stored?.toJson(), containsPair('statusTag', 'browsing'));
    expect(stored?.displayName, '月光');
    expect(stored?.bio, '等一场周五电影');
    expect(stored?.avatarPalette, 2);
    expect(stored?.avatarGlyph, 2);
    expect(stored?.updatedAt?.isUtc, isTrue);
    expect(stored?.synced, isFalse);
    expect(stored?.avatarUrl, isNull);

    auth.username = 'bob';
    auth.recovering.value = true;
    await tester.pumpAndSettle();
    expect(find.text('月光'), findsNothing);
    expect(find.text('bob'), findsOneWidget);
    expect(find.byTooltip('本机已保存 · 待云端同步'), findsNothing);
    expect(await repository.load(auth.accountScope!), isNull);

    auth.username = 'alice';
    auth.adminPage = Uri.https('another.example.test', '/admin');
    auth.recovering.value = false;
    await tester.pumpAndSettle();
    expect(find.text('月光'), findsNothing);
    expect(await repository.load(auth.accountScope!), isNull);

    auth.adminPage = Uri.https('watch.example.test', '/admin');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('月光'), findsOneWidget);
  });

  testWidgets('忽略旧账号的延迟读取，切换账号时关闭旧编辑器', (tester) async {
    final alice = auth.accountScope!;
    final local = LocalProfileRepository(auth: auth);
    final repository = _DelayedProfileRepository(local, alice);
    await tester.pumpWidget(app(repository: repository));
    await tester.pumpAndSettle();
    auth.username = 'bob';
    auth.recovering.value = true;
    final bob = auth.accountScope!;
    repository.firstAccount.complete(const UserProfile(displayName: '旧账号昵称'));
    await tester.pumpAndSettle();
    expect(find.text('旧账号昵称'), findsNothing);
    expect(find.text('bob'), findsOneWidget);

    await _tap(tester, find.byTooltip('编辑资料'));
    await tester.enterText(find.byType(TextField).first, '旧编辑内容');
    auth.username = 'chen';
    auth.recovering.value = false;
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    expect(find.text('旧编辑内容'), findsNothing);
    expect(await local.load(bob), isNull);
    expect(await local.load(auth.accountScope!), isNull);
  });

  testWidgets('检查更新使用同一服务，收到新版本后实时更新提示', (tester) async {
    final metadata = _UpdateMetadata();
    final update = AppUpdate(http: () => metadata);
    addTearDown(update.available.dispose);
    await tester.pumpWidget(app(appUpdate: update));
    final row = find.descendant(of: _page, matching: find.text('检查更新'));
    await _show(tester, row);
    expect(find.textContaining('发现新版'), findsNothing);
    expect(metadata.requests, isEmpty);

    await _tap(tester, row);
    final dialog = tester.widget<AppUpdateDialog>(find.byType(AppUpdateDialog));
    expect(dialog.service, same(update));
    expect(metadata.requests, AppUpdate.metadataSources);
    expect(find.text('v1.1.21 (+137) → v1.1.22 (+138)'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    await _tap(tester, find.text('稍后再说'));
    expect(find.text('发现新版 v1.1.22 (+138)'), findsOneWidget);
    update.available.value = null;
    await tester.pumpAndSettle();
    expect(find.textContaining('发现新版'), findsNothing);
  });

  testWidgets('帮助与关于显示完整内容，关于未跳转到设置', (tester) async {
    await tester.pumpWidget(app());
    await _tap(tester, find.text('使用帮助'));
    expect(find.byType(ProfileHelp), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    for (final entry in [
      '如何加入或自建放映室？',
      '如何添加网盘或网络片源？',
      '同步播放和弹幕怎么用？',
      '远程诊断码有什么用？',
    ]) {
      expect(find.text(entry), findsOneWidget);
    }
    expect(find.textContaining('「我的」页右上角的设置'), findsOneWidget);
    expect(find.textContaining('快捷偏好'), findsNothing);
    await _tap(tester, find.byTooltip('关闭'), sheet: true);
    await _tap(tester, find.text('关于星辰'));
    expect(find.byType(ProfileAbout), findsOneWidget);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.textContaining('版本 1.1.21'), findsOneWidget);
    expect(find.textContaining('构建号 137'), findsOneWidget);
    expect(find.text('Android 原生 Media3 播放引擎'), findsOneWidget);
    expect(find.textContaining('按服务器和账号隔离保存在本机'), findsOneWidget);
  });

  testWidgets('清理仅在玻璃弹窗确认后清除当前房间网盘缓存', (tester) async {
    auth.room.value = _room();
    final room = auth.room.value!;
    final scope = auth.cacheScope(room)!;
    final own = DriveCache(scope, room.id, true).key;
    final member = DriveCache(scope, room.id, false).key;
    final other = DriveCache('another-account', room.id, false).key;
    final favorites = 'library.local.$scope';
    SharedPreferences.setMockInitialValues({
      own: 'cached',
      member: 'cached',
      other: 'cached',
      favorites: ['one'],
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(app());
    final row = find.text('清除当前房间片源缓存');
    await _tap(tester, row);
    expect(find.byType(GlassSurface), findsOneWidget);
    await _tap(tester, find.text('取消'));
    expect(prefs.containsKey(own), isTrue);
    await _tap(tester, row);
    await _tap(tester, find.text('清除缓存'));
    expect(prefs.getKeys(), {other, favorites});
    expect(find.text('已清除当前房间片源缓存'), findsOneWidget);
  });

  testWidgets('确认期间切房会保留原房间和新房间的缓存', (tester) async {
    final previous = _room();
    final next = _room(id: 'OTHER2');
    auth.room.value = previous;
    final oldCache = DriveCache(
      auth.cacheScope(previous)!,
      previous.id,
      true,
    ).key;
    auth.room.value = next;
    final newCache = DriveCache(auth.cacheScope(next)!, next.id, true).key;
    auth.room.value = previous;
    SharedPreferences.setMockInitialValues({oldCache: 'old', newCache: 'new'});
    await tester.pumpWidget(app());
    await _tap(tester, find.text('清除当前房间片源缓存'));
    auth.room.value = next;
    await tester.pumpAndSettle();
    await _tap(tester, find.text('清除缓存'));
    expect(find.text('房间或账号已变化，请重试'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getKeys(), {
      oldCache,
      newCache,
    });
  });

  testWidgets('缓存移除返回 false 时提示失败并可重试', (tester) async {
    final room = auth.room.value = _room();
    final scope = auth.cacheScope(room)!;
    final ownerKey = DriveCache(scope, room.id, true).key;
    final memberKey = DriveCache(scope, room.id, false).key;
    final store = _FailingRemovalStore({
      'flutter.$ownerKey': 'owner',
      'flutter.$memberKey': 'member',
    }, 'flutter.$ownerKey');
    SharedPreferencesStorePlatform.instance = store;
    await tester.pumpWidget(app());
    final row = find.text('清除当前房间片源缓存');
    await _tap(tester, row);
    await _tap(tester, find.text('清除缓存'));
    expect(find.text('清除失败，请重试'), findsOneWidget);
    expect(find.text('已清除当前房间片源缓存'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {ownerKey});
    store.reject = false;
    await _tap(tester, row);
    await _tap(tester, find.text('清除缓存'));
    expect(find.text('已清除当前房间片源缓存'), findsOneWidget);
    expect(prefs.getKeys(), isEmpty);
  });

  testWidgets('退出登录的玻璃确认支持取消且确认只退出一次', (tester) async {
    await tester.pumpWidget(app());
    final logout = _logout;
    await _tap(tester, logout);
    expect(find.text('退出登录？'), findsOneWidget);
    expect(find.byType(GlassSurface), findsOneWidget);
    final confirm = find.descendant(
      of: find.byType(GlassSurface),
      matching: find.widgetWithText(FilledButton, '退出登录'),
    );
    final context = tester.element(confirm);
    final backgroundColor = tester
        .widget<FilledButton>(confirm)
        .style
        ?.backgroundColor
        ?.resolve({});
    expect(backgroundColor, Theme.of(context).colorScheme.error);
    await _tap(tester, find.text('取消'));
    expect(auth.logouts, 0);
    await _tap(tester, logout);
    await _tap(tester, confirm);
    expect(auth.logouts, 1);
  });

  testWidgets('从我的页确认退出会清空实际会话的三类诊断记录', (tester) async {
    const vault = MethodChannel('test/profile-logout');
    const biliVault = MethodChannel('xingchen/bili');
    const douyinVault = MethodChannel('xingchen/douyin');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(vault, (_) async => null);
    messenger.setMockMethodCallHandler(biliVault, (_) async => null);
    messenger.setMockMethodCallHandler(douyinVault, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(douyinVault, null));
    addTearDown(() => messenger.setMockMethodCallHandler(biliVault, null));
    addTearDown(() => messenger.setMockMethodCallHandler(vault, null));
    final session = AuthService.forTest(vault)..signedIn.value = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(
            room: null,
            auth: session,
            join: () {},
            activity: (_) {},
          ),
        ),
      ),
    );
    NetworkLogController.instance.add('previous account network');
    VideoLog.instance.add('previous account playback');
    ArtworkLog.instance.add('previous account artwork');
    final revision = RemoteDiagnostics.sessionRevision;

    await _tap(tester, _logout);
    expect(RemoteDiagnostics.sessionRevision, revision);
    await _tap(tester, find.text('取消'));
    expect(RemoteDiagnostics.encode(), contains('previous account'));

    await _tap(tester, _logout);
    final confirm = find.widgetWithText(FilledButton, '退出登录').hitTestable();
    await _tap(tester, confirm);
    expect(session.signedIn.value, isFalse);
    expect(RemoteDiagnostics.sessionRevision, revision + 1);
    final report = RemoteDiagnostics.build(auth: session);
    expect(NetworkLogController.instance.entries, isEmpty);
    final network = (report['network'] as List).single as Map;
    expect(network['message'], contains('role=none'));
    expect(report['playback'], isEmpty);
    expect(report['artwork'], isEmpty);
  });

  testWidgets('房间管理展开前或展开后切房，旧房间片名不会保留', (tester) async {
    auth.room.value = _room(title: '旧房间影片');
    await tester.pumpWidget(app());
    final tile = find.text('我的放映室');
    await _show(tester, tile);
    await tester.tap(tile.hitTestable());
    auth.room.value = _room(id: 'OTHER2', title: '第二房间影片');
    await tester.pump();
    expect(find.text('旧房间影片', skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);

    await _tap(tester, tile);
    expect(find.text('第二房间影片'), findsOneWidget);
    auth.room.value = _room(id: 'THIRD3', title: '第三房间影片');
    await tester.pumpAndSettle();
    expect(find.text('第二房间影片', skipOffstage: false), findsNothing);
    expect(_sheet, findsNothing);
    await _tap(tester, tile);
    expect(find.text('第三房间影片'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    for (final joined in [false, true]) {
      testWidgets('$brightness 入房=$joined 矮横屏、字体与键盘下页面和弹窗可滚至末尾', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 360);
        tester.view.padding = const FakeViewPadding(bottom: 20);
        tester.view.viewPadding = const FakeViewPadding(bottom: 20);
        addTearDown(tester.view.reset);
        if (joined) {
          auth.room.value = _room();
          auth.ownedRoomId = 'CINEMA7';
        }
        await tester.pumpWidget(
          app(brightness: brightness, dock: true, textScale: 1.5),
        );
        await tester.pumpAndSettle();
        final context = tester.element(_page);
        final padding = tester.widget<ListView>(_page).padding as EdgeInsets;
        expect(padding.bottom, 28 + MediaQuery.paddingOf(context).bottom);
        expect(tester.takeException(), isNull);

        await _tap(tester, find.byTooltip('编辑资料'));
        tester.view.viewInsets = const FakeViewPadding(bottom: 170);
        await tester.pumpAndSettle();
        await _show(tester, find.text('保存资料'), sheet: true);
        expect(
          tester.getBottomRight(find.text('保存资料').hitTestable()).dy,
          lessThan(190),
        );
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await _tap(tester, find.byTooltip('关闭'), sheet: true);

        for (final (entry, lastItem) in [
          (joined ? find.text('我的放映室') : find.byTooltip('我的房间管理'), '打开服务器管理页'),
          (find.text('使用帮助'), '远程诊断码有什么用？'),
          (find.text('关于星辰'), '账号与隐私'),
        ]) {
          await _tap(tester, entry);
          expect(find.byType(BottomSheet), findsOneWidget);
          await _show(tester, find.text(lastItem), sheet: true);
          expect(tester.takeException(), isNull);
          await _tap(tester, find.byTooltip('关闭'), sheet: true);
        }

        if (joined) {
          await _tap(tester, find.text('清除当前房间片源缓存'));
          expect(find.text('清除当前房间片源缓存？'), findsOneWidget);
          expect(find.text('清除缓存').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          await _tap(tester, find.text('取消'));
        }

        final logout = _logout;
        await _show(tester, logout);
        final scrollable = find.descendant(
          of: _page,
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          tester.getBottomRight(logout).dy,
          lessThan(tester.getTopLeft(_dock).dy),
        );
        await _tap(tester, logout);
        expect(
          find.widgetWithText(FilledButton, '退出登录').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('资料契约用稳定键与 UTC，限制字素长度和头像索引，不存 URL 凭据', () async {
    final repository = LocalProfileRepository(auth: auth);
    final scope = auth.accountScope!;
    final profile = UserProfile(
      displayName: List.filled(21, '👩🏽‍🚀').join(),
      bio: List.filled(41, '星').join(),
      avatarGlyph: 9,
      avatarPalette: -1,
      avatarUrl: 'https://example.test/avatar?private=placeholder',
      statusTag: ProfileStatus.watching,
      updatedAt: DateTime.utc(2026, 12, 29),
    );
    await repository.save(scope, profile);
    final read = (await repository.load(scope))!;
    expect(read.displayName.characters.length, 20);
    expect(read.bio.characters.length, 40);
    expect(read.avatarGlyph, 0);
    expect(read.avatarPalette, 0);
    expect(read.avatarUrl, isNull);
    expect(read.toJson()['statusTag'], 'watching');
    expect(read.toJson()['updatedAt'], '2026-12-29T00:00:00.000Z');
    expect(const UserProfile().nameFor('alice'), 'alice');
  });
}

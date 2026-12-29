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
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/drive_cache.dart';
import 'package:xingchen/profile/profile_components.dart';
import 'package:xingchen/profile/profile_sheets.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/profile_store.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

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
  Future<ProfileStats> loadStats(String? scope, Room? room) =>
      local.loadStats(scope, room);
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

Finder _stat(String name) => find.byKey(ValueKey('profile.stat.$name'));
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
      version: '1.1.19',
      buildNumber: '135',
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
    Brightness brightness = Brightness.light,
    bool dock = false,
    bool routeToRoom = true,
    double textScale = 1,
  }) => MaterialApp(
    theme: ThemeData(brightness: brightness),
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

  testWidgets('未入房统计留空，加入与连接恢复入口可用', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('alice'), findsOneWidget);
    expect(find.text('@alice'), findsOneWidget);
    expect(find.text('watch.example.test'), findsOneWidget);
    expect(find.text('尚未加入放映室'), findsOneWidget);
    for (final metric in ['members', 'favorites', 'sources']) {
      expect(tester.widget<Text>(_stat(metric)).data, '—');
    }
    expect(find.text('本机已保存 · 待云端同步'), findsNothing);
    expect(find.text('未连接'), findsOneWidget);

    NetworkLogController.instance.setConnected(true);
    await tester.pumpAndSettle();
    expect(find.text('已连接'), findsOneWidget);
    auth.recovering.value = true;
    await tester.pumpAndSettle();
    expect(find.text('恢复中'), findsOneWidget);
    await _tap(tester, find.text('恢复中'));
    expect(auth.retries, 1);

    await _tap(tester, find.text('在线成员'));
    await _tap(tester, find.text('加入或创建房间'));
    expect(joins, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('房间号、片名、成员、片源和去重收藏来自真实房间及本机数据', (tester) async {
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

    for (final text in ['CINEMA7', '房主', '自建房', '月面放映', '房间正在播放', '+2']) {
      expect(find.text(text), findsOneWidget);
    }
    for (final (metric, value) in [
      ('members', '6'),
      ('favorites', '2'),
      ('sources', '5'),
    ]) {
      expect(tester.widget<Text>(_stat(metric)).data, value);
    }
    await _tap(tester, _stat('favorites'));
    await _tap(tester, _stat('sources'));
    expect(activities, ['我的收藏', '观看历史']);
    await _tap(tester, find.byTooltip('复制房号'));
    expect(clipboard, 'CINEMA7');
    expect(find.text('房号已复制'), findsOneWidget);
    await _tap(tester, find.text('进入放映室'));
    expect(opened, 1);
    await _tap(tester, find.widgetWithText(OutlinedButton, '切换房间'));
    expect(joins, 1);

    auth.room.value = _room(id: 'OTHER2', files: []);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(_stat('favorites')).data, '0');
    expect(tester.widget<Text>(_stat('sources')).data, '0');
    expect(find.text('CINEMA7'), findsNothing);

    await tester.pumpWidget(app(routeToRoom: false));
    await _tap(tester, find.text('进入放映室'));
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
      expect(find.text('房间 CINEMA7'), findsOneWidget);
      expect(find.text(title), findsNothing);
    }
    for (final title in ['谁在月球？', '#Alive', 'What?Ever', '电影 #重映']) {
      auth.room.value = _room(title: title);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('HTTP 切号前后账号域为空，也会关闭旧房间管理弹窗', (tester) async {
    auth.adminPage = null;
    auth.ownedRoomId = 'HTTP-OLD-ROOM';
    await tester.pumpWidget(app());
    final manage = find.text('我的房间管理');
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

    final edit = find.widgetWithIcon(IconButton, Icons.edit_outlined);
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

    final manage = find.text('我的房间管理');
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
    for (final label in ['月光', '等一场周五电影', '寻片中', '本机已保存 · 待云端同步']) {
      expect(find.text(label), findsOneWidget);
    }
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
    expect(find.text('本机已保存 · 待云端同步'), findsNothing);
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

  testWidgets('主题三段切换、弹幕和账号续播偏好持久化', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    for (final (label, mode) in [
      ('浅色', ThemeMode.light),
      ('深色', ThemeMode.dark),
      ('跟随系统', ThemeMode.system),
    ]) {
      await _tap(tester, find.text(label));
      expect(auth.themeMode.value, mode);
      expect(
        (await SharedPreferences.getInstance()).getString('themeMode'),
        mode.name,
      );
    }

    final danmaku = find.widgetWithText(LiquidSwitchTile, '视频弹幕');
    final resume = find.widgetWithText(LiquidSwitchTile, '自动续播');
    expect(tester.widget<LiquidSwitchTile>(danmaku).value, isTrue);
    expect(tester.widget<LiquidSwitchTile>(resume).value, isTrue);
    await _tap(tester, find.text('视频弹幕'));
    await _tap(tester, find.text('自动续播'));
    expect(auth.danmakuEnabled.value, isFalse);
    expect(tester.widget<LiquidSwitchTile>(resume).value, isFalse);

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getBool('danmakuEnabled'), isFalse);
    expect(await PlaybackPreferences(auth.accountScope!).read(), isFalse);
    final otherScope = jsonEncode([auth.adminPage!.origin, 'bob']);
    expect(await PlaybackPreferences(otherScope).read(), isTrue);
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
    await _tap(tester, find.byTooltip('关闭'), sheet: true);
    await _tap(tester, find.text('关于星辰'));
    expect(find.byType(ProfileAbout), findsOneWidget);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.textContaining('版本 1.1.19'), findsOneWidget);
    expect(find.textContaining('构建号 135'), findsOneWidget);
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
    final logout = find.widgetWithText(OutlinedButton, '退出登录');
    await _tap(tester, logout);
    expect(find.text('退出登录？'), findsOneWidget);
    expect(find.byType(GlassSurface), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '退出登录');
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

        for (final (label, lastItem) in [
          ('我的房间管理', '打开服务器管理页'),
          ('使用帮助', '远程诊断码有什么用？'),
          ('关于星辰', '账号与隐私'),
        ]) {
          await _tap(tester, find.text(label));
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

        final logout = find.widgetWithText(OutlinedButton, '退出登录');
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

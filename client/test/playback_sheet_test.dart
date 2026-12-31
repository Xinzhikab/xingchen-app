import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/kazumi/info/info_page.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/playback_sheet.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/source_discovery.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';

import 'theme_pack/fixtures.dart';

const _shape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
);
const _file = {
  'id': 'film',
  'work': 'w',
  'title': '原盘',
  'provider': 'openlist',
  'versionTags': ['4K'],
};
final _movie = LibraryEntry([_file], {'title': '末班列车', 'external': 'movie:1'});

class _Owner extends AuthService {
  _Owner(List<Map> files, {Map? playing})
    : super.forTest(const MethodChannel('test/playback-sheet')) {
    room.value = Room.parse({
      'id': 'A',
      'ownerUsername': username,
      'files': [...files, ?playing],
      if (playing != null) 'playback': {'fileId': playing['id']},
    });
  }

  @override
  String get username => 'owner';
  @override
  String get accountScope => 'test-owner';
  @override
  String? cacheScope(Room expected) =>
      expected.id == room.value?.id ? 'test-owner/${expected.id}' : null;
  @override
  bool get canManageDrive => room.value != null;

  final calls = <(String, Map)>[];
  final warmed = <(String, Object?)>[];
  Completer<void>? warming;

  @override
  Future<void> prewarmRoomStream(Room r, Map file) async {
    warmed.add((r.id, file['id']));
    await warming?.future;
  }

  final queue = Completer<Map<String, dynamic>>();
  final rules = Completer<Map<String, dynamic>>();
  bool failSelection = false;

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room expected,
    String event,
    Map<String, dynamic> fields,
  ) async {
    calls.add((event, fields));
    if (event == 'queue-action') return queue.future;
    if (event == 'select-file') {
      if (failSelection) throw StateError('test error');
      room.value = Room.parse({
        ...expected.data,
        'playback': {
          'fileId': fields['fileId'],
          'selectionVersion': expected.selection + 1,
          'isPlaying': true,
        },
      });
    }
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> driveRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) {
    calls.add(('drive', fields));
    return rules.future;
  }
}

void _viewport(WidgetTester t, Size size, {double bottom = 0}) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.viewPadding = FakeViewPadding(bottom: bottom);
  t.view.padding = FakeViewPadding(bottom: bottom);
  addTearDown(t.view.reset);
}

Finder _surfaceOf(Finder child) => find
    .ancestor(
      of: child,
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.shape == _shape,
      ),
    )
    .first;

Finder _inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Widget _app({
  LibraryEntry? item,
  ThemeData? theme,
  _Owner? auth,
  VoidCallback? onPlay,
  Map? personal,
}) {
  final entry = item ?? _movie;
  final room = auth?.room.value ?? Room.parse({'id': 'A'})!;
  return MaterialApp(
    theme: theme,
    home: InfoPage(
      item: entry,
      room: room,
      playback: (_, item) => PlaybackSheet(
        service: auth,
        item: item,
        room: room,
        favorite: null,
        onPlay: onPlay ?? () => fail('意外打开播放器'),
        personal: personal,
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name} 单集抽屉贴底收高、保留安全区且在右侧关闭', (t) async {
      _viewport(t, const Size(390, 844), bottom: 28);
      final theme = ThemeData(brightness: brightness);
      await t.pumpWidget(_app(theme: theme));
      await _tap(t, find.text('开始观看'));
      final playback = find.byType(PlaybackSheet);
      final surface = _surfaceOf(playback);
      final bounds = t.getRect(surface);
      expect(bounds.left, 0);
      expect(bounds.right, 390);
      expect(bounds.bottom, 844);
      expect(bounds.height, lessThan(310));
      expect(t.widget<Material>(surface).color, theme.colorScheme.surface);
      expect(t.widget<Material>(surface).clipBehavior, Clip.antiAlias);
      expect(t.getRect(playback).bottom, bounds.bottom - 28);
      final title = _inside(playback, find.text(_movie.title));
      final close = _inside(playback, find.byTooltip('关闭'));
      expect(t.getCenter(close).dx, greaterThan(330));
      expect(t.getTopLeft(title).dx, 20);
      expect(t.widget<Text>(title).maxLines, 2);
      expect(t.getSize(find.widgetWithText(FilledButton, '一起看')).height, 52);
      await _tap(t, close);
      expect(playback, findsNothing);
      expect(find.text('开始观看'), findsOneWidget);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name} 主题包切换同步更新主抽屉和换源抽屉', (t) async {
      _viewport(t, const Size(390, 844));
      final temp = await t.runAsync(
        () => Directory.systemTemp.createTemp('playback-theme-'),
      );
      addTearDown(() => temp!.delete(recursive: true));
      final store = ThemePackStore(root: temp!);
      final controller = ThemePackController(store: store);
      addTearDown(controller.dispose);
      final theme = ThemeData(brightness: brightness);
      await t.runAsync(() async {
        await store.importFromZipBytes(
          makeZip(
            values: {
              'colors': {
                'light': {'sheetBg': '#EEE4D9'},
                'dark': {'sheetBg': '#192D35'},
              },
            },
          ),
        );
        await controller.initialize();
      });
      await t.pumpWidget(
        ThemePackScope(
          controller: controller,
          child: _app(theme: theme),
        ),
      );
      await _tap(t, find.text('开始观看'));
      final surface = _surfaceOf(find.byType(PlaybackSheet));
      expect(t.widget<Material>(surface).color, theme.colorScheme.surface);
      await t.runAsync(() => controller.applyPack('tide'));
      await t.pumpAndSettle();
      final expected = brightness == Brightness.light
          ? const Color(0xffeee4d9)
          : const Color(0xff192d35);
      expect(t.widget<Material>(surface).color, expected);
      await _tap(t, find.text('换源'));
      final picker = _surfaceOf(find.text('切换片源'));
      expect(t.widget<Material>(picker).color, expected);
      final bounds = t.getRect(picker);
      expect(bounds.left, 0);
      expect(bounds.right, 390);
      expect(bounds.bottom, 844);
      await _tap(t, _inside(picker, find.byTooltip('关闭')));
      expect(find.text('切换片源'), findsNothing);
      expect(find.byType(PlaybackSheet), findsOneWidget);
    });
  }

  testWidgets('宽屏剧集限制高度，长列表滚动时关闭按钮保持可用', (t) async {
    const size = Size(720, 540);
    _viewport(t, size);
    final item = LibraryEntry(
      [
        for (var i = 1; i <= 55; i++)
          {
            'id': 'f$i',
            'work': 'w',
            'season': 1,
            'episode': i,
            'title': '剧集 $i',
          },
      ],
      {'title': '远方'},
    );
    await t.pumpWidget(_app(item: item));
    await _tap(t, find.text('开始观看'));
    final playback = find.byType(PlaybackSheet);
    final surface = _surfaceOf(playback);
    final bounds = t.getRect(surface);
    expect(bounds.left, 0);
    expect(bounds.right, size.width);
    expect(bounds.bottom, size.height);
    expect(bounds.height, closeTo(size.height * .82, 1));
    final close = _inside(playback, find.byTooltip('关闭'));
    final start = t.getCenter(close);
    final episode = find.byKey(const ValueKey('episode-1-24'));
    expect(episode.hitTestable(), findsNothing);
    await t.ensureVisible(episode);
    await t.pumpAndSettle();
    expect(episode.hitTestable(), findsOneWidget);
    expect(t.getCenter(close), start);
    expect(t.takeException(), isNull);
    await _tap(t, close);
    expect(playback, findsNothing);
  });

  testWidgets('房间卡可进入房间，个人进度使用圆角进度条', (t) async {
    _viewport(t, const Size(390, 844));
    final auth = _Owner(
      _movie.files,
      playing: {'id': 'other', 'work': 'other', 'title': '瑞克和莫蒂 S01E01'},
    );
    var entered = 0;
    await t.pumpWidget(
      _app(
        auth: auth,
        onPlay: () => entered++,
        personal: const {'seconds': 36, 'duration': 120},
      ),
    );
    await _tap(t, find.text('开始观看'));
    expect(find.text('个人 · 0:36'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    final progress = t.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.minHeight, 5);
    expect(progress.value, .3);
    expect(find.text('当前放映室正在播放'), findsOneWidget);
    expect(find.text('瑞克和莫蒂 S01E01'), findsOneWidget);
    expect(find.text('网盘'), findsOneWidget);
    expect(find.text('当前片源 · 4K'), findsOneWidget);
    await _tap(t, find.text('进入房间'));
    expect(entered, 1);
    expect(auth.calls, isEmpty);
    expect(find.byType(PlaybackSheet), findsNothing);
  });

  testWidgets('抽屉静默预热具体网盘文件，等待中仍可选片并关闭', (t) async {
    _viewport(t, const Size(390, 844));
    final auth = _Owner(_movie.files)..warming = Completer<void>();
    var entered = 0;
    await t.pumpWidget(_app(auth: auth, onPlay: () => entered++));
    expect(auth.warmed, isEmpty);
    await _tap(t, find.text('开始观看'));
    expect(auth.warmed, [('A', 'film')]);
    expect(auth.calls, isEmpty);
    expect(find.byType(LoadingIndicator), findsNothing);

    await _tap(t, find.text('一起看'));
    expect(entered, 1);
    expect(auth.warmed, [('A', 'film')]);
    expect(find.byType(PlaybackSheet), findsNothing);
    auth.warming!.completeError(StateError('预热失败'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.textContaining('预热失败'), findsNothing);
  });

  testWidgets('无房间会话或版本不可播时跳过预热', (t) async {
    _viewport(t, const Size(390, 844));
    final items = [
      LibraryEntry(
        [
          {..._file, 'directory': true},
        ],
        const {'title': '目录'},
      ),
      LibraryEntry(
        [
          {..._file, 'syncOnly': true},
        ],
        const {'title': '同步'},
      ),
      LibraryEntry(
        [
          {..._file, 'provider': 'local-smoke'},
        ],
        const {'title': '房间文件'},
      ),
    ];
    for (final item in items) {
      final auth = _Owner(item.files);
      await t.pumpWidget(_app(item: item, auth: auth));
      await _tap(t, find.text('开始观看'));
      expect(auth.warmed, isEmpty);
      await _tap(t, _inside(find.byType(PlaybackSheet), find.byTooltip('关闭')));
    }

    final offline = _Owner(_movie.files)..room.value = null;
    await t.pumpWidget(_app(auth: offline));
    await _tap(t, find.text('开始观看'));
    expect(offline.warmed, isEmpty);
  });

  testWidgets('房主待播防连点，选片失败可重试并进入房间', (t) async {
    _viewport(t, const Size(390, 844));
    final auth = _Owner(_movie.files);
    var entered = 0;
    await t.pumpWidget(_app(auth: auth, onPlay: () => entered++));
    await _tap(t, find.text('开始观看'));
    final queue = find.byTooltip('加入待播');
    await t.tap(queue);
    await t.pump();
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(
      t
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.playlist_add_rounded),
          )
          .onPressed,
      isNull,
    );
    await t.tap(queue);
    auth.queue.complete({'success': true});
    await t.pumpAndSettle();
    expect(auth.calls.single.$1, 'queue-action');
    expect(auth.calls.single.$2, {
      'action': 'batch-add',
      'fileIds': ['film'],
    });
    expect(find.text('已加入待播'), findsOneWidget);
    auth.failSelection = true;
    await _tap(t, find.text('一起看'));
    expect(entered, 0);
    expect(find.textContaining('未能完成操作'), findsOneWidget);
    auth.failSelection = false;
    await _tap(t, find.text('一起看'));
    expect(entered, 1);
    expect(auth.calls.last.$1, 'select-file');
    expect(auth.calls.last.$2, {'fileId': 'film'});
    expect(find.byType(PlaybackSheet), findsNothing);
  });

  testWidgets('查找片源显示新版加载器、错误反馈和键盘避让', (t) async {
    _viewport(t, const Size(390, 844));
    final auth = _Owner(_movie.files);
    await t.pumpWidget(_app(auth: auth));
    await _tap(t, find.text('开始观看'));
    await t.tap(find.text('查找片源'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 450));
    final discovery = find.byType(DiscoverySheet);
    expect(_inside(discovery, find.byType(LoadingIndicator)), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('正在读取房间规则'), findsOneWidget);
    auth.rules.complete({'success': false});
    await t.pumpAndSettle();
    expect(find.text('无法读取规则，请检查房间权限后重试'), findsOneWidget);
    expect(auth.calls.single.$1, 'drive');
    expect(auth.calls.single.$2, {'action': 'rules'});
    final surface = _surfaceOf(discovery);
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(t.getRect(surface).bottom, 524);
    expect(t.takeException(), isNull);
    await _tap(t, _inside(discovery, find.byTooltip('关闭')));
    expect(discovery, findsNothing);
    expect(find.byType(PlaybackSheet), findsOneWidget);
  });
}

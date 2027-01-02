import 'package:xingchen/room.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/sources.dart';

void main() {
  test('同片合并版本与示例房间隔离', () {
    final preview = PreviewRooms();
    final room = preview.current;
    for (final drive in ['夸克网盘', 'UC 网盘', '夸克网盘']) {
      room.drives[drive]!.selected.add('电影/星际穿越.2014.mkv');
      room.ingest(drive);
    }
    expect(room.items[16]!.sources.length, 2);
    expect(room.items[16]!.files.length, 2);
    room.favorites[true]!.add(16);
    expect(room.favorites[false], isEmpty);
    preview.current = preview.rooms.last;
    expect(preview.current.items, isEmpty);
    expect(preview.current.sources, isEmpty);
    expect(preview.current.favorites[true], isEmpty);
  });
  test('跨目录全选可撤销，重复导入去重', () {
    final d = PreviewDrive()..path = '电视剧/';
    d.toggle(d.files);
    expect(d.selected.length, 3);
    d.path = '电影/';
    d.toggle(d.files);
    expect(d.selected.length, 5);
    d.toggle(d.files);
    expect(d.selected.length, 3);
    d.imported
      ..addAll(d.selected)
      ..addAll(d.selected);
    expect(d.imported.length, 3);
  });
  test('未知文件名不会崩溃或进入片库', () {
    final preview = PreviewRooms();
    final drive = preview.current.drives['夸克网盘']!;
    drive.selected.add('奇怪的文件名.unknown');
    expect(() => preview.current.ingest('夸克网盘'), returnsNormally);
    expect(preview.current.items.length, 9);
    expect(drive.imported, isEmpty);
  });
  testWidgets('本机预览选片、核对、导入、搜番及直播空态', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      SwApp(
        loginAction: ({
          required serverUrl,
          required username,
          required password,
          required roomId,
          required roomPassword,
        }) => throw UnimplementedError(),
      ),
    );
    Future<void> tap(String text) async {
      final button = find.widgetWithText(FilledButton, text);
      final target = button.evaluate().isNotEmpty
          ? button.last
          : find.text(text).last;
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('片源');
    Future<void> switchDemo() async {
      expect(find.textContaining(RegExp('^示例 ')), findsNothing);
      await t.tap(find.byTooltip('切换示例房间'));
      await t.pumpAndSettle();
    }

    await switchDemo();
    await tap('NEW520');
    expect(find.text('还没有片源'), findsOneWidget);
    await switchDemo();
    await tap('切换为成员视角');
    expect(find.byTooltip('添加片源'), findsNothing);
    await switchDemo();
    await tap('切换为房主视角');
    await switchDemo();
    await tap('CX1219');
    await tap('夸克网盘');
    await tap('电视剧');
    await tap('庆余年 第二季');
    await tap('第01集.mp4');
    await t.tap(find.byIcon(Icons.arrow_back_ios_new));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.arrow_back_ios_new));
    await t.pumpAndSettle();
    await tap('英雄.mp4');
    await tap('匹配影片信息');
    await tap('确认「英雄」');
    await tap('英雄 · 2002 · 电影');
    await tap('导入示例片库');
    expect(find.text('最近添加'), findsOneWidget);
    expect(find.text('英雄'), findsWidgets);
    await t.enterText(find.byType(TextField), '芙莉莲');
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    await tap('葬送的芙莉莲');
    expect(find.text('第 02 集'), findsOneWidget);
    Navigator.pop(t.element(find.text('第 02 集')));
    await t.pumpAndSettle();
    await tap('房间');
    await tap('直播');
    expect(find.text('加入房间后可查看直播频道'), findsOneWidget);
  }, skip: !sourcePreviewBuild);
  testWidgets('统一列表管理、添加直播、停用搜索并重新绑定', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 680);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      SwApp(
        loginAction: ({
          required serverUrl,
          required username,
          required password,
          required roomId,
          required roomPassword,
        }) => throw UnimplementedError(),
      ),
    );
    Future<void> tap(String s) async {
      await t.tap(find.text(s).last);
      await t.pumpAndSettle();
    }

    Future<void> add() async {
      await t.tap(find.byTooltip('添加片源'));
      await t.pumpAndSettle();
    }

    await tap('片源');
    expect(find.text('全部文件'), findsNothing);
    await tap('Kazumi');
    await tap('停用');
    await tap('片库');
    expect(find.text('搜索片库'), findsOneWidget);
    await tap('片源');
    await add();
    await tap('直播');
    await tap('IPTV');
    await tap('启用');
    expect(find.text('IPTV'), findsOneWidget);
    await tap('房间');
    await tap('直播');
    expect(find.text('IPTV 示例频道'), findsOneWidget);
    Navigator.pop(t.element(find.text('IPTV 示例频道')));
    await t.pumpAndSettle();
    await tap('片源');
    await tap('IPTV');
    await tap('移除示例片源');
    expect(find.text('IPTV'), findsNothing);
    await tap('夸克网盘');
    await tap('电影');
    await tap('全选');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Kazumi'), findsOneWidget);
    await tap('夸克网盘');
    expect(find.text('已选 2 个文件'), findsOneWidget);
    await t.tap(find.byTooltip('网盘管理'));
    await t.pumpAndSettle();
    await tap('断开示例');
    await add();
    await tap('网盘');
    await tap('夸克网盘');
    await tap('模拟绑定');
    expect(find.text('已选 0 个文件'), findsOneWidget);
  }, skip: !sourcePreviewBuild);
  testWidgets('正式包无房时不显示体验房间和样例影片', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      SwApp(
        loginAction: ({
          required serverUrl,
          required username,
          required password,
          required roomId,
          required roomPassword,
        }) => throw UnimplementedError(),
      ),
    );
    await t.tap(find.text('片库').last);
    await t.pumpAndSettle();
    expect(find.text('加入房间后查看房间片源和片库'), findsOneWidget);
    expect(find.text('示例 CX1219'), findsNothing);
    expect(find.text('雪线之上'), findsNothing);
    await t.tap(find.text('片源').last);
    await t.pumpAndSettle();
    expect(find.text('加入房间后查看房间片源和片库'), findsOneWidget);
    expect(find.byTooltip('添加片源'), findsNothing);
    await t.tap(find.text('前往房间'));
    await t.pumpAndSettle();
    expect(find.text('前往房间'), findsNothing);
  }, skip: sourcePreviewBuild);
  testWidgets('真实房间按类型分流、过滤文件，切房清空搜索', (t) async {
    Future<void> show(String id, bool library) async {
      final room = Room.parse({
        'id': id,
        'files': [
          {'name': '$id.mp4'},
          {'originalName': '电影.mkv'},
          {'title': '频道', 'isLive': true},
          null,
        ],
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourceTab(
              library: library,
              room: room,
              preview: null,
              openSources: () {},
              openLibrary: () {},
              openRoom: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show('ABC', false);
    expect(find.text('房间 ABC'), findsNothing);
    expect(find.textContaining('2 部影片'), findsOneWidget);
    expect(find.text('Kazumi'), findsNothing);
    await t.tap(find.text('直播'));
    await t.pumpAndSettle();
    expect(find.text('频道'), findsOneWidget);
    expect(find.text('ABC.mp4'), findsNothing);
    Navigator.pop(t.element(find.text('频道')));
    await t.pumpAndSettle();
    await show('ABC', true);
    expect(find.text('房间 ABC'), findsNothing);
    expect(find.byTooltip('我的收藏'), findsOneWidget);
    expect(find.text('频道'), findsNothing);
    await t.enterText(find.byType(TextField), ' abc ');
    await t.pumpAndSettle();
    expect(find.text('ABC.mp4'), findsOneWidget);
    expect(find.text('电影.mkv'), findsNothing);
    await show('DEF', true);
    expect(find.text('DEF.mp4'), findsOneWidget);
    expect(find.text('ABC.mp4'), findsNothing);
  });
}

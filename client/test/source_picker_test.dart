import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/sources.dart';

void main() {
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
      await t.tap(find.text(text).last);
      await t.pumpAndSettle();
    }

    await tap('片源');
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
    expect(find.text('本机示例片库'), findsOneWidget);
    expect(find.text('英雄 · 2002 · 电影'), findsOneWidget);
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
  });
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
    await tap('添加并启用');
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
    await tap('断开示例');
    await add();
    await tap('网盘');
    await tap('模拟绑定');
    expect(find.text('已选 0 个文件'), findsOneWidget);
  });
}

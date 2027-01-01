import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/network_sources/network_source_group_page.dart';
import 'package:xingchen/network_sources/network_source_import_sheet.dart';
import 'package:xingchen/network_sources/network_source_widgets.dart';

import 'ui_test_support.dart';

void main() {
  final fixture = NetworkUiFixture();
  setUp(fixture.setUp);
  tearDown(fixture.tearDown);

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(844, 390)]) {
      testWidgets('$brightness $size 空分组三入口与键盘布局无溢出', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          networkTestApp(
            NetworkSourceGroupPage(
              groupId: fixture.group.id,
              controller: fixture.store,
            ),
            brightness: brightness,
          ),
        );
        for (final label in [
          '分组里还没有规则',
          '粘贴 JSON / Base64',
          '导入本地 .json 文件',
          '从 Kazumi 规则仓库 / 链接导入',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        await networkTap(tester, find.text('粘贴 JSON / Base64'));
        expect(find.byType(NetworkSourceImportSheet), findsOneWidget);
        await tester.tap(find.byKey(const Key('network-rule-text')));
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = FakeViewPadding.zero;
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await networkTap(tester, find.byTooltip('关闭导入'));
        expect(find.byType(NetworkSourceImportSheet), findsNothing);
      });
    }
  }

  testWidgets('列表显示规则元信息，启停开关与单源点击', (tester) async {
    final rule = fixture.store.upsertRule(
      fixture.group.id,
      uiRule('测试片源'),
      origin: '剪贴板',
    );
    String? selected;
    String? keyword;
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceGroupPage(
          groupId: fixture.group.id,
          controller: fixture.store,
          onSearch: (query, id) {
            keyword = query;
            selected = id;
          },
        ),
      ),
    );
    expect(find.textContaining('2 · video'), findsOneWidget);
    expect(find.textContaining('rules.example'), findsOneWidget);
    expect(find.textContaining('来源：剪贴板'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('network-group-search')),
      '合成影片',
    );
    await networkTap(tester, find.byKey(ValueKey('network-rule-${rule.id}')));
    expect(selected, rule.id);
    expect(keyword, '合成影片');
    await networkTap(
      tester,
      find.byKey(ValueKey('network-rule-enabled-${rule.id}')),
    );
    expect(fixture.group.enabledCount, 0);
    selected = null;
    await networkTap(tester, find.byKey(ValueKey('network-rule-${rule.id}')));
    expect(selected, isNull);
    expect(find.text('请先启用该规则再搜索'), findsOneWidget);
    await networkTap(
      tester,
      find.byKey(ValueKey('network-rule-enabled-${rule.id}')),
    );
    expect(fixture.group.enabledCount, 1);
  });

  testWidgets('分组重命名与重名校验，规则查看及删除确认', (tester) async {
    fixture.store.createGroup('已有');
    fixture.store.upsertRule(fixture.group.id, uiRule('测试片源'));
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceGroupPage(
          groupId: fixture.group.id,
          controller: fixture.store,
        ),
      ),
    );
    await networkTap(tester, find.byTooltip('分组更多操作'));
    await networkTap(tester, find.text('重命名分组'));
    await tester.enterText(find.byKey(const Key('network-group-name')), '已有');
    await networkTap(tester, find.text('保存'));
    expect(find.text('分组名称已存在或当前无法保存'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('network-group-name')),
      ' 新名称 ',
    );
    await networkTap(tester, find.text('保存'));
    expect(fixture.group.name, '新名称');
    expect(find.text('新名称'), findsOneWidget);
    await networkTap(tester, find.byTooltip('测试片源 更多操作'));
    await networkTap(tester, find.text('查看规则 JSON'));
    expect(find.byType(SelectableText), findsOneWidget);
    await networkTap(tester, find.text('关闭'));
    await networkTap(tester, find.byTooltip('测试片源 更多操作'));
    await networkTap(tester, find.text('删除规则'));
    await networkTap(tester, find.text('取消'));
    expect(fixture.group.ruleCount, 1);
    await networkTap(tester, find.byTooltip('测试片源 更多操作'));
    await networkTap(tester, find.text('删除规则'));
    await networkTap(tester, find.text('删除'));
    expect(fixture.group.ruleCount, 0);
    expect(find.text('分组里还没有规则'), findsOneWidget);
  });

  testWidgets('删除分组需确认且返回原页面', (tester) async {
    await tester.pumpWidget(
      networkTestApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => NetworkSourceGroupPage(
                    groupId: fixture.group.id,
                    controller: fixture.store,
                  ),
                ),
              ),
              child: const Text('打开分组'),
            ),
          ),
        ),
      ),
    );
    await networkTap(tester, find.text('打开分组'));
    await networkTap(tester, find.byTooltip('分组更多操作'));
    await networkTap(tester, find.text('删除分组'));
    expect(fixture.store.groupById(fixture.group.id), isNotNull);
    await networkTap(tester, find.text('删除'));
    expect(fixture.store.groupById(fixture.group.id), isNull);
    expect(find.text('打开分组'), findsOneWidget);
  });

  testWidgets('账号切换后旧分组失效且无法修改', (tester) async {
    await tester.pumpWidget(
      networkTestApp(
        NetworkSourceGroupPage(
          groupId: fixture.group.id,
          controller: fixture.store,
        ),
      ),
    );
    await tester.runAsync(() => fixture.store.bind('account-b'));
    await tester.pumpAndSettle();
    expect(find.text('分组已删除或账号已切换，请返回片源页重新打开'), findsOneWidget);
    expect(find.byType(NetworkSourcePanel), findsNothing);
    expect(find.byTooltip('导入规则'), findsNothing);
  });
}

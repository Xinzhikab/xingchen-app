import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/modules/plugin/plugin_http_module.dart';
import 'package:xingchen/network_sources/network_source_import_sheet.dart';
import 'package:xingchen/network_sources/network_source_importer.dart';

import 'ui_test_support.dart';

PluginHTTPItem item(String name) => PluginHTTPItem(
  name: name,
  version: '1',
  useNativePlayer: true,
  author: '测试',
  lastUpdate: 0,
);

void main() {
  final fixture = NetworkUiFixture();
  setUp(fixture.setUp);
  tearDown(fixture.tearDown);

  Widget page({
    NetworkSourceImporter? importer,
    NetworkRuleFilePicker? picker,
  }) => networkTestApp(
    Scaffold(
      body: NetworkSourceImportSheet(
        groupId: fixture.group.id,
        controller: fixture.store,
        importer: importer,
        filePicker: picker,
      ),
    ),
  );

  for (final base64Mode in [false, true]) {
    testWidgets('${base64Mode ? 'Base64' : 'JSON'} 解析预览并确认导入', (tester) async {
      await tester.pumpWidget(page());
      final raw = jsonEncode(uiRuleJson('合成规则'));
      await tester.enterText(
        find.byKey(const Key('network-rule-text')),
        base64Mode ? 'kazumi://${base64.encode(utf8.encode(raw))}' : raw,
      );
      await networkTap(tester, find.text('解析预览'));
      expect(find.text('解析到 1 条规则'), findsOneWidget);
      expect(fixture.group.rules, isEmpty);
      await networkTap(tester, find.text('确认导入'));
      expect(fixture.group.rules.single.name, '合成规则');
      expect(find.textContaining('新增 1 · 更新 0 · 跳过 0'), findsOneWidget);
    });
  }

  testWidgets('剪贴板粘贴与无效文本给出错误', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': '{broken'} : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(page());
    await networkTap(tester, find.text('从剪贴板粘贴'));
    await networkTap(tester, find.text('解析预览'));
    expect(find.text('规则 JSON 格式损坏，无法解析'), findsOneWidget);
    expect(fixture.group.rules, isEmpty);
  });

  testWidgets('本地多文件导入、超大文件与错误类型反馈', (tester) async {
    final raw = Uint8List.fromList(utf8.encode(jsonEncode(uiRuleJson('文件规则'))));
    await tester.pumpWidget(
      page(
        picker: () async => [
          PlatformFile(name: 'rule.json', size: raw.length, bytes: raw),
          PlatformFile(name: 'large.json', size: 6 * 1024 * 1024),
          PlatformFile(name: 'bad.txt', size: 3, bytes: Uint8List(3)),
        ],
      ),
    );
    await networkTap(tester, find.text('本地文件'));
    await networkTap(tester, find.text('选择 .json 文件'));
    expect(fixture.group.rules.single.name, '文件规则');
    expect(find.textContaining('large.json：超过 5 MiB'), findsOneWidget);
    expect(find.textContaining('bad.txt：请选择 .json'), findsOneWidget);
  });

  testWidgets('规则目录筛选、多选与单条下载，显示已在分组', (tester) async {
    fixture.store.upsertRule(fixture.group.id, uiRule('Alpha'));
    final importer = NetworkSourceImporter(
      catalogLoader: (_) async => [item('Alpha'), item('Beta'), item('Gamma')],
      pluginLoader: (_, name) async => uiRule(name),
    );
    await tester.pumpWidget(page(importer: importer));
    await networkTap(tester, find.text('仓库 / 链接'));
    await networkTap(tester, find.text('拉取规则目录'));
    expect(find.textContaining('已在分组'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('network-catalog-filter')),
      'beta',
    );
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);
    await networkTap(tester, find.text('Beta'));
    await networkTap(tester, find.text('导入已选（1）'));
    expect(fixture.group.rules.map((r) => r.name), ['Alpha', 'Beta']);
    await tester.enterText(
      find.byKey(const Key('network-catalog-filter')),
      'Gamma',
    );
    await tester.pumpAndSettle();
    await networkTap(tester, find.byTooltip('导入 Gamma'));
    expect(fixture.group.ruleCount, 3);
  });

  testWidgets('规则直链导入并确认预览', (tester) async {
    final importer = NetworkSourceImporter(
      httpFetcher: (_) async =>
          Uint8List.fromList(utf8.encode(jsonEncode(uiRuleJson('直链规则')))),
    );
    await tester.pumpWidget(page(importer: importer));
    await networkTap(tester, find.text('仓库 / 链接'));
    await tester.enterText(
      find.byKey(const Key('network-repository-url')),
      'https://repo.example/rule.json',
    );
    await tester.pump();
    await networkTap(tester, find.text('直链导入'));
    await networkTap(tester, find.text('确认导入'));
    expect(fixture.group.rules.single.origin, 'https://repo.example/rule.json');
  });

  testWidgets('关闭导入或切号后迟到的规则下载不写入', (tester) async {
    final pending = Completer<Uint8List>();
    final importer = NetworkSourceImporter(httpFetcher: (_) => pending.future);
    await tester.pumpWidget(page(importer: importer));
    await networkTap(tester, find.text('仓库 / 链接'));
    await tester.enterText(
      find.byKey(const Key('network-repository-url')),
      'https://repo.example/rule.json',
    );
    await tester.pump();
    await tester.tap(find.text('直链导入'));
    await tester.pump();
    await tester.runAsync(() => fixture.store.bind('account-b'));
    await tester.pump();
    pending.complete(
      Uint8List.fromList(utf8.encode(jsonEncode(uiRuleJson('迟到')))),
    );
    await tester.pumpAndSettle();
    expect(fixture.store.groups, isEmpty);
    expect(find.textContaining('需房主或管理员权限'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭页面后本地文件选择返回不写入', (tester) async {
    final pending = Completer<List<PlatformFile>?>();
    await tester.pumpWidget(page(picker: () => pending.future));
    await networkTap(tester, find.text('本地文件'));
    await tester.tap(find.text('选择 .json 文件'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    final raw = Uint8List.fromList(utf8.encode(jsonEncode(uiRuleJson('迟到'))));
    pending.complete([
      PlatformFile(name: 'late.json', size: raw.length, bytes: raw),
    ]);
    await tester.pumpAndSettle();
    expect(fixture.group.rules, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/network_sources/network_source_widgets.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart' as loading;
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

class RecordingFilePicker extends FilePicker {
  FileType? requestedType;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    requestedType = type;
    final raw = Uint8List.fromList(utf8.encode(jsonEncode(uiRuleJson('本地'))));
    return FilePickerResult([
      PlatformFile(name: 'rule.json', size: raw.length, bytes: raw),
      PlatformFile(name: 'bad.txt', size: 0, bytes: Uint8List(0)),
    ]);
  }
}

void main() {
  setUpAll(() => FilePicker.platform = RecordingFilePicker());
  final fixture = NetworkUiFixture();
  setUp(fixture.setUp);
  tearDown(fixture.tearDown);

  Widget page({
    NetworkSourceImporter? importer,
    NetworkRuleFilePicker? picker,
    Listenable? permissionChanges,
  }) => networkTestApp(
    Scaffold(
      body: NetworkSourceImportSheet(
        groupId: fixture.group.id,
        controller: fixture.store,
        importer: importer,
        filePicker: picker,
        permissionChanges: permissionChanges,
      ),
    ),
  );

  testWidgets('导入期间权限撤销后结束请求，权限恢复可再次导入且 busy 不会卡住', (tester) async {
    final manage = ValueNotifier(true);
    addTearDown(manage.dispose);
    await tester.runAsync(
      () => fixture.store.bindRoom(
        cacheScope: 'account-a/R',
        roomId: 'R',
        roomGeneration: 1,
        canManage: () => manage.value,
        request: (_, {write = false}) async => {
          'success': true,
          'groups': [fixture.group.toJson()],
        },
      ),
    );
    final pending = Completer<List<PluginHTTPItem>>();
    var calls = 0;
    final importer = NetworkSourceImporter(
      catalogLoader: (_) async {
        calls++;
        return calls == 1 ? pending.future : [item('权限恢复')];
      },
    );
    await tester.pumpWidget(
      page(importer: importer, permissionChanges: manage),
    );
    await networkTap(tester, find.text('仓库 / 链接'));
    await tester.tap(find.text('拉取规则目录'));
    await tester.pump();
    manage.value = false;
    await tester.pump();
    pending.complete([item('旧请求')]);
    await tester.pumpAndSettle();
    manage.value = true;
    await tester.pumpAndSettle();
    await networkTap(tester, find.text('拉取规则目录'));
    expect(calls, 2);
    expect(find.text('权限恢复'), findsOneWidget);
    expect(find.text('旧请求'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android SAF 使用任意类型选择器并继续校验 JSON 扩展名', (tester) async {
    final previous = FilePicker.platform;
    final picker = RecordingFilePicker();
    FilePicker.platform = picker;
    addTearDown(() => FilePicker.platform = previous);
    await tester.pumpWidget(page());
    await networkTap(tester, find.text('本地文件'));
    await networkTap(tester, find.text('选择 .json 文件'));
    expect(picker.requestedType, FileType.any);
    expect(fixture.group.rules.single.name, '本地');
    expect(find.textContaining('bad.txt：请选择 .json 文件'), findsOneWidget);
  });

  testWidgets('目录错误透出安全中文/网络分类并写脱敏日志', (tester) async {
    for (final (error, expected) in <(Object, String)>[
      (const FormatException('规则下载失败（HTTP 403）'), '规则下载失败（HTTP 403）'),
      (
        const SocketException('Failed host lookup: private-token'),
        'DNS 解析失败，请检查网络或换源',
      ),
      (
        const FormatException(
          '规则失败 https://secret.example/?token=private-token',
        ),
        '规则格式或参数无效，请检查后重试',
      ),
    ]) {
      await tester.pumpWidget(const SizedBox());
      final log = NetworkLogController.instance..clear();
      await tester.pumpWidget(
        page(
          importer: NetworkSourceImporter(
            catalogLoader: (_) async => throw error,
          ),
        ),
      );
      await networkTap(tester, find.text('仓库 / 链接'));
      await networkTap(tester, find.text('拉取规则目录'));
      expect(find.text(expected), findsOneWidget);
      final notice = tester.widget<NetworkSourceNotice>(
        find.byWidgetPredicate(
          (w) => w is NetworkSourceNotice && w.message == expected,
        ),
      );
      expect(notice.error, isTrue);
      final messages = log.entries.map((e) => e.message).join();
      expect(messages, contains('catalog · failed'));
      expect(messages, isNot(contains('private-token')));
      expect(messages, isNot(contains('secret.example')));
    }
  });

  testWidgets('零条下载显示红色真实错误，日志保留下载阶段，不打印零成功', (tester) async {
    final log = NetworkLogController.instance..clear();
    final importer = NetworkSourceImporter(
      catalogLoader: (_) async => [item('合成')],
      pluginLoader: (_, name) async =>
          throw const FormatException('规则下载失败（HTTP 404）'),
    );
    await tester.pumpWidget(page(importer: importer));
    await networkTap(tester, find.text('仓库 / 链接'));
    await networkTap(tester, find.text('拉取规则目录'));
    await networkTap(tester, find.byTooltip('导入 合成'));
    final error = find.text('规则下载失败（HTTP 404）');
    expect(error, findsOneWidget);
    expect(find.textContaining('新增 0'), findsNothing);
    expect(fixture.group.rules, isEmpty);
    expect(
      tester.getTopLeft(error).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('network-catalog-filter'))).dy,
      ),
    );
    expect(
      log.entries.map((e) => e.message).join(),
      contains('repo_download · download · http_404'),
    );
    final notice = tester.widget<NetworkSourceNotice>(
      find.byWidgetPredicate(
        (w) => w is NetworkSourceNotice && w.message.contains('HTTP 404'),
      ),
    );
    expect(notice.error, isTrue);
  });

  testWidgets('长目录上方直接显示进度与有界预览，确认按钮位于预览列表上方', (tester) async {
    final pending = Completer<Uint8List>();
    final importer = NetworkSourceImporter(
      catalogLoader: (_) async => List.generate(200, (i) => item('目录$i')),
      httpFetcher: (_) => pending.future,
    );
    await tester.pumpWidget(page(importer: importer));
    await networkTap(tester, find.text('仓库 / 链接'));
    await tester.enterText(
      find.byKey(const Key('network-repository-url')),
      'https://repo.example/all.json',
    );
    await tester.pump();
    await networkTap(tester, find.text('拉取规则目录'));
    await tester.tap(find.text('直链导入'));
    await tester.pump();
    expect(find.byType(loading.LoadingIndicator), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(loading.LoadingIndicator)).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('network-catalog-filter'))).dy,
      ),
    );
    pending.complete(
      Uint8List.fromList(
        utf8.encode(jsonEncode(List.generate(200, (i) => uiRuleJson('预览$i')))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('确认导入'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('确认导入')).dy,
      lessThan(tester.getTopLeft(find.text('• 预览0 · 2')).dy),
    );
    expect(find.textContaining('• 预览10 ·'), findsNothing);
    // Widgets are bounded even though the catalog itself is long.
    final allText = tester
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data ?? '')
        .join();
    expect(allText, contains('解析到 200 条规则'));
  });

  testWidgets('直链传输失败的返回结果也写入网络失败日志', (tester) async {
    final log = NetworkLogController.instance..clear();
    await tester.pumpWidget(
      page(
        importer: NetworkSourceImporter(
          httpFetcher: (_) async =>
              throw const HandshakeException('private-token'),
        ),
      ),
    );
    await networkTap(tester, find.text('仓库 / 链接'));
    await tester.enterText(
      find.byKey(const Key('network-repository-url')),
      'https://repo.example/all.json?token=private-token',
    );
    await tester.pump();
    await networkTap(tester, find.text('直链导入'));
    expect(find.text('安全连接失败，请换源或稍后重试'), findsOneWidget);
    final messages = log.entries.map((e) => e.message).join();
    expect(
      messages,
      contains('url · download · certificate · HandshakeException'),
    );
    expect(messages, isNot(contains('private-token')));
    expect(messages, isNot(contains('repo.example')));
  });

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

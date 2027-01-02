import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_store.dart';

Plugin rule(String name, {String version = '1'}) => Plugin.fromJson({
  'name': name,
  'version': version,
  'api': '1',
  'baseURL': 'https://rules.example',
  'searchURL': 'https://rules.example/search?wd=@keyword',
});

File scopeFile(Directory dir, String scope) => File(
  '${dir.path}/network_sources/${sha256.convert(utf8.encode(scope))}.json',
);

void main() {
  late Directory directory;
  late NetworkSourceController controller;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('network-store-');
    controller = NetworkSourceController(storageDirectory: directory);
    await controller.bind('account-a');
  });
  tearDown(() async {
    controller.dispose();
    await directory.delete(recursive: true);
  });

  test('模型无损保留全部 Plugin 字段、API 配置及反爬配置', () {
    final plugin = Plugin.fromJson({
      ...rule('完整规则').toJson(),
      'type': 'video', 'muliSources': false, 'useWebview': false,
      'useNativePlayer': false, 'usePost': true, 'useLegacyParser': true,
      'adBlocker': true,
      'userAgent': 'Synthetic-UA',
      'referer': 'https://refer.example',
      'searchList': '//list', 'searchName': '//name', 'searchResult': '//url',
      'chapterRoads': '//roads', 'chapterResult': '//episodes',
      // API settings must survive even while inactive and URL is empty.
      'searchApiConfig': {
        'request': {
          'url': '',
          'method': 'POST',
          'bodyType': 'json',
          'body': {'q': '@keyword'},
          'headers': {'x-test': 'synthetic'},
          'query': {'p': 1},
        },
        'listPath': r'$.results[*]',
        'namePath': r'$.title',
        'sourcePath': r'$.id',
        'sourceTemplate': 'https://rules.example/@source',
      },
      'chapterApiConfig': {
        'request': {'url': '', 'method': 'POST'},
        'roadsPath': r'$.paths[*]',
        'roadNamesPath': r'$.names',
        'roadEpisodesPath': r'$.episodes',
        'roadSeparator': ';;',
        'episodeSeparator': '|',
        'fieldSeparator': ':',
        'variables': {'id': r'$.id'},
        'episodePage': {
          'url': 'https://rules.example/play/@id',
          'query': {'part': '@episode'},
        },
      },
      'antiCrawlerConfig': {
        'enabled': true,
        'captchaType': 3,
        'captchaImage': '//img',
        'captchaInput': '//input',
        'captchaButton': '//button',
        'captchaDetectType': 2,
        'captchaDetectValue': 'check',
        'captchaScript': 'test();',
      },
    });
    final stamp = DateTime.utc(2027);
    final original = NetworkSourceRule(
      id: 'r',
      plugin: plugin,
      enabled: false,
      importedAt: stamp,
      origin: '剪贴板',
    );
    final restored = NetworkSourceRule.fromJson(
      jsonDecode(jsonEncode(original.toJson())),
    );
    expect(restored.toJson(), original.toJson());
    expect(restored.plugin.searchApiConfig.request.body, {'q': '@keyword'});
    expect(restored.plugin.chapterApiConfig.episodePage!.query, {
      'part': '@episode',
    });
    expect(restored.plugin.antiCrawlerConfig.captchaScript, 'test();');
    final group = NetworkSourceGroup(
      id: 'g',
      name: '分组',
      createdAt: stamp,
      updatedAt: stamp,
      rules: [restored],
    );
    expect(
      NetworkSourceGroup.fromJson(group.toJson()).toJson(),
      group.toJson(),
    );
    expect(group.enabledCount, 0);
    expect(group.ruleCount, 1);
    expect(group.enabledRules, isEmpty);
    expect(group.copyWith(name: '新分组').name, '新分组');
    expect(group.copyWith().toJson(), group.toJson());
  });

  test('分组增删改、空白修整、字符长度及重名校验', () {
    final first = controller.createGroup('  收藏  ');
    final second = controller.createGroup('备用');
    expect(first.name, '收藏');
    expect(first.createdAt, first.updatedAt);
    expect(controller.groupById(first.id), same(first));
    expect(() => controller.createGroup('收藏'), throwsStateError);
    expect(() => controller.renameGroup(second.id, ' 收藏 '), throwsStateError);
    expect(() => controller.createGroup('  '), throwsFormatException);
    expect(
      () => controller.createGroup(List.filled(33, '星').join()),
      throwsFormatException,
    );
    expect(
      controller.createGroup(List.filled(32, '🌟').join()).name.runes.length,
      32,
    );
    controller.renameGroup(first.id, '  影视  ');
    expect(controller.groupById(first.id)!.name, '影视');
    expect(controller.deleteGroup(second.id), isTrue);
    expect(controller.deleteGroup(second.id), isFalse);
    expect(controller.groupById(second.id), isNull);
    expect(() => controller.renameGroup('missing', '新'), throwsStateError);
  });

  test('规则导入按名称去重更新，保留 ID、启停状态与导入时间', () {
    final group = controller.createGroup('搜索');
    expect(
      controller.importRules(group.id, [
        rule('Alpha'),
        rule('Beta'),
      ], origin: '剪贴板'),
      (added: 2, updated: 0, skipped: 0),
    );
    final alpha = group.rules.first;
    controller.setRuleEnabled(group.id, alpha.id, false);
    expect(
      controller.importRules(group.id, [
        rule('ALPHA', version: '2'),
        rule('Beta'),
        rule(' '),
      ], origin: null),
      (added: 0, updated: 1, skipped: 2),
    );
    final updated = controller.groupById(group.id)!.rules.first;
    expect(updated.id, alpha.id);
    expect(updated.enabled, isFalse);
    expect(updated.importedAt, alpha.importedAt);
    expect(updated.origin, '剪贴板');
    expect(updated.plugin.version, '2');
    expect(group.enabledCount, 1);
    expect(group.enabledRules.single.name, 'Beta');
    controller.importRules(group.id, [rule('Beta')], origin: '本地文件');
    expect(group.rules.last.origin, '本地文件');
    final other = controller.createGroup('独立');
    expect(controller.importRules(other.id, [rule('Alpha')]).added, 1);
  });

  test('规则 upsert、启停、删除和 Flutter 排序索引语义', () {
    final group = controller.createGroup('排序');
    final a = controller.upsertRule(group.id, rule('A'), ruleId: 'explicit');
    final b = controller.upsertRule(group.id, rule('B'));
    controller.upsertRule(group.id, rule('C'));
    expect(controller.upsertRule(group.id, rule('a', version: '2')).id, a.id);
    expect(
      controller.upsertRule(group.id, rule('A-renamed'), ruleId: a.id).id,
      a.id,
    );
    expect(
      () => controller.upsertRule(group.id, rule('B'), ruleId: a.id),
      throwsStateError,
    );
    expect(
      () => controller.upsertRule(group.id, rule('')),
      throwsFormatException,
    );
    expect(controller.reorderRules(group.id, 0, 3), isTrue);
    expect(group.rules.map((r) => r.name), ['B', 'C', 'A-renamed']);
    expect(controller.reorderRules(group.id, 2, 0), isTrue);
    expect(group.rules.first.id, a.id);
    expect(controller.reorderRules(group.id, -1, 0), isFalse);
    expect(controller.reorderRules(group.id, 0, 4), isFalse);
    expect(controller.setRuleEnabled(group.id, b.id, false), isTrue);
    expect(controller.setRuleEnabled(group.id, 'missing', false), isFalse);
    expect(controller.removeRule(group.id, b.id), isTrue);
    expect(controller.removeRule(group.id, b.id), isFalse);
    expect(group.ruleCount, 2);
  });

  test('原子持久化重读、格式化导出及无残留临时文件', () async {
    final group = controller.createGroup('持久化');
    final imported = controller.upsertRule(
      group.id,
      rule('Demo'),
      origin: '本地文件',
    );
    controller.setRuleEnabled(group.id, imported.id, false);
    final file = scopeFile(directory, 'account-a');
    expect(file.existsSync(), isTrue);
    expect(File('${file.path}.tmp').existsSync(), isFalse);
    expect(controller.persistenceError, isNull);
    final reader = NetworkSourceController(storageDirectory: directory);
    addTearDown(reader.dispose);
    await reader.bind('account-a');
    expect(reader.groups.single.toJson(), group.toJson());
    expect(controller.exportGroupJson(group.id), contains('\n  '));
    expect(jsonDecode(controller.exportGroupJson(group.id)), group.toJson());
    expect(
      jsonDecode(controller.exportRuleJson(imported)),
      NetworkSourceRule.pluginJson(imported.plugin),
    );
    expect(
      directory.listSync(recursive: true).whereType<File>().single.path,
      file.path,
    );
    expect(file.path, isNot(contains('account-a')));
  });

  test('账号隔离、登出清空、切回恢复及账号代次递增', () async {
    controller.createGroup('A 的片源');
    final generation = controller.accountGeneration;
    await controller.bind('account-b');
    expect(controller.groups, isEmpty);
    expect(controller.accountGeneration, greaterThan(generation));
    controller.createGroup('B 的片源');
    await controller.bind(null);
    expect(controller.groups, isEmpty);
    expect(controller.accountScope, isNull);
    expect(() => controller.createGroup('未绑定'), throwsStateError);
    await controller.bind('account-a');
    expect(controller.groups.single.name, 'A 的片源');
    await controller.bind('account-b');
    expect(controller.groups.single.name, 'B 的片源');
    await controller.bind('  ');
    expect(controller.accountScope, isNull);
  });

  test('迟到的 A 读盘不覆盖 B，加载期间拒绝修改', () async {
    controller.createGroup('A 原数据');
    await controller.bind('account-b');
    controller.createGroup('B 原数据');
    final delayed = Completer<Directory>();
    var calls = 0;
    final racing = NetworkSourceController(
      directoryLoader: () =>
          ++calls == 1 ? delayed.future : Future.value(directory),
    );
    addTearDown(racing.dispose);
    final oldBind = racing.bind('account-a');
    expect(racing.isLoading, isTrue);
    expect(() => racing.createGroup('过早写入'), throwsStateError);
    await racing.bind('account-b');
    final generation = racing.accountGeneration;
    delayed.complete(directory);
    await oldBind;
    expect(racing.accountGeneration, generation);
    expect(racing.accountScope, 'account-b');
    expect(racing.groups.single.name, 'B 原数据');
    expect(racing.isLoading, isFalse);
  });

  test('A→B→A 与加载途中登出均使旧读盘失效', () async {
    controller.createGroup('A');
    final delayed = Completer<Directory>();
    var calls = 0;
    final racing = NetworkSourceController(
      directoryLoader: () =>
          ++calls == 1 ? delayed.future : Future.value(directory),
    );
    addTearDown(racing.dispose);
    final oldBind = racing.bind('account-a');
    await racing.bind('account-b');
    await racing.bind('account-a');
    racing.createGroup('A 新增');
    delayed.complete(directory);
    await oldBind;
    expect(racing.groups.map((g) => g.name), ['A', 'A 新增']);
    final logoutDelay = Completer<Directory>();
    final loggingOut = NetworkSourceController(
      directoryLoader: () => logoutDelay.future,
    );
    addTearDown(loggingOut.dispose);
    final pending = loggingOut.bind('account-a');
    await loggingOut.bind(null);
    logoutDelay.complete(directory);
    await pending;
    expect(loggingOut.groups, isEmpty);
    expect(loggingOut.accountScope, isNull);
  });

  test('加载途中释放不会迟到通知或恢复数据', () async {
    final delayed = Completer<Directory>();
    final disposable = NetworkSourceController(
      directoryLoader: () => delayed.future,
    );
    var notifications = 0;
    disposable.addListener(() => notifications++);
    final pending = disposable.bind('account-a');
    disposable.dispose();
    delayed.complete(directory);
    await pending;
    expect(notifications, 1);
    expect(disposable.groups, isEmpty);
  });

  test('损坏 JSON 与无效结构安全回退为空，可继续持久化', () async {
    final file = scopeFile(directory, 'account-a');
    for (final raw in [
      '{broken',
      '{"groups": 3}',
      '{"groups":[{"rules":[{"plugin":null}]}]}',
    ]) {
      file.writeAsStringSync(raw);
      await controller.bind('account-a');
      expect(controller.groups, isEmpty);
    }
    controller.createGroup('恢复');
    await controller.bind('account-a');
    expect(controller.groups.single.name, '恢复');
  });

  test('磁盘写入失败保留旧文件并暴露错误，后续写入可恢复', () {
    final group = controller.createGroup('原数据');
    final file = scopeFile(directory, 'account-a');
    final original = file.readAsStringSync();
    final blockingDirectory = Directory('${file.path}.tmp')..createSync();
    controller.renameGroup(group.id, '内存新名称');
    expect(controller.persistenceError, isNotNull);
    expect(file.readAsStringSync(), original);
    blockingDirectory.deleteSync();
    controller.renameGroup(group.id, '重试写入');
    expect(controller.persistenceError, isNull);
    expect(file.readAsStringSync(), contains('重试写入'));
  });
}

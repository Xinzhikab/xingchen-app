import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/network_sources/network_favorite_store.dart';
import 'package:xingchen/network_sources/network_source_models.dart';

NetworkFavoriteEntry _entry({
  String groupId = 'group-1',
  String groupName = 'Cinema',
  String ruleId = 'rule-1',
  String ruleName = 'Example',
  String title = 'Moon Journey',
  String detailUrl = 'https://source.example/detail/1',
  int savedAtMs = 100,
  String cover = '',
}) => NetworkFavoriteEntry(
  groupId: groupId,
  groupName: groupName,
  ruleId: ruleId,
  ruleName: ruleName,
  title: title,
  detailUrl: detailUrl,
  savedAtMs: savedAtMs,
  cover: cover,
);

NetworkSourceRule _rule({
  String id = 'rule-1',
  String name = 'Example',
  bool enabled = true,
}) => NetworkSourceRule(
  id: id,
  plugin: Plugin.fromJson({'name': name, 'baseURL': 'https://source.example'}),
  enabled: enabled,
);

NetworkSourceGroup _group(
  List<NetworkSourceRule> rules, {
  String id = 'group-1',
}) => NetworkSourceGroup(id: id, name: 'Cinema', rules: rules);

String _storageKey(String scope) =>
    'network_favorites_v1.${base64Url.encode(utf8.encode(scope))}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NetworkFavoriteStore store;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = NetworkFavoriteStore();
  });
  tearDown(() => store.dispose());

  group('NetworkFavoriteEntry', () {
    test('JSON 往返保留字段与时间，缺少可选封面时使用空字符串', () {
      final entry = _entry(cover: 'https://images.example/poster.jpg');
      final restored = NetworkFavoriteEntry.fromJson(
        jsonDecode(jsonEncode(entry)) as Map<String, dynamic>,
      );
      expect(restored.toJson(), entry.toJson());
      expect(restored.key, entry.key);
      expect(restored.timestamp, 100);
      final withoutCover = Map<String, dynamic>.from(entry.toJson())
        ..remove('cover');
      expect(NetworkFavoriteEntry.fromJson(withoutCover).cover, isEmpty);
    });

    test('构造与解析使用相同的名称清洗和详情地址去空白', () {
      final entry = _entry(
        title: '  Moon\u0000 Journey  ',
        ruleName: '  Ex\u007fample  ',
        groupName: '  Cine\u0085ma  ',
        detailUrl: '  /detail/1  ',
      );
      expect(entry.title, 'Moon Journey');
      expect(entry.ruleName, 'Example');
      expect(entry.groupName, 'Cinema');
      expect(entry.detailUrl, '/detail/1');
      final parsed = NetworkFavoriteEntry.fromJson({
        ...entry.toJson(),
        'title': '  Moon\u0000 Journey  ',
      });
      expect(parsed.title, entry.title);
    });

    for (final field in ['title', 'ruleName', 'groupName', 'detailUrl']) {
      test('$field 拒绝空白或超长值，JSON 解析同样校验', () {
        final limit = switch (field) {
          'title' => 512,
          'detailUrl' => 16384,
          _ => 256,
        };
        NetworkFavoriteEntry create(String value) => switch (field) {
          'title' => _entry(title: value),
          'ruleName' => _entry(ruleName: value),
          'groupName' => _entry(groupName: value),
          _ => _entry(detailUrl: value),
        };
        final boundary = List.filled(limit, 'a').join();
        expect(() => create(boundary), returnsNormally);
        for (final value in ['   ', '${boundary}a']) {
          expect(() => create(value), throwsFormatException);
          expect(
            () => NetworkFavoriteEntry.fromJson({
              ..._entry().toJson(),
              field: value,
            }),
            throwsFormatException,
          );
        }
      });
    }

    test('详情地址拒绝首尾与内部控制字符，保留大小写及相对地址', () {
      for (final url in ['\n/detail/1', '/detail/1\r', '/de\u0000tail/1']) {
        expect(() => _entry(detailUrl: url), throwsFormatException);
        expect(
          () => NetworkFavoriteEntry.fromJson({
            ..._entry().toJson(),
            'detailUrl': url,
          }),
          throwsFormatException,
        );
      }
      expect(_entry(detailUrl: '/Detail/One').detailUrl, '/Detail/One');
    });

    for (final cover in [
      '',
      '/poster.jpg',
      'file:///tmp/poster.jpg',
      'javascript:alert(1)',
      'http://localhost/poster.jpg',
      'http://192.168.1.1/poster.jpg',
      'http://127.0.0.1/poster.jpg',
      'http://[::1]/poster.jpg',
      'http://198.18.0.1/poster.jpg',
      'https://user:pass@images.example/poster.jpg',
      'https://images.example/po\nster.jpg',
    ]) {
      test('非法或非公网封面清空：${jsonEncode(cover)}', () {
        expect(_entry(cover: cover).cover, isEmpty);
        expect(
          NetworkFavoriteEntry.fromJson({..._entry().toJson(), 'cover': cover})
              .cover,
          isEmpty,
        );
      });
    }

    test('保留安全的公网 HTTP 与 HTTPS 封面', () {
      for (final scheme in ['http', 'https']) {
        final cover = '$scheme://images.example/poster.jpg';
        expect(_entry(cover: cover).cover, cover);
      }
    });

    test('主键忽略规则名大小写和首尾空白，不依赖规则或分组标识', () {
      final entry = _entry();
      final reimported = _entry(
        groupId: 'new-group',
        ruleId: 'new-rule',
        ruleName: '  eXAMPLE  ',
        detailUrl: '  ${entry.detailUrl}  ',
      );
      expect(reimported.key, entry.key);
      expect(
        NetworkFavoriteEntry.makeKey(' EXAMPLE ', ' ${entry.detailUrl} '),
        entry.key,
      );
      expect(_entry(ruleName: 'Other').key, isNot(entry.key));
      expect(
        _entry(detailUrl: '/Detail/1').key,
        isNot(_entry(detailUrl: '/detail/1').key),
      );
      expect(
        NetworkFavoriteEntry.makeKey('a|b', 'c'),
        isNot(NetworkFavoriteEntry.makeKey('a', 'b|c')),
      );
    });
  });

  group('规则解析', () {
    test('精确分组与规则优先于其他分组的同 ID 或同名规则', () {
      final exact = _rule(name: 'Renamed');
      final target = _group([exact]);
      final groups = [
        _group([_rule(id: 'other-id'), _rule()], id: 'other-group'),
        target,
      ];
      final resolved = _entry().resolveRule(groups)!;
      expect(resolved.group, same(target));
      expect(resolved.rule, same(exact));
    });

    test('规则移动分组后按 ruleId 匹配，优先于规则名兜底', () {
      final moved = _rule(name: 'Renamed');
      final target = _group([moved], id: 'moved-group');
      final resolved = _entry().resolveRule([
        _group([_rule(id: 'same-name')]),
        target,
      ])!;
      expect(resolved.group, same(target));
      expect(resolved.rule, same(moved));
    });

    test('重导更换 ruleId 后跨分组按规则名忽略大小写与空白匹配', () {
      final rule = _rule(id: 'reimported', name: '  eXAMPLE  ');
      final group = _group([rule], id: 'reimported-group');
      final resolved = _entry().resolveRule([group])!;
      expect(resolved.group, same(group));
      expect(resolved.rule, same(rule));
      final hit = _entry().toSearchHit(resolved.group, resolved.rule);
      expect(hit.groupId, group.id);
      expect(hit.ruleId, rule.id);
      expect(hit.ruleName, rule.name);
      expect(hit.plugin, same(rule.plugin));
      expect(hit.title, _entry().title);
      expect(hit.detailUrl, _entry().detailUrl);
    });

    test('停用的精确或同名规则不能打开，并能区分规则缺失', () {
      final entry = _entry();
      for (final disabled in [
        _rule(enabled: false),
        _rule(id: 'reimported', name: ' EXAMPLE ', enabled: false),
        _rule(name: 'Renamed', enabled: false),
      ]) {
        final groups = [
          _group([disabled]),
        ];
        expect(entry.resolveRule(groups), isNull);
        expect(entry.hasDisabledRule(groups), isTrue);
      }
      final unrelated = [
        _group([_rule(id: 'other', name: 'Other', enabled: false)]),
      ];
      expect(entry.resolveRule(unrelated), isNull);
      expect(entry.hasDisabledRule(unrelated), isFalse);
      expect(entry.resolveRule([]), isNull);
      expect(entry.hasDisabledRule([]), isFalse);
    });

    test('跳过停用精确匹配，继续寻找启用的同 ID 或同名规则', () {
      final entry = _entry();
      for (final active in [_rule(), _rule(id: 'new-rule')]) {
        final groups = [
          _group([_rule(enabled: false)]),
          _group([
            _rule(id: 'disabled-name', enabled: false),
            active,
          ], id: 'new-group'),
        ];
        expect(entry.resolveRule(groups)!.rule, same(active));
        expect(entry.hasDisabledRule(groups), isFalse);
      }
    });
  });

  group('NetworkFavoriteStore', () {
    test('账号隔离、即时清空、持久化恢复及代次递增', () async {
      final entryA = _entry();
      final entryB = _entry(detailUrl: '/detail/b');
      expect(store.generation, 0);
      await store.load('scopeA');
      expect(store.generation, 1);
      expect(await store.toggle(entryA), isTrue);

      final loadingB = store.load('scopeB');
      expect(store.entries, isEmpty);
      expect(store.generation, 2);
      await loadingB;
      expect(store.isFavorite(entryA.ruleName, entryA.detailUrl), isFalse);
      expect(await store.toggle(entryB), isTrue);
      await store.load('scopeA');
      expect(store.generation, 3);
      expect(store.entries.single.toJson(), entryA.toJson());
      await store.load('scopeA');
      expect(store.generation, 3);

      final logout = store.load(null);
      expect(store.entries, isEmpty);
      expect(store.generation, 4);
      await logout;
      expect(store.available, isFalse);
      expect(await store.toggle(entryA), isFalse);
      expect(await store.removeByKey(entryA.key), isFalse);
      await store.load('scopeB');
      expect(store.entries.single.toJson(), entryB.toJson());

      final restored = NetworkFavoriteStore();
      addTearDown(restored.dispose);
      await restored.load('scopeA');
      expect(restored.entries.single.toJson(), entryA.toJson());
    });

    test('快速 A → B → A 隔离迟到读取和排队写入', () async {
      await store.load('scopeA');
      await store.toggle(_entry());
      final staleWrite = store.removeEntry('Example', _entry().detailUrl);
      final loadingB = store.load('scopeB');
      final staleToggle = store.toggle(_entry(detailUrl: '/stale'));
      final loadingA = store.load('scopeA');
      expect(store.entries, isEmpty);
      await Future.wait([loadingA, loadingB]);
      expect(await staleWrite, isFalse);
      expect(await staleToggle, isFalse);
      expect(store.entries.single.key, _entry().key);
      expect(store.generation, 3);
      await store.load('scopeB');
      expect(store.entries, isEmpty);
    });

    test('损坏条目独立忽略，有效记录与非法封面记录仍可加载', () async {
      final valid = _entry();
      SharedPreferences.setMockInitialValues({
        _storageKey('scopeA'): [
          'invalid json',
          '[]',
          '{}',
          jsonEncode({...valid.toJson(), 'title': 42}),
          jsonEncode({...valid.toJson(), 'savedAtMs': 'invalid'}),
          jsonEncode({...valid.toJson(), 'detailUrl': '\ninvalid'}),
          jsonEncode(valid),
          jsonEncode({
            ...valid.toJson(),
            'detailUrl': '/detail/other',
            'cover': 'http://127.0.0.1/cover.jpg',
          }),
        ],
      });
      await store.load('scopeA');
      expect(store.entries, hasLength(2));
      expect(store.entries.map((entry) => entry.cover), everyElement(isEmpty));
      expect(store.isFavorite('Example', valid.detailUrl), isTrue);
    });

    test('主键规范化在加载和 toggle 时去重，移除便捷方法保持一致', () async {
      final entry = _entry();
      final sameKey = _entry(ruleName: ' EXAMPLE ', ruleId: 'reimported');
      SharedPreferences.setMockInitialValues({
        _storageKey('scopeA'): [jsonEncode(entry), jsonEncode(sameKey)],
      });
      await store.load('scopeA');
      expect(store.entries, hasLength(1));
      expect(store.isFavorite(' eXaMpLe ', ' ${entry.detailUrl} '), isTrue);
      expect(await store.toggle(entry), isTrue);
      expect(store.entries, isEmpty);
      expect(await store.toggle(sameKey), isTrue);
      expect(await store.removeEntry(' example ', entry.detailUrl), isTrue);
      expect(await store.removeEntry('example', entry.detailUrl), isFalse);
      expect(await store.toggle(entry), isTrue);
      expect(await store.removeByKey(entry.key), isTrue);
      expect(await store.removeByKey(entry.key), isFalse);
      await store.load(null);
      await store.load('scopeA');
      expect(store.entries, isEmpty);
    });

    test('search 对标题、规则名、分组名忽略大小写过滤并按时间倒序', () async {
      await store.load('scopeA');
      final oldest = _entry(savedAtMs: 10);
      final newest = _entry(
        title: 'Sun Journey',
        detailUrl: '/detail/2',
        savedAtMs: 30,
      );
      final middle = _entry(
        title: 'Other Film',
        ruleName: 'Archive',
        groupName: 'Documentary',
        detailUrl: '/detail/3',
        savedAtMs: 20,
      );
      for (final entry in [newest, oldest, middle]) {
        await store.toggle(entry);
      }
      expect(store.entries, [newest, middle, oldest]);
      expect(store.search(' JOURNEY '), [newest, oldest]);
      expect(store.search('eXaMpLe'), [newest, oldest]);
      expect(store.search('CINEMA'), [newest, oldest]);
      expect(store.search('documentary'), [middle]);
      expect(store.search('missing'), isEmpty);
      expect(store.search('  '), [newest, middle, oldest]);
      expect(store.search('/detail/2'), isEmpty);
    });
  });
}

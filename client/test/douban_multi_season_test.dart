import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart' as sqlite;
import 'package:xingchen/douban.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/local_metadata.dart';

const _poster = 'https://img1.doubanio.com/view/photo/l/public/p1.jpg';
const _work = '瑞克和莫蒂';

Douban _provider(List<(String, String)> subjects, {String kind = 'tv'}) =>
    Douban(
      get: (uri) async {
        if (uri.path.endsWith('/weixin')) {
          return {
            'items': [
              for (final (i, row) in subjects.indexed)
                {
                  'target_type': kind,
                  'target': {
                    'id': '${i + 1}',
                    'title': row.$1,
                    'year': row.$2,
                    'cover_url': _poster,
                  },
                },
            ],
          };
        }
        if (uri.path.endsWith('/photos')) return {'photos': []};
        final id = uri.pathSegments.last;
        final row = subjects[int.parse(id) - 1];
        return {
          'id': id,
          'title': row.$1,
          'year': row.$2,
          'rating': {'value': 9.7},
          'intro': '跨维度冒险',
          'genres': ['动画', '科幻'],
          'cover_url': _poster,
        };
      },
    );

void main() {
  if (Platform.isLinux) {
    sqlite.open.overrideFor(
      sqlite.OperatingSystem.linux,
      () => DynamicLibrary.open('libsqlite3.so.0'),
    );
  }
  sqfliteFfiInit();
  for (final suffix in ['第一季', '第1季', 'Season 1', 'sEaSoN 1']) {
    test('年份兼容且唯一的 $suffix 可匹配并保留资料', () async {
      final data = await _provider([
        ('$_work 第二季', '2015'),
        ('$_work $suffix', '2013'),
        ('$_work 第1季', '2024'),
      ]).lookup('瑞克 · 和莫蒂', '2013', 'tv');
      expect(data?['doubanId'], '2');
      expect(data?['title'], _work);
      expect(data?['year'], '2013');
      expect(data?['poster'], _poster);
      expect(data?['overview'], '跨维度冒险');
      expect(data?['rating'], 9.7);
      expect(data?['genres'], ['动画', '科幻']);
    });
  }
  test('优先精确命中，多条精确结果不会降级选择第一季', () async {
    const rows = [('$_work 第一季', '2013'), (_work, '2014')];
    expect((await _provider(rows).lookup(_work, '', 'tv'))?['doubanId'], '2');
    expect(
      await _provider([...rows, (_work, '2015')]).lookup(_work, '', 'tv'),
      isNull,
    );
  });
  test('歧义、年份冲突、电影、明确季号和非第一季均不自动回退', () async {
    const first = ('$_work 第一季', '2013');
    expect(
      await _provider([first, ('$_work Season 1', '2013')])
          .lookup(_work, '', 'tv'),
      isNull,
    );
    expect(await _provider([first]).lookup(_work, '2015', 'tv'), isNull);
    expect(
      await _provider([first], kind: 'movie').lookup(_work, '', 'movie'),
      isNull,
    );
    expect(
      await _provider([('$_work 第二季 第一季', '2013')])
          .lookup('$_work 第二季', '', 'tv'),
      isNull,
    );
    expect(
      await _provider([('$_work Season 10', '2013')]).lookup(_work, '', 'tv'),
      isNull,
    );
  });
  test('只清除合集尾部第一季，不删除显式季号或片名中间文字', () async {
    for (final title in ['鬼灭之刃 第二季', '星辰 S01', '群星 Season 1', '旅程 第1季']) {
      expect(
        (await _provider([(title, '2020')]).lookup(title, '', 'tv'))?['title'],
        title,
      );
      expect(Douban.displayTitle('旅程 第一季', title, 'tv'), '旅程 第一季');
    }
    expect(Douban.displayTitle('第一季 归来', _work, 'tv'), '第一季 归来');
    expect(Douban.displayTitle('旅程 第一季', _work, 'movie'), '旅程 第一季');
    expect(Douban.displayTitle('第一季', _work, 'tv'), '第一季');
    expect(Douban.displayTitle('旅程 · 第1季', _work, 'tv'), '旅程');
  });
  test('手动选中第一季后，详情、SQLite 旧缓存与离线快照使用合集名', () async {
    final provider = _provider([('$_work 第一季', '2013')]);
    final store = LocalMetadata(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
      provider: provider,
    );
    addTearDown(() async => (await store.db).close());
    final chosen = (await provider.search(_work, 'tv')).single;
    final entry = LibraryEntry([
      {'work': 'w', 'workTitle': _work, 'episode': 1},
    ], chosen);
    expect(chosen['title'], '$_work 第一季');
    expect(LocalMetadata.displayTitle(entry, chosen['title']), _work);
    final result = await store.resolve(
      'scope',
      entry,
      current: () => true,
      force: true,
    );
    expect(result?['title'], _work);
    expect(result?['rating'], 9.7);
    expect(result?['poster'], _poster);
    expect(result?['genres'], ['动画', '科幻']);
    expect(result?['overview'], '跨维度冒险');
    expect(result?['year'], '2013');
    expect(chosen['title'], '$_work 第一季');
    await (await store.db).update('media', {
      'payload': '{"title":"瑞克和莫蒂 Season 1","rating":9.7}',
    });
    final snapshot = await store.snapshot('scope', [entry]);
    expect(snapshot['w']?['title'], _work);
    expect(snapshot['w']?['rating'], 9.7);
    expect((await store.cached('scope', entry))?['title'], _work);
  });
}

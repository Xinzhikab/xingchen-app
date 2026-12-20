import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_upload.dart';

void main() {
  test('向服务器按名称查询，按 ID 查询时不发送作品名和任何凭据', () async {
    final requests = <Entry>[];
    Future<Entry> call(Entry body) async {
      requests.add(body);
      return {
        'success': true,
        'items': [
          {'external': 'movie:12', 'title': '示例'},
        ],
      };
    }

    expect(
      (await lookupTmdb(
        call,
        'movie',
        id: '12',
        query: 'ignored',
      )).single['title'],
      '示例',
    );
    await lookupTmdb(call, 'collection', query: '示例');
    expect(requests, [
      {'op': 'lookup', 'type': 'movie', 'id': '12'},
      {'op': 'lookup', 'type': 'collection', 'query': '示例'},
    ]);
  });

  test('手机只进入有效分类和季目录，上传标识且不回传原路径', () async {
    final tree = <String, List<(String, String, bool)>>{
      'root': [('a', '[分类] 番剧', true), ('b', '私人', true)],
      'a': [('c', '[AS][123] 示例', true)],
      'c': [('d', 'S02', true)],
      'd': [('e', 'S02E09[国语].mp4', false), ('f', 'S01E09.mkv', false)],
    };
    final visited = <String>[];
    final staged = <Entry>[];
    await scanOnDevice(
      'drive',
      (p) async {
        if (p['action'] == 'scan') {
          return {'success': true, 'scan': 'token', 'root': 'root'};
        }
        if (p['action'] == 'page') {
          visited.add(p['folder']);
          return {
            'success': true,
            'items': [
              for (final (id, name, dir) in tree[p['folder']]!)
                {'ref': id, 'name': name, 'dir': dir},
            ],
          };
        }
        if (p['action'] == 'stage') staged.addAll(p['items']);
        return {'success': true};
      },
      () => true,
      (_, _) {},
    );
    expect(visited, ['root', 'a', 'c', 'd']);
    expect(staged[4], {
      'ref': 'e',
      'kind': 'AS',
      'id': '123',
      'season': '02',
      'episode': 9,
    });
    expect(staged.last['kind'], isNull);
    expect(staged.toString(), isNot(contains('私人')));
  });
  test('断线后拒绝提交', () async {
    var active = true;
    final calls = <String>[];
    await expectLater(
      scanOnDevice(
        'drive',
        (p) async {
          calls.add(p['action']);
          if (p['action'] == 'scan') {
            return {'success': true, 'scan': 'token', 'root': 'root'};
          }
          active = false;
          return {'success': true, 'items': []};
        },
        () => active,
        (_, _) {},
      ),
      throwsStateError,
    );
    expect(calls, ['scan', 'page']);
  });
}

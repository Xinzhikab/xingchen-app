import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/folder_import.dart';
import 'package:xingchen/providers.dart';
import 'package:xingchen/room_drive.dart';
import 'package:xingchen/room.dart';

RowData dir(String ref) => {'directory': true, 'name': ref, 'ref': ref};
RowData file(String ref, int episode, {bool added = false}) => {
  'directory': false,
  'name': '$ref.mkv',
  'ref': ref,
  'group': 'tv:42',
  'season': '01',
  'episode': episode,
  'added': added,
};
Future<void> tap(WidgetTester t, String text) async {
  final finder = find.text(text);
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

class _Mount extends Fake implements AuthService {
  final merged = <Map>[];
  @override
  String cacheScope(Room expected) => 'scope';
  @override
  bool canControl(Room room) => true;
  @override
  Future<RowData> provider(Room r, String endpoint, RowData fields) async {
    const video = {'id': 'v', 'directory': false, 'title': '湖边.S01E02.mkv'};
    if (endpoint == 'browse') {
      return {
        'entries': [
          video,
          {'id': 's', 'directory': false, 'title': '字幕.srt'},
        ],
        'total': 2,
      };
    }
    if (endpoint == 'import' && (fields['entryIds'] as List).single == 'v') {
      return {
        'entries': [video],
      };
    }
    throw StateError('unexpected');
  }

  @override
  void mergeEntries(Room r, List entries) => merged.addAll(entries.cast<Map>());
}

void main() {
  testWidgets('通用挂载只导入视频，合并房间文件时保留季集', (t) async {
    final service = _Mount();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => importMountFolder(
                c,
                service,
                Room.parse({'id': 'A'})!,
                {'id': 'root', 'directory': true, 'title': '合集'},
              ),
              child: const Text('导入'),
            ),
          ),
        ),
      ),
    );
    await tap(t, '导入');
    expect(service.merged, isEmpty);
    expect(find.textContaining('跳过 1 个文件'), findsOneWidget);
    await tap(t, '确认导入（1 项）');
    expect(service.merged.single['episode'], 2);
    expect(service.merged.single['season'], 1);
  });
  testWidgets('取消扫描不读取下一页也不写入', (t) async {
    final wait = Completer<({List<RowData> items, bool more})>();
    int calls = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => Navigator.push(
                c,
                MaterialPageRoute(
                  builder: (_) => FolderImportPage(
                    title: '目录',
                    root: null,
                    managed: true,
                    valid: () => true,
                    read: (_, _) async {
                      calls++;
                      return wait.future;
                    },
                    add: (_) async => fail('不可写入'),
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('取消扫描'));
    wait.complete((items: [dir('a')], more: true));
    await t.pumpAndSettle();
    expect(calls, 1);
  });
  testWidgets('320 宽从文件夹扫描跨页子目录，按季集合并，确认后才写入，保留已有首选', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    final calls = <RowData>[];
    final enriched = <String>[];
    var opened = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomDrive(
            roomId: 'ABC',
            owner: true,
            openLibrary: () => opened = true,
            enrich: (work) async {
              enriched.add(work);
            },
            request: (p) async {
              calls.add(p);
              if (p['op'] == 'lookup') {
                return {
                  'items': [
                    {'external': 'tv:42', 'title': '旅程'},
                  ],
                };
              }
              switch (p['action']) {
                case 'list':
                  return {
                    'drives': [
                      {'drive': 'd', 'name': '夸克网盘', 'canBrowse': true},
                    ],
                  };
                case 'driveBrowse':
                  if (p['folder'] == null) {
                    return {
                      'items': [dir('剧集')],
                    };
                  }
                  if (p['folder'] == '剧集') {
                    return {
                      'items': [dir('S01')],
                    };
                  }
                  if (p['page'] == 1) {
                    return {
                      'items': [file('4k', 1), file('old', 3, added: true)],
                      'more': true,
                    };
                  }
                  return {
                    'items': [
                      {...file('hd', 1, added: true), 'preferred': true},
                      file('two', 2),
                    ],
                  };
                case 'workSearch':
                  return {'items': []};
                case 'driveAdd':
                  return {
                    'changed': true,
                    'work': 'w',
                    'resourceId': 'a',
                    'versions': p['resourceId'] == 'hd' ? 2 : 1,
                  };
                default:
                  throw StateError('unexpected');
              }
            },
          ),
        ),
      ),
    );
    await tap(t, '刷新片源');
    await tap(t, '夸克网盘');
    await tap(t, '导入');
    expect(find.text('旅程'), findsNWidgets(2));
    expect(find.textContaining('跳过 1 个文件'), findsOneWidget);
    expect(calls.where((p) => p['action'] == 'driveAdd'), isEmpty);
    expect(calls.where((p) => p['op'] == 'lookup').single, {
      'op': 'lookup',
      'type': 'tv',
      'id': '42',
    });
    await tap(t, '取消全选');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确认导入（0 项）'))
          .onPressed,
      isNull,
    );
    await tap(t, '全选');
    await tap(t, '确认导入（2 项）');
    expect(
      calls.where((p) => p['action'] == 'driveAdd').map((v) => v['resourceId']),
      ['hd', 'two'],
    );
    expect(enriched, ['w']);
    expect(find.textContaining('已导入 2 项'), findsOneWidget);
    await tap(t, '查看房间片库');
    expect(opened, isTrue);
  });
  testWidgets('部分失败只重试未成功项，错误不泄露响应', (t) async {
    final ids = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: FolderImportPage(
          title: '电影',
          root: null,
          managed: true,
          valid: () => true,
          read: (_, _) async =>
              (items: [file('a', 1), file('b', 2), file('c', 3)], more: false),
          add: (row) async {
            ids.add(row['ref']);
            if (ids.length == 2) throw const SourceFailure('BUSY');
            return 1;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, '确认导入（3 项）');
    expect(ids, ['a', 'b']);
    expect(find.textContaining('网盘正忙'), findsOneWidget);
    await tap(t, '确认导入（2 项）');
    expect(ids, ['a', 'b', 'b', 'c']);
  });
  testWidgets('切房后不继续写入下一集', (t) async {
    final wait = Completer<int>();
    var valid = true;
    int count = 0;
    await t.pumpWidget(
      MaterialApp(
        home: FolderImportPage(
          title: '剧',
          root: 'dir',
          managed: true,
          valid: () => valid,
          read: (_, _) async =>
              (items: [file('a', 1), file('b', 2)], more: false),
          add: (_) async {
            count++;
            return wait.future;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('确认导入（2 项）'));
    await t.pump();
    valid = false;
    wait.complete(1);
    await t.pumpAndSettle();
    expect(count, 1);
    expect(find.textContaining('房间或权限已变化'), findsOneWidget);
  });
  testWidgets('扫描失败无提交入口', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: FolderImportPage(
          title: '剧',
          root: null,
          managed: true,
          valid: () => true,
          read: (_, page) async {
            if (page == 2) throw StateError('private details');
            return (items: [file('a', 1)], more: true);
          },
          add: (_) async => fail('不可写入'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('目录读取不完整'), findsOneWidget);
    expect(find.textContaining('private details'), findsNothing);
    expect(find.textContaining('确认导入'), findsNothing);
  });
  test('通用挂载忽略字幕和重复引用，识别季集，避免目录循环', () async {
    final plan = FolderPlan();
    await plan.scan(
      root: 'root',
      title: '年',
      managed: false,
      active: () => true,
      progress: () {},
      read: (parent, page) async => (
        items: [
          dir('root'),
          for (final name in ['show.S02E03.mkv', 'show.S02E03.mkv', 'show.srt'])
            mountFile({'title': name, 'directory': false, 'id': name}),
        ],
        more: false,
      ),
    );
    expect(plan.folders, 1);
    expect(plan.skipped, 1);
    expect(plan.matches.single.file['season'], 2);
    expect(plan.matches.single.file['episode'], 3);
  });
}

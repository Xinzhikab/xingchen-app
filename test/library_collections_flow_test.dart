import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/screens/library_collections.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/player/player_room_layout.dart';

import 'library_activity_test.dart' show ActivitySource;
import 'source_v2_test.dart' show bind, resource, directoryId;

void main() {
  late ActivitySource source;
  late LibrarySources model;
  late List<LibraryRow> requests;
  late List<String> ids;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    requests = [];
    ids = ['w'];
    LibraryRow? created;
    source = ActivitySource((action, p) async {
      if (action == 'list') {
        return {
          'success': true,
          'works': [
            {
              'uid': 'w',
              'title': '样本',
              'external': 'tv:123',
              'aliases': ['测试别名'],
            },
          ],
          'entries': [
            {
              ...resource(),
              'work': 'w',
              'episodeId': 'e1',
              'episode': 1,
              'season': '01',
            },
            {
              ...resource(id: directoryId),
              'work': 'w',
              'episodeId': 'e3',
              'episode': 3,
              'season': '01',
            },
          ],
        };
      }
      requests.add(p);
      switch (p['op']) {
        case 'playlist-create':
          created = {
            'id': 'created',
            'scope': p['scope'],
            'name': p['name'],
            'revision': 1,
            'works': <String>[],
          };
          return {'success': true, 'item': created};
        case 'playlists':
          return {
            'success': true,
            'canCreateRoom': false,
            'items': [
              ?created,
              {
                'scope': 'personal',
                'id': 'p',
                'revision': 3,
                'canEdit': true,
                'name': '自建单',
                'works': ids,
              },
              {
                'scope': 'room',
                'id': 'r',
                'revision': 2,
                'canEdit': false,
                'name': '本房单',
                'works': ['w'],
                'creator': 'id',
                'creatorName': '创建人',
              },
            ],
          };
        case 'playlist-edit':
          ids = List<String>.from(p['works'] ?? []);
          return {'success': true};
        case 'updates':
          return {
            'success': true,
            'items': [
              {'work': 'w', 'notice': 'first', 'restored': true},
            ],
          };
        case 'favorites':
          return {
            'success': true,
            'items': [
              {'work': 'w'},
            ],
          };
        case 'state':
          return {
            'success': true,
            'personal': {'episodeId': 'e1', 'seconds': 13},
            'room': {'episodeId': 'e3', 'seconds': 82},
          };
        case 'history-episodes':
          return {
            'success': true,
            'items': [
              for (final n in [3, 1])
                {'work': 'w', 'episodeId': 'e$n', 'seconds': 30, 'updated': n},
            ],
          };
        case 'history':
          return {
            'success': true,
            'items': [
              {'work': 'w', 'episodeId': 'e3', 'seconds': 30, 'updated': 3},
            ],
          };
        default:
          return {'success': true, 'items': []};
      }
    });
    bind(source);
    model = LibrarySources(source)..bindIdentity('example', 'alice', 'room');
    await model.refresh();
  });
  tearDown(() {
    model.dispose();
    source.dispose();
  });
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target.first);
    await t.tap(target.first);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: LibraryCollections(model: model, onOpen: (_) {}),
        ),
      ),
    );
    await tap(t, find.text('我的片单'));
  }

  testWidgets('加入片单时新建片单，保留原改选，统一提交一次', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showLibraryMembership(context, model, model.resources.first),
              child: const Text('选择片单'),
            ),
          ),
        ),
      ),
    );
    await tap(t, find.text('选择片单'));
    await tap(t, find.text('自建单'));
    await tap(t, find.byTooltip('新建片单'));
    await t.enterText(find.byType(TextFormField), '新片单');
    await t.pumpAndSettle();
    await tap(t, find.text('保存'));
    expect(find.text('加入 1 张 · 移出 1 张'), findsOneWidget);
    await tap(t, find.text('加入 1 张 · 移出 1 张'));
    final edit = requests.singleWhere((p) => p['op'] == 'playlist-edit');
    expect(edit['changes'], [
      {
        'id': 'created',
        'revision': 1,
        'add': ['w'],
      },
      {
        'id': 'p',
        'revision': 3,
        'remove': ['w'],
      },
    ]);
  });

  testWidgets('个人片单移出和撤销使用精确版本与原顺序', (t) async {
    await open(t);
    await tap(t, find.text('自建单'));
    await t.longPress(find.text('样本'));
    await t.pumpAndSettle();
    await tap(t, find.text('移出 1 部'));
    expect(ids, isEmpty);
    await tap(t, find.text('撤销'));
    expect(ids, ['w']);
    expect(
      requests.lastWhere((e) => e['op'] == 'playlist-edit')['revision'],
      4,
    );
  });
  testWidgets('普通成员可增减，不可新建、改名和删除房间片单，切房立即清屏', (t) async {
    await open(t);
    await tap(t, find.text('房间片单 1'));
    expect(find.byTooltip('新建片单'), findsNothing);
    expect(find.textContaining('创建人'), findsOneWidget);
    await tap(t, find.text('本房单'));
    await tap(t, find.byTooltip('更多'));
    expect(find.text('修改名称'), findsNothing);
    expect(find.text('删除片单'), findsNothing);
    await tap(t, find.text('移出影片'));
    await tap(t, find.text('全选'));
    await tap(t, find.text('移出 1 部'));
    await tap(t, find.text('取消'));
    expect(requests.any((e) => e['op'] == 'playlist-edit'), isFalse);
    model.bindIdentity('example', 'alice', 'other');
    await t.pumpAndSettle();
    expect(find.text('样本'), findsNothing);
    expect(find.text('片库已变化，请返回'), findsOneWidget);
  });
  testWidgets('更新确认取消不改状态，详情显示房间与个人进度，缺集不发起投票', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: LibraryUpdateBar(model: model)),
      ),
    );
    await tap(t, find.text('仅看更新'));
    await tap(t, find.text('全部已读'));
    await tap(t, find.text('取消'));
    expect(model.notices.length, 1);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: libraryHistoryDetail(model, model.resources.first),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('房间 · 第 3 集 · 1:22'), findsOneWidget);
    expect(find.textContaining('个人 · 第 1 集 · 0:13'), findsOneWidget);
    expect(model.notices, isEmpty);
    expect(model.search('', favoritesOnly: true).length, 1);
    await tap(t, find.byKey(const ValueKey('episode-01-2')));
    expect(requests.where((e) => e['op'] == 'ack').length, 1);
    await model.loadUpdates();
    expect(model.notices.length, 1);
  });
  test('删除旧集不影响续看，删最新集不回退旧集', () {
    expect(model.episodeHistory.length, 2);
    model.forgetHistory([model.episodeHistory.last]);
    expect(model.historyRows.single['episodeId'], 'e3');
    model.forgetHistory([model.episodeHistory.first]);
    expect(model.historyRows, isEmpty);
  });
  testWidgets('横屏投票占右侧分栏，收起聊天也不覆盖视频', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PlayerRoomLayout(
            video: ColoredBox(key: Key('video'), color: Colors.black),
            chat: Text('聊天'),
            vote: Text('投票'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      expect(
        t.getRect(find.text('投票')).left,
        greaterThanOrEqualTo(t.getRect(find.byKey(const Key('video'))).right),
      );
      if (i == 0) await tap(t, find.byTooltip('收起聊天'));
    }
  });
}

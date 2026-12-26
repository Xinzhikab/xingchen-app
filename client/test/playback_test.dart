import 'package:xingchen/library_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/details.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/playback.dart';

void main() {
  test('同步拒绝过期换集、旧时钟与切房事件', () {
    final r = Room.parse({
      'id': 'A',
      'generation': 1,
      'playback': {'revision': 2, 'selectionVersion': 1, 'serverTime': 100},
    })!;
    for (final data in [
      {'revision': 1},
      {'revision': 2, 'serverTime': 90},
      {'selectionVersion': 0, 'revision': 4},
      {'roomId': 'B', 'revision': 4},
    ]) {
      expect(r.apply('playback-sync', data, envelope: false), same(r));
    }
    expect(
      r.apply('playback-command', {
        'roomId': 'A',
        'generation': 1,
        'payload': {'revision': 3, 'playbackRate': 1.5},
      }, envelope: true).playback['playbackRate'],
      1.5,
    );
    expect(
      positionKey('a', {'id': 'v1', 'episodeId': 'e'}),
      positionKey('a', {'id': 'v2', 'episodeId': 'e'}),
    );
  });
  testWidgets('320 宽详情切季切集及版本', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final files = [
      for (final s in [1, 2])
        for (final e in [1, 2])
          for (final v in [1, 2])
            {
              'work': 'show',
              'season': s,
              'episode': e,
              'title': 'S${s}E${e}V$v',
              'priority': v * 50,
            },
    ];
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(files, {'title': '旅途'}),
          room: Room.parse({'id': 'A'})!,
          favorite: null,
          onPlay: () {},
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    expect(find.text('旅途'), findsOneWidget);
    await tap(find.text('第 1 季'));
    await tap(find.text('第 2 季').last);
    await tap(find.byKey(const Key('episode-2-2')));
    expect(find.textContaining('S2E2V2'), findsOneWidget);
    await tap(find.byTooltip('列表选集'));
    expect(
      t.widget<ListTile>(find.byKey(const Key('episode-2-2'))).selected,
      isTrue,
    );
    await tap(find.byTooltip('网格选集'));
    await tap(find.text('换源'));
    expect(find.text('切换片源 · 第 2 集'), findsOneWidget);
    expect(find.text('S2E1V1'), findsNothing);
    expect(
      t.widget<ListTile>(find.widgetWithText(ListTile, 'S2E2V2')).selected,
      isTrue,
    );
    await tap(find.text('S2E2V1'));
    expect(find.textContaining('S2E2V1'), findsOneWidget);
    await tap(find.byKey(const Key('episode-2-1')));
    await tap(find.byKey(const Key('episode-2-2')));
    expect(find.textContaining('S2E2V1'), findsOneWidget);
  });
  testWidgets('电影无图回退、长简介、对象演员、收藏和权限', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var saved = false;
    final story = '很长的剧情简介。' * 80;
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(
            [
              {'work': 'w', 'title': '原盘'},
            ],
            {
              'title': '电影标题',
              'external': 'movie:1',
              'runtime': 100,
              'year': 2023,
              'vote_average': 8.6,
              'cast': [
                {'name': '演员甲'},
                '演员乙',
              ],
              'directors': [
                {'name': '导演甲'},
              ],
              'aliases': ['别名甲'],
              'overview': story,
            },
          ),
          room: Room.parse({'id': 'A'})!,
          favorite: () async => saved = !saved,
          onPlay: () => fail('不能播放'),
        ),
      ),
    );
    expect(find.text('电影标题'), findsOneWidget);
    expect(find.byKey(const Key('title-poster')), findsOneWidget);
    expect(find.text('2023 · 电影 · 1 小时 40 分钟'), findsOneWidget);
    expect(find.text('★ 8.6'), findsOneWidget);
    expect(find.byKey(const Key('detail-cast')), findsOneWidget);
    expect(find.text('选集'), findsNothing);
    expect(find.byTooltip('分享片名'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '一起看'))
          .onPressed,
      isNull,
    );
    await t.tap(find.byTooltip('收藏片目'));
    await t.pumpAndSettle();
    expect(saved, isTrue);
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    await t.ensureVisible(find.text('查看资料'));
    await t.pumpAndSettle();
    await t.tap(find.text('查看资料'));
    await t.pumpAndSettle();
    expect(find.text('作品资料'), findsOneWidget);
    expect(find.text(story), findsWidgets);
    await t.ensureVisible(find.byKey(const Key('cast-strip')));
    await t.pumpAndSettle();
    for (final name in ['演员甲', '导演甲', '别名甲']) {
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    }
  });
  testWidgets('房间与个人进度、分页、缺集和特别篇', (t) async {
    final files = [
      for (final n in [1, 3, 25])
        {
          'work': 'w',
          'id': 'f$n',
          'episodeId': 'e$n',
          'season': 1,
          'episode': n,
        },
      {'work': 'w', 'id': 'special', 'season': 0, 'episode': 1},
    ];
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(files, {'title': '剧集'}),
          room: Room.parse({
            'id': 'A',
            'files': files,
            'playback': {'fileId': 'f25', 'currentTime': 72, 'duration': 100},
          })!,
          personal: const {'episodeId': 'e1', 'seconds': 18},
          favorite: null,
          onPlay: () {},
        ),
      ),
    );
    expect(find.text('进入房间'), findsOneWidget);
    expect(find.text('房间 · 第 25 集 · 1:12'), findsOneWidget);
    expect(find.text('个人 · 第 1 集 · 0:18'), findsOneWidget);
    expect(find.text('25'), findsOneWidget);
    expect(find.text('2'), findsNothing);
    await t.ensureVisible(find.text('1–24'));
    await t.pumpAndSettle();
    await t.tap(find.text('1–24'));
    await t.pumpAndSettle();
    final gap = find.byKey(const Key('episode-1-2'));
    await t.ensureVisible(gap);
    await t.pumpAndSettle();
    await t.tap(gap);
    await t.pump();
    expect(find.text('第 2 集暂无可用片源'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('第 1 季'));
    await t.pumpAndSettle();
    await t.tap(find.text('第 1 季'));
    await t.pumpAndSettle();
    await t.tap(find.text('特别篇').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('episode-0-1')), findsOneWidget);
  });

  testWidgets('横屏切集不沿用上一集进度，收起头图后可返回', (t) async {
    await t.binding.setSurfaceSize(const Size(680, 320));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final files = [
      for (final i in [1, 2])
        {
          'id': 'f$i',
          'work': 'w',
          'season': 1,
          'episode': i,
          'episodeId': 'e$i',
          'title': '文件$i',
        },
    ];
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(files, {'title': '新旅程', 'overview': '剧情。' * 100}),
          room: Room.parse({
            'id': 'A',
            'files': files,
            'playback': {'fileId': 'f1', 'currentTime': 30, 'duration': 120},
          })!,
          favorite: null,
          onPlay: () {},
        ),
      ),
    );
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .25,
    );
    final second = find.byKey(const Key('episode-1-2'));
    await Scrollable.ensureVisible(t.element(second), alignment: .5);
    await t.pumpAndSettle();
    await t.tap(second);
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(BackButton).hitTestable(), findsOneWidget);
    expect(find.text('房间 · 第 1 集 · 0:30'), findsOneWidget);
  });
  testWidgets('缺源收藏保留资料和取消入口', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(
            [
              {'work': 'w', 'unavailable': true},
            ],
            {'title': '保留片名'},
          ),
          room: Room.parse({'id': 'A'})!,
          favorite: () async => false,
          initiallySaved: true,
          onPlay: () => fail('不可播放'),
        ),
      ),
    );
    expect(find.text('暂无片源'), findsOneWidget);
    expect(find.text('保留片名'), findsOneWidget);
    expect(find.text('一起看'), findsNothing);
    await t.tap(find.byTooltip('取消收藏'));
    await t.pumpAndSettle();
    expect(find.byTooltip('收藏片目'), findsOneWidget);
  });
  testWidgets('版本设置校验范围，移出整部作品需要再次确认', (t) async {
    Map? sent;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => LibrarySettings(
                  resource: const {'id': 'v', 'work': 'w'},
                  call: (data) async {
                    sent = data;
                    return {'success': true};
                  },
                ),
              ),
              child: const Text('设置'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await tap('设置');
    await t.enterText(find.byType(TextField).first, '101');
    await tap('保存');
    expect(sent, isNull);
    await t.enterText(find.byType(TextField).first, '80');
    await t.enterText(find.byType(TextField).last, '-560');
    await tap('保存');
    expect(sent, {
      'action': 'tune',
      'resourceId': 'v',
      'priority': 80,
      'delayMs': -560,
    });
    sent = null;
    await tap('设置');
    await tap('移出本房片库');
    expect(sent, isNull);
    await tap('确认移出');
    expect(sent, {'action': 'workRemove', 'work': 'w'});
  });

  testWidgets('两倍字号取消预选，投票按钮保持禁用', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 680),
            textScaler: TextScaler.linear(2),
          ),
          child: WorkDetails(
            item: LibraryEntry(
              [
                for (final n in [1, 2])
                  {'work': 'w', 'season': '01', 'episode': n, 'title': '文件$n'},
              ],
              {'title': '超长标题' * 12},
            ),
            room: Room.parse({
              'id': 'a',
              'capabilities': {'selectionVote': true},
            })!,
            favorite: null,
            onPlay: () => fail('不能播放'),
          ),
        ),
      ),
    );
    for (final n in [2, 1]) {
      final button = find.byKey(Key('episode-01-$n'));
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.textContaining('文件$n'), findsOneWidget);
    }
    expect(find.text('选择想看的集数'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '发起投票'))
          .onPressed,
      isNull,
    );
  });
}

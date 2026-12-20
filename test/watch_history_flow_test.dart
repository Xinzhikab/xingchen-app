import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:socket_io_client/src/manager.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/screens/watch_history.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/theme.dart';

class _HistorySocket extends io.Socket {
  _HistorySocket()
    : super(
        Manager(uri: 'http://test.invalid', options: {'autoConnect': false}),
        '/',
        {},
      ) {
    connected = true;
  }
  final requests = <Map>[];
  Function? respond;
  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    expect(event, 'account-action');
    requests.add(data as Map);
    respond = ack;
  }
}

Map<String, dynamic> entry(int episode, {int days = 0, bool done = false}) {
  final now = DateTime.now();
  return {
    'fileId': 'remote:/demo/$episode',
    'lastWatchTime': DateTime(
      now.year,
      now.month,
      now.day - days,
      0,
      0,
      0,
      0,
      episode,
    ).toIso8601String(),
    'progress': done ? 92 : 30,
    'duration': 100,
  };
}

void main() {
  test('越界历史不算看完，合法片尾仍算看完', () {
    final bad = resolveHistoryItem({...entry(1), 'duration': 6120, 'progress': 34872});
    expect(bad.isFinished, isFalse);
    expect(bad.ratio, 0);
    expect(resolveHistoryItem({...entry(1), 'duration': 6120, 'progress': 6120}).isFinished, isTrue);
  });
  test('跨年昨天仍显示年月日和时间', () {
    expect(
      fmtHistoryRelativeTime(
        DateTime(2025, 12, 31, 23, 59),
        clock: DateTime(2026, 1, 1, 0, 1),
      ),
      '2025/12/31 23:59',
    );
  });
  final s = AppSession.I;
  late _HistorySocket socket;
  var resumed = false;
  setUp(() {
    resumed = false;
    socket = _HistorySocket();
    s.socket = socket;
    LibraryStore.I.seedForTest(
      [SeriesMeta(id: 'demo', title: '测试列车', overview: '列车简介')],
      [
        for (var i = 1; i <= 4; i++)
          EpisodeMeta(seriesId: 'demo', quarkPath: '/demo/$i', episode: i),
      ],
    );
    s.history = [
      entry(1, days: 1),
      entry(2, done: true),
      entry(3, done: true),
      entry(4),
      {
        'fileId': 'other',
        'title': '测试列车',
        'duration': 100,
        'progress': 95,
        'lastWatchTime': DateTime.now().toIso8601String(),
      },
    ];
  });
  tearDown(() {
    s.socket = null;
    s.history = [];
    s.fileNameCache.clear();
    LibraryStore.I.seedForTest([], []);
  });
  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: WatchHistoryScreen(
          onResume: (_) async {
            resumed = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('同名不误合并，跨日分组，查看单集详情保留列表且不播放', (tester) async {
    await open(tester);
    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('2 部'), findsOneWidget);
    expect(find.text('测试列车 · 第3集'), findsNothing);
    await tap(tester, find.text('测试列车 · 3 集'));
    expect(
      tester.getTopLeft(find.text('测试列车 · 第4集')).dy,
      lessThan(tester.getTopLeft(find.text('测试列车 · 第3集')).dy),
    );
    await tap(tester, find.text('测试列车 · 第3集'));
    expect(find.text('列车简介'), findsOneWidget);
    expect(resumed, isFalse);
    await tap(tester, find.byTooltip('返回'));
    expect(find.text('测试列车 · 第3集'), findsOneWidget);
    expect(find.text('全部 3'), findsOneWidget);
  });
  testWidgets('组合筛选，长按只选本组，取消保留勾选，确认期间的新增记录不受影响', (tester) async {
    await open(tester);
    await tap(tester, find.text('已看完 2'));
    await tap(tester, find.text('夸克 1'));
    final group = find.text('测试列车 · 2 集');
    await tester.longPress(group);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await tap(tester, find.text('删除所选 (2)'));
    expect(socket.requests, isEmpty);
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('删除所选 (2)'));
    s.history.add(entry(5, done: true));
    await tap(tester, find.text('确认删除'));
    expect(socket.requests.single['ids'], hasLength(2));
    expect(socket.requests.single.containsKey('fileIds'), isFalse);
    socket.respond!({'success': true});
    await tester.pumpAndSettle();
    expect(s.history.map((e) => e['fileId']), [
      'remote:/demo/1',
      'remote:/demo/4',
      'other',
      'remote:/demo/5',
    ]);
  });
  testWidgets('大字、组合搜索、无结果重置、管理与全选', (tester) async {
    await open(tester, scale: 2);
    await tester.enterText(find.byType(TextField), '夸克 测试列车 第 3 集');
    await tester.pumpAndSettle();
    expect(find.text('全部 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pumpAndSettle();
    await tap(tester, find.text('一键重置'));
    await tap(tester, find.byTooltip('批量管理'));
    await tap(tester, find.text('全选'));
    expect(find.text('删除所选 (5)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('年度面板可进入月份和详情，返回保持月份', (tester) async {
    await open(tester);
    await tap(tester, find.byTooltip('历史操作'));
    await tap(tester, find.text('年度回顾'));
    await tap(tester, find.textContaining('月 · ').first);
    await tap(tester, find.text('测试列车 · 第3集'));
    expect(resumed, isFalse);
    await tap(tester, find.byTooltip('返回'));
    expect(find.byTooltip('返回年度统计'), findsOneWidget);
  });
  testWidgets('清理和清空确认都包含筛选外记录，取消不发送请求', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '第3集');
    await tester.pumpAndSettle();
    for (final pair in [('清理已看完记录', 3), ('清空全部历史', 5)]) {
      await tap(tester, find.byTooltip('历史操作'));
      await tap(tester, find.text(pair.$1));
      expect(find.textContaining('共 ${pair.$2} 条记录'), findsOneWidget);
      await tap(tester, find.text('取消'));
    }
    expect(socket.requests, isEmpty);
    expect(s.history, hasLength(5));
  });
  test('记录变化和旧服未命中不能伪报成功', () async {
    final item = s.history.first;
    final stale = Map<String, dynamic>.of(item)..['progress'] = 10;
    expect((await s.deleteWatchHistory(items: [stale]))['success'], isFalse);
    expect(socket.requests, isEmpty);
    final pending = s.deleteWatchHistory(items: [item]);
    socket.respond!({'success': true, 'message': '已删除 0 条观影记录'});
    expect((await pending)['success'], isFalse);
    expect(s.history, contains(item));
  });
  test('只删选中版本，同文件新记录及提交后的新进度保留', () async {
    final old = entry(1, days: 3);
    s.history = [old, entry(1)];
    final result = s.deleteWatchHistory(items: [old]);
    socket.respond!({'success': true});
    await result;
    expect(s.history, hasLength(1));
    final clear = s.deleteWatchHistory(clearAll: true);
    expect(socket.requests.last['ids'], hasLength(1));
    expect(socket.requests.last['clearAll'], isNot(true));
    s.history.add(entry(2));
    socket.respond!({'success': true});
    await clear;
    expect(s.history.single['fileId'], 'remote:/demo/2');
  });
}

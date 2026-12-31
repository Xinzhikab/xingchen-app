import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/bilibili/bili_danmaku.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/kazumi/modules/danmaku/danmaku_episode_response.dart';
import 'package:xingchen/kazumi/modules/danmaku/danmaku_module.dart';
import 'package:xingchen/kazumi/request/apis/danmaku_api.dart';
import 'package:xingchen/kazumi/request/core/network_exception.dart';
import 'package:xingchen/live/live_site.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/video_danmaku.dart';
import 'package:xingchen/video_log.dart';

class _Live implements LiveDanmakuClient {
  final stream = StreamController<LiveDanmakuMessage>.broadcast(sync: true);
  bool closed = false;
  @override
  Stream<LiveDanmakuMessage> get messages => stream.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> close() async {
    closed = true;
    await stream.close();
  }
}

class _Bili extends Fake implements BiliService {
  final calls = <String>[];
  @override
  void close() {
    calls.add('close');
  }

  @override
  Future<List<BiliDanmakuItem>> danmaku(
    int cid, {
    int Function()? fallbackSegment,
  }) async {
    calls.add('cid:$cid');
    return [
      BiliDanmakuItem(
        timeSeconds: 1.5,
        text: 'P$cid',
        mode: 1,
        color: 0xffffff,
      ),
    ];
  }

  @override
  Future<List<BiliSearchResult>> search(String keyword) async {
    calls.add(keyword);
    return [
      BiliSearchResult(
        bvid: 'BV1xx411c7mD',
        title: keyword,
        cover: '',
        author: '',
        playCount: 1,
        duration: 20,
      ),
    ];
  }

  @override
  Future<BiliVideoDetail> detail({String? bvid, int? aid}) async =>
      BiliVideoDetail(
        bvid: bvid!,
        title: '星空 第二季',
        description: '',
        author: '',
        cover: '',
        pages: const [
          BiliPage(cid: 11, page: 1, part: '第1集', duration: 10),
          BiliPage(cid: 77, page: 2, part: '第07集', duration: 10),
        ],
      );
}

class _Segmented extends _Bili {
  _Segmented({this.snapshot = false});
  final bool snapshot;
  int failures = 0;
  final pending = Completer<List<BiliDanmakuItem>>();
  @override
  Future<List<BiliDanmakuItem>> danmaku(
    int cid, {
    int Function()? fallbackSegment,
  }) {
    final target = snapshot ? cid : fallbackSegment!();
    if (!snapshot && failures-- > 0) return Future.error(StateError('offline'));
    return super.danmaku(target);
  }

  @override
  Future<List<BiliDanmakuItem>> danmakuSegment(int cid, int index) {
    calls.add('segment:$index');
    if (failures-- > 0) return Future.error(StateError('offline'));
    return pending.future;
  }
}

Room _room(String id) => Room.parse({
  'id': 'ABC',
  'generation': 1,
  'playback': {'fileId': id, 'selectionVersion': 1},
  'files': [
    {'id': 'film', 'title': '星空.S02E07.2160p.mkv'},
  ],
})!;
List<DanmakuEntry> _entries(String text) => DanmakuApi.parseComments([
  {'p': '1,1,16777215,a', 'm': text},
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = _room('film'),
      live = _room('remote:live://bilibili/99'),
      native = _room('remote:bili://BV1xx411c7mD/23/2');

  for (final initial in [true, false]) {
    testWidgets('分段暂时失败后退避重试，同段只应用一次，初始分段=$initial', (tester) async {
      final client = _Segmented(snapshot: !initial)..failures = 1;
      final positions = StreamController<Duration>.broadcast(sync: true);
      addTearDown(positions.close);
      var position = initial ? const Duration(minutes: 7) : Duration.zero;
      final shown = <String>[];
      final lane = VideoDanmaku(
        current: () => true,
        clear: shown.clear,
        apply: (rows) => shown.addAll(rows.map((e) => e.message)),
        message: (_) {},
        bili: () => client,
        live: (_) async => null,
        position: () => position,
        positions: positions.stream,
      );
      addTearDown(lane.stop);
      await lane.load(native);
      positions.add(position = const Duration(minutes: 7));
      await tester.pump();
      positions.add(position);
      client.pending.complete(await _Bili().danmaku(2));
      await tester.pump(const Duration(milliseconds: 999));
      expect(shown, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      positions.add(position);
      expect(shown, ['P2']);
      expect(
        client.calls.where((c) => c == 'segment:2'),
        hasLength(initial ? 1 : 2),
      );
    });
  }

  testWidgets('连续失败最多重试两次，换段重置预算，切集取消等待', (tester) async {
    final client = _Segmented(snapshot: true)..failures = 10;
    final positions = StreamController<Duration>.broadcast(sync: true);
    addTearDown(positions.close);
    var position = const Duration(minutes: 7);
    final lane = VideoDanmaku(
      current: () => true,
      clear: () {},
      apply: (_) {},
      message: (_) {},
      bili: () => client,
      live: (_) async => null,
      position: () => position,
      positions: positions.stream,
    );
    await lane.load(native);
    for (final seconds in [1, 2, 4, 8]) {
      await tester.pump(Duration(seconds: seconds));
      positions.add(position);
    }
    expect(client.calls.where((c) => c == 'segment:2'), hasLength(3));
    positions.add(position = const Duration(minutes: 13));
    await tester.pump();
    lane.stop();
    await tester.pump(const Duration(seconds: 5));
    expect(client.calls.where((c) => c == 'segment:3'), hasLength(1));
  });

  test('XML 有首段但缺第二段，跳转补齐空窗，退回首段沿用原快照', () async {
    final client = _Segmented(snapshot: true);
    final positions = StreamController<Duration>.broadcast(sync: true);
    addTearDown(positions.close);
    var position = Duration.zero;
    final shown = <String>[];
    final lane = VideoDanmaku(
      current: () => true,
      clear: shown.clear,
      apply: (rows) => shown.addAll(rows.map((e) => e.message)),
      message: (_) {},
      bili: () => client,
      live: (_) async => null,
      position: () => position,
      positions: positions.stream,
    );
    addTearDown(lane.stop);
    expect(await lane.load(native), isTrue);
    expect(shown, ['P23']);
    positions.add(position = const Duration(minutes: 8, seconds: 58));
    client.pending.complete(const [
      BiliDanmakuItem(timeSeconds: 538.5, text: '第二段', mode: 1, color: 1),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(shown, ['第二段']);
    positions.add(position = Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(shown, ['P23']);
    expect(client.calls, ['cid:23', 'segment:2']);
  });

  test('按当前时间请求分段，同段不重复，切集后迟到回包不落画布或成功日志', () async {
    final client = _Segmented();
    final positions = StreamController<Duration>.broadcast(sync: true);
    addTearDown(positions.close);
    final shown = <String>[];
    var position = const Duration(minutes: 8, seconds: 58);
    final lane = VideoDanmaku(
      current: () => true,
      clear: shown.clear,
      apply: (rows) => shown.addAll(rows.map((e) => e.message)),
      message: (_) {},
      bili: () => client,
      live: (_) async => null,
      position: () => position,
      positions: positions.stream,
    );
    expect(await lane.load(native), isTrue);
    expect(shown, ['P2']);
    positions.add(position);
    positions.add(position = const Duration(minutes: 12));
    positions.add(position);
    expect(client.calls, ['cid:2', 'segment:3']);
    expect(shown, isEmpty);
    lane.stop();
    VideoLog.instance.clear();
    client.pending.complete(await _Bili().danmaku(3));
    await Future<void>.delayed(Duration.zero);
    expect(shown, isEmpty);
    expect(VideoLog.instance.entries, isEmpty);
    expect(positions.hasListener, isFalse);
  });

  test('四平台只走直播通道，画布就绪后补送，切台关弹幕丢弃旧队列', () async {
    for (final platform in LivePlatform.values) {
      expect(
        laneFor(_room('remote:live://${platform.name}/123')),
        VideoLane.live,
      );
    }
    expect(laneFor(native), VideoLane.native);
    expect(laneFor(library), VideoLane.library);
    final shown = <String>[];
    var ready = false;
    final sockets = <_Live>[];
    final lane = VideoDanmaku(
      clear: shown.clear,
      current: () => true,
      canvasReady: () => ready,
      apply: (_) => fail('直播不能触发点播'),
      message: (e) => shown.add(e.text),
      bili: _Bili.new,
      live: (party) async {
        if (party.platform == LivePlatform.douyin) return null;
        sockets.add(_Live());
        return sockets.last;
      },
    );
    await lane.load(live);
    sockets.single.stream.add(const LiveDanmakuMessage('首条'));
    expect(shown, isEmpty);
    ready = true;
    lane.flushCanvas();
    sockets.single.stream.add(const LiveDanmakuMessage('后续'));
    expect(shown, ['首条', '后续']);
    ready = false;
    sockets.single.stream.add(const LiveDanmakuMessage('旧'));
    await lane.load(_room('remote:live://douyu/123'));
    expect(sockets.first.closed, isTrue);
    ready = true;
    lane.flushCanvas();
    expect(shown, isEmpty);
    sockets.last.stream.add(const LiveDanmakuMessage('斗鱼'));
    expect(shown, ['斗鱼']);
    await lane.load(_room('remote:live://huya/123'));
    expect(sockets[1].closed, isTrue);
    expect(shown, isEmpty);
    lane.stop();
    expect(sockets.last.closed, isTrue);
    expect(await lane.load(_room('remote:live://douyin/123')), isFalse);
    expect(
      VideoLog.instance.entries.last.message,
      '视频弹幕 · 暂不支持该平台直播弹幕(douyin)',
    );
    lane.stop();
  });

  test('清洗文件名与优先使用元数据，按真实分集匹配而非下标', () {
    expect(EpisodeQuery.fromFile(library.currentFile!).search, '星空 第2季 第7集');
    expect(
      EpisodeQuery.fromFile({'title': '星空 - 07.1080p.mkv'}).search,
      '星空 第7集',
    );
    final q = EpisodeQuery.fromFile({
      'title': 'abc.S01E02.mp4',
      'workTitle': '星空【4K】',
      'season': 3,
      'episode': '08',
    });
    expect(q.search, '星空 第3季 第8集');
    expect(
      q.match([
        DanmakuEpisode(episodeId: 1, episodeTitle: '第9集'),
        DanmakuEpisode(episodeId: 8, episodeTitle: '第08集 星空'),
      ])!.episodeId,
      8,
    );
    expect(
      q.match([DanmakuEpisode(episodeId: 10, episodeTitle: '预告')]),
      isNull,
    );
  });
  test('坏项、空字段、非法时间不会吞掉前后有效弹幕', () {
    final items = DanmakuApi.parseComments([
      {'m': '前', 'p': '1,1,16777215,a'},
      null,
      {},
      'bad',
      {'m': '缺少参数'},
      {'m': '', 'p': '1,1,1,a'},
      {'p': '2,1,1,a'},
      {'m': '错', 'p': 'NaN,1,1,a'},
      {'m': '缺少来源', 'p': '2,1,1'},
      {'m': '后', 'p': '3,4,0,b'},
    ]);
    expect(items.map((e) => e.message), ['前', '后']);
  });
  for (final configured in [false, true]) {
    test('缺凭据或鉴权失败仅回退一次，按分集 cid 读取 (配置=$configured)', () async {
      final client = _Bili();
      var attempts = 0;
      final shown = <String>[];
      final lane = VideoDanmaku(
        clear: shown.clear,
        current: () => true,
        apply: (entries) => shown.addAll(entries.map((e) => e.message)),
        message: (_) => fail('直播不应启动'),
        bili: () => client,
        live: (_) => throw StateError('live'),
        configured: configured,
        lookup: (q, c) async {
          attempts++;
          throw const NetworkException(
            type: NetworkExceptionType.badResponse,
            message: 'denied',
            statusCode: 403,
          );
        },
      );
      expect(await lane.load(library), isTrue);
      expect(attempts, configured ? 1 : 0);
      expect(client.calls, ['星空 第2季 第7集', 'cid:77']);
      expect(shown, ['P77']);
      lane.stop();
    });
  }
  test('片库→直播→原生→其他直播，取消请求、清屏、丢弃迟到结果和关闭连接', () async {
    final delayed = Completer<List<DanmakuEntry>>();
    final client = _Bili();
    final socket = _Live();
    bool enabled = true, cancelled = false;
    int requests = 0;
    final shown = <String>[];
    final lane = VideoDanmaku(
      clear: shown.clear,
      current: () => enabled,
      apply: (entries) => shown.addAll(entries.map((e) => e.message)),
      message: (e) => shown.add(e.text),
      bili: () => client,
      live: (source) async =>
          source.platform == LivePlatform.bilibili ? socket : null,
      configured: true,
      lookup: (q, c) async {
        requests++;
        unawaited(
          c.whenCancel.then((_) {
            cancelled = true;
          }),
        );
        return delayed.future;
      },
    );
    final pending = lane.load(library);
    expect(await lane.load(live), isTrue);
    expect(cancelled, isTrue);
    socket.stream.add(const LiveDanmakuMessage('直播'));
    delayed.complete(_entries('旧片库'));
    expect(await pending, isFalse);
    expect(shown, ['直播']);
    expect(await lane.load(native), isTrue);
    expect(socket.closed, isTrue);
    expect(shown, ['P23']);
    expect(client.calls, ['cid:23']);
    expect(await lane.load(_room('remote:live://huya/123')), isFalse);
    expect(shown, isEmpty);
    expect(requests, 1);
    enabled = false;
    await lane.load(native);
    expect(shown, isEmpty);
    expect(client.calls, ['cid:23', 'close']);
    lane.stop();
  });
  test('手动选集锁定覆盖延迟自动结果，重开保留，切源解锁', () async {
    final delayed = Completer<List<DanmakuEntry>>();
    final shown = <String>[];
    int automatic = 0;
    final lane = VideoDanmaku(
      clear: shown.clear,
      current: () => true,
      apply: (entries) => shown.addAll(entries.map((e) => e.message)),
      message: (_) {},
      bili: _Bili.new,
      live: (_) async => null,
      configured: true,
      lookup: (q, c) async {
        automatic++;
        return delayed.future;
      },
      fetchManual: (id, c) async => _entries('manual$id'),
    );
    final pending = lane.load(library);
    expect(await lane.load(library, manual: 42), isTrue);
    delayed.complete(_entries('auto'));
    await pending;
    await lane.load(library);
    expect(shown, ['manual42']);
    expect(automatic, 1);
    await lane.load(native);
    await lane.load(library);
    expect(shown, ['auto']);
    expect(automatic, 2);
    lane.stop();
  });
}

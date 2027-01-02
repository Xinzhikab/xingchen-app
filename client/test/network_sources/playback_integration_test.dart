import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_playback_session.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';
import 'package:xingchen/party_source.dart';
import 'package:xingchen/playback.dart' show playParty;
import 'package:xingchen/room.dart';

import 'ui_test_support.dart';

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Downloads extends Fake implements IDownloadManager {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final registry = NetworkPlaybackRegistry.instance;
  late NetworkTestAuth auth;
  late NetworkPlaybackSession session;
  late int parsed;
  late NetworkSourceResolver resolver;
  NetworkPlaybackSession? lookup(Room room) => registry.lookup(
    scope: auth.cacheScope(room),
    roomId: room.id,
    roomGeneration: room.data['generation'],
    descriptor: room.party?.descriptor,
  );
  setUp(() async {
    registry.clear();
    auth = NetworkTestAuth();
    final source = PartySource.network(
      url: 'https://media.example/first.mp4',
      title: '合成影片 · 第一集',
    );
    await playParty(auth, auth.room.value!, source);
    final room = auth.room.value!;
    session = NetworkPlaybackSession(
      scope: auth.cacheScope(room)!,
      roomId: room.id,
      roomGeneration: room.data['generation'],
      descriptor: source.descriptor,
      plugin: uiRule('合成源'),
      title: '合成影片',
      detailUrl: 'https://rules.example/detail',
      roads: [
        Road(
          name: '线路一',
          data: ['/1', '/2', '/3'],
          identifier: ['第一集', '第二集', '第三集'],
        ),
        Road(
          name: '线路二',
          data: ['/other1', '/other2'],
          identifier: ['备用第一集', '备用第二集'],
        ),
      ],
      roadIndex: 0,
      episodeIndex: 0,
    );
    registry.record(session);
    auth.requests.clear();
    parsed = 0;
    resolver = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) async {
        parsed++;
        return VideoSource(
          url: 'https://media.example/${Uri.parse(url).pathSegments.last}.mp4',
          offset: 0,
          type: VideoSourceType.online,
        );
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (_) async => null,
        );
  });
  tearDown(registry.clear);

  test('网络片源读取全线路与高亮，下一集同步确认并连续切集换线', () async {
    final first = auth.room.value!;
    final link = RoomInterface(
      auth,
      first,
      const [],
      networkResolver: resolver,
    );
    addTearDown(link.dispose);
    final list = (await link.loadVideoEpisodes())!;
    final page = VideoPageController(_History(), _Repo(), _Downloads())
      ..roomLink = link;
    addTearDown(page.dispose);
    page.roomOpen = (episode, road) =>
        link.selectVideoEpisode(episode, road, playParty);
    page.replaceRoomEpisodeList(
      list.roads,
      current: VideoEpisodeSelection(
        episode: list.position.episode,
        road: list.position.road,
      ),
    );
    expect(page.roadList.map((r) => r.name), ['线路一', '线路二']);
    expect(
      page.selectedEpisode,
      const VideoEpisodeSelection(episode: 1, road: 0),
    );
    final next = page.adjacentEpisode(page.selectedEpisode, forward: true)!;
    expect(next, const VideoEpisodeSelection(episode: 2, road: 0));
    expect(
      page.adjacentEpisode(
        const VideoEpisodeSelection(episode: 3, road: 0),
        forward: true,
      ),
      isNull,
    );
    await page.roomOpen!(next.episode, next.road);
    expect(parsed, 1);
    expect(auth.requests.single['event'], 'play-remote');
    final second = auth.room.value!;
    expect(lookup(second)!.episodeIndex, 1);
    expect(second.party!.title, contains('第二集'));
    final nextLink = RoomInterface(
      auth,
      second,
      const [],
      networkResolver: resolver,
    );
    addTearDown(nextLink.dispose);
    expect(nextLink.currentEpisode, (road: 0, episode: 2));
    await nextLink.selectVideoEpisode(2, 1, playParty);
    final third = auth.room.value!;
    expect(lookup(third)!.roadIndex, 1);
    expect(lookup(third)!.episodeIndex, 1);
    expect(auth.requests, hasLength(2));
    // Only the public playback payload is broadcast, never plugin/roads.
    expect(auth.requests.last.keys, isNot(contains('roads')));
    expect(auth.requests.last.keys, isNot(contains('plugin')));
  });

  for (final member in [true, false]) {
    test('成员=$member 或无本机上下文安全单集回退且不解析', () async {
      auth.control = !member;
      if (!member) registry.clear();
      final link = RoomInterface(
        auth,
        auth.room.value!,
        const [],
        networkResolver: resolver,
      );
      addTearDown(link.dispose);
      final list = (await link.loadVideoEpisodes())!;
      expect(list.roads, hasLength(1));
      expect(list.roads.single.data, hasLength(1));
      expect(list.position, (road: 0, episode: 1));
      await expectLater(
        link.selectVideoEpisode(2, 0, playParty),
        throwsStateError,
      );
      expect(parsed, 0);
      expect(auth.requests, isEmpty);
    });
  }

  for (final mutation in [
    'dispose',
    'room',
    'generation',
    'account',
    'selection',
    'permission',
    'recovering',
  ]) {
    test('解析中 $mutation 取消或丢弃迟到结果，不广播不写入', () async {
      final pending = Completer<VideoSource>();
      RuleCancelToken? token;
      final delayed = NetworkSourceResolver(
        streamResolver: (_, url, {required timeout, cancelToken}) {
          token = cancelToken;
          return pending.future;
        },
      );
      final old = auth.room.value!;
      final link = RoomInterface(auth, old, const [], networkResolver: delayed);
      addTearDown(link.dispose);
      final operation = link.selectVideoEpisode(2, 0, playParty);
      final finished = operation.then((_) {}, onError: (Object _) {});
      await Future<void>.delayed(Duration.zero);
      expect(token, isNotNull);
      switch (mutation) {
        case 'dispose':
          link.dispose();
        case 'room':
          auth.room.value = Room.parse({...old.data, 'id': 'OTHER'});
        case 'generation':
          auth.room.value = Room.parse({...old.data, 'generation': 2});
        case 'account':
          auth.account = 'account-b';
        case 'selection':
          auth.room.value = Room.parse({
            ...old.data,
            'playback': {
              ...old.playback,
              'selectionVersion': old.selection + 1,
            },
          });
        case 'permission':
          auth.control = false;
        case 'recovering':
          auth.recovering.value = true;
      }
      pending.complete(
        const VideoSource(
          url: 'https://media.example/late.mp4',
          offset: 0,
          type: VideoSourceType.online,
        ),
      );
      await finished;
      expect(auth.requests, isEmpty);
      expect(
        lookup(auth.room.value!),
        isNot(
          isA<NetworkPlaybackSession>().having(
            (s) => s.episodeIndex,
            'index',
            1,
          ),
        ),
      );
    });
  }

  test('并发切集只解析一次，失败或未确认不推进上下文', () async {
    final pending = Completer<VideoSource>();
    var count = 0;
    final delayed = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) {
        count++;
        return pending.future;
      },
    );
    final room = auth.room.value!;
    final link = RoomInterface(auth, room, const [], networkResolver: delayed);
    addTearDown(link.dispose);
    final first = link.selectVideoEpisode(2, 0, (_, _, _) async {});
    await link.selectVideoEpisode(3, 0, playParty);
    pending.complete(
      const VideoSource(
        url: 'https://media.example/next.mp4',
        offset: 0,
        type: VideoSourceType.online,
      ),
    );
    await first;
    expect(count, 1);
    expect(lookup(room), same(session));
    expect(auth.requests, isEmpty);
    await expectLater(
      link.selectVideoEpisode(99, 0, playParty),
      throwsRangeError,
    );
    expect(lookup(room), same(session));
  });

  test('房间确认先于 ACK，旧播放器销毁前记录，新播放器保留多线路', () async {
    final ack = Completer<void>();
    final confirmed = Completer<void>();
    final link = RoomInterface(
      auth,
      auth.room.value!,
      const [],
      networkResolver: resolver,
    );
    addTearDown(link.dispose);
    final operation = link.selectVideoEpisode(2, 0, (auth, room, source) async {
      await playParty(auth, room, source);
      confirmed.complete();
      await ack.future;
    });
    await confirmed.future;
    link.dispose();
    final nextLink = RoomInterface(
      auth,
      auth.room.value!,
      const [],
      networkResolver: resolver,
    );
    addTearDown(nextLink.dispose);
    final list = (await nextLink.loadVideoEpisodes())!;
    expect(list.roads.length, 2);
    expect(list.position, (road: 0, episode: 2));
    ack.complete();
    await operation;
    expect(lookup(auth.room.value!)!.episodeIndex, 1);
  });
}

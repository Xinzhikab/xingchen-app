import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_playback_session.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';

const _descriptor = 'net://0123456789abcdef';

Plugin _plugin() => Plugin.fromJson({
  'name': '合成规则',
  'baseURL': 'https://rules.example',
  'referer': 'https://rules.example/play?private=synthetic',
  'userAgent': 'Synthetic-UA',
  'searchApiConfig': {
    'request': {
      'headers': {'X-Synthetic': 'retained-in-memory'},
    },
  },
});

List<Road> _roads() => [
  Road(
    name: '线路一',
    data: ['/play/1', '/play/2', '/play/3'],
    identifier: ['第一集', '第二集', '第三集'],
  ),
  Road(name: '线路二', data: ['/backup/1', '/backup/2'], identifier: ['备用一']),
];

NetworkPlaybackSession _session({
  Object scope = 'account-a',
  String roomId = 'room-a',
  Object? roomGeneration = 1,
  String descriptor = _descriptor,
  Plugin? plugin,
  String title = '合成番剧',
  List<Road>? roads,
  int roadIndex = 0,
  int episodeIndex = 0,
}) => NetworkPlaybackSession(
  scope: scope,
  roomId: roomId,
  roomGeneration: roomGeneration,
  descriptor: descriptor,
  plugin: plugin ?? _plugin(),
  title: title,
  detailUrl: 'https://rules.example/detail/series',
  roads: roads ?? _roads(),
  roadIndex: roadIndex,
  episodeIndex: episodeIndex,
);

NetworkPlaybackSession? _lookup(
  NetworkPlaybackRegistry registry, {
  Object? scope = 'account-a',
  String roomId = 'room-a',
  Object? roomGeneration = 1,
  String? descriptor = _descriptor,
}) => registry.lookup(
  scope: scope,
  roomId: roomId,
  roomGeneration: roomGeneration,
  descriptor: descriptor,
);

NetworkResolvedStream _stream({
  String url = 'https://media.example/episode-2.m3u8#fragment',
  Map<String, String>? headers,
}) => NetworkResolvedStream(
  url: url,
  headers:
      headers ??
      {
        'rEfErEr': 'https://rules.example/play?private=synthetic#fragment',
        'Cookie': 'synthetic-only',
        'Authorization': 'synthetic-only',
      },
  title: '合成番剧',
  episodeName: '第二集',
  ruleName: '合成规则',
  detailUrl: 'https://rules.example/detail/series',
  roadIndex: 0,
  episodeIndex: 1,
  roadName: '线路一',
);

class _MockResolver extends Fake implements NetworkSourceResolver {
  _MockResolver({this.work});

  final Future<NetworkResolvedStream> Function()? work;
  int calls = 0;
  Plugin? receivedPlugin;
  Map<String, Object?>? request;

  @override
  Future<NetworkResolvedStream> resolveStream(
    Plugin plugin, {
    required String title,
    required String detailUrl,
    required int roadIndex,
    required String roadName,
    required int episodeIndex,
    required String episodeName,
    required String episodeUrl,
    Duration timeout = const Duration(seconds: 20),
    RuleCancelToken? cancelToken,
  }) {
    calls++;
    receivedPlugin = plugin;
    request = {
      'title': title,
      'detailUrl': detailUrl,
      'roadIndex': roadIndex,
      'roadName': roadName,
      'episodeIndex': episodeIndex,
      'episodeName': episodeName,
      'episodeUrl': episodeUrl,
      'cancelToken': cancelToken,
    };
    return work?.call() ?? Future.value(_stream());
  }
}

void main() {
  late NetworkPlaybackRegistry registry;
  setUp(() => registry = NetworkPlaybackRegistry());

  group('selection isolation', () {
    test('record and lookup require the exact four-part context', () {
      final session = _session();
      expect(_lookup(registry), isNull);
      registry.record(session);
      expect(_lookup(registry), same(session));
      expect(_lookup(registry, scope: 'account-b'), isNull);
      expect(_lookup(registry, scope: null), isNull);
      expect(_lookup(registry, roomId: 'room-b'), isNull);
      expect(_lookup(registry, roomGeneration: 2), isNull);
      expect(_lookup(registry, roomGeneration: '1'), isNull);
      expect(_lookup(registry, roomGeneration: null), isNull);
      // cacheScope is a value key, not an object identity key.
      expect(
        _lookup(registry, scope: String.fromCharCodes('account-a'.codeUnits)),
        same(session),
      );
    });

    for (final descriptor in <String?>[
      null,
      '',
      'net://fedcba9876543210',
      'bili://synthetic',
      'live://bilibili/1',
      '/quark/series/1',
    ]) {
      test('different or non-network descriptor is a miss: $descriptor', () {
        registry.record(_session());
        expect(_lookup(registry, descriptor: descriptor), isNull);
      });
    }

    test(
      'matches supports null generation without treating it as wildcard',
      () {
        final session = _session(roomGeneration: null);
        registry.record(session);
        expect(_lookup(registry, roomGeneration: null), same(session));
        expect(_lookup(registry), isNull);
        expect(
          session.matches(
            scope: 'account-a',
            roomId: 'room-a',
            roomGeneration: null,
            descriptor: _descriptor,
          ),
          isTrue,
        );
      },
    );

    test('record replaces the previous context; instances are independent', () {
      registry.record(_session());
      final second = _session(roomId: 'room-b');
      registry.record(second);
      expect(_lookup(registry), isNull);
      expect(_lookup(registry, roomId: 'room-b'), same(second));
      expect(_lookup(NetworkPlaybackRegistry()), isNull);
      registry.clear();
      expect(_lookup(registry, roomId: 'room-b'), isNull);
    });

    test('clearForScope only clears the matching account', () {
      final session = _session();
      registry.record(session);
      registry.clearForScope(null);
      registry.clearForScope('account-b');
      expect(_lookup(registry), same(session));
      registry.clearForScope('account-a');
      expect(_lookup(registry), isNull);
    });

    test('singleton is stable and separate from test registries', () {
      final singleton = NetworkPlaybackRegistry.instance;
      addTearDown(singleton.clear);
      singleton.record(_session());
      expect(NetworkPlaybackRegistry.instance, same(singleton));
      expect(_lookup(singleton), isNotNull);
      expect(_lookup(registry), isNull);
    });

    test('rejects non-network and malformed snapshot descriptors', () {
      for (final descriptor in ['bili://synthetic', '', 'net://invalid']) {
        expect(() => _session(descriptor: descriptor), throwsFormatException);
      }
    });
  });

  group('immutable snapshot and positions', () {
    test('defensive copies isolate mutable plugin and road objects', () {
      final plugin = _plugin();
      final roads = _roads();
      final session = _session(plugin: plugin, roads: roads);
      plugin.name = 'changed';
      plugin.searchApiConfig.request.headers['X-Synthetic'] = 'changed';
      roads.first.name = 'changed';
      roads.first.data[0] = '/changed';
      roads.first.identifier.clear();
      roads.clear();
      expect(session.plugin.name, '合成规则');
      expect(
        session.plugin.searchApiConfig.request.headers['X-Synthetic'],
        'retained-in-memory',
      );
      expect(session.roads.first.name, '线路一');
      expect(session.episodeUrlAt(0, 0), '/play/1');
      expect(session.episodeNameAt(0, 0), '第一集');
      session.plugin.baseUrl = 'https://changed.example';
      session.roads.first.data = ['/changed'];
      session.roads.first.name = 'changed';
      expect(session.plugin.baseUrl, 'https://rules.example');
      expect(session.roads.first.name, '线路一');
      expect(session.episodeUrlAt(0, 0), '/play/1');
      expect(() => session.roads.clear(), throwsUnsupportedError);
      expect(() => session.roads.first.data.add('/x'), throwsUnsupportedError);
      expect(
        () => session.roads.first.identifier.add('x'),
        throwsUnsupportedError,
      );
    });

    test('next episode increments on the same road only', () {
      expect(_session().nextEpisode(), (road: 0, episode: 1));
      expect(_session(episodeIndex: 1).nextEpisode(), (road: 0, episode: 2));
      expect(_session(roadIndex: 1).nextEpisode(), (road: 1, episode: 1));
      expect(_session(episodeIndex: 2).nextEpisode(), isNull);
      expect(_session(roadIndex: 1, episodeIndex: 1).nextEpisode(), isNull);
    });

    test('invalid positions and empty roads are safe', () {
      for (final position in [
        (road: -1, episode: 0),
        (road: 2, episode: 0),
        (road: 0, episode: -1),
        (road: 0, episode: 3),
      ]) {
        final session = _session(
          roadIndex: position.road,
          episodeIndex: position.episode,
        );
        expect(session.nextEpisode(), isNull);
        expect(session.episodeUrlAt(position.road, position.episode), isNull);
        expect(session.episodeNameAt(position.road, position.episode), '');
      }
      expect(_session(roads: []).nextEpisode(), isNull);
      expect(
        _session(
          roads: [Road(name: '', data: [], identifier: [])],
        ).nextEpisode(),
        isNull,
      );
    });

    test('missing labels fall back; blank URLs cannot advance', () {
      expect(_session().episodeNameAt(1, 1), '第 2 集');
      final session = _session(
        roads: [
          Road(name: '', data: [' /play/1 ', '  '], identifier: [' ']),
        ],
      );
      expect(session.episodeNameAt(0, 0), '第 1 集');
      expect(session.episodeUrlAt(0, 0), '/play/1');
      expect(session.episodeUrlAt(0, 1), isNull);
      expect(session.nextEpisode(), isNull);
    });
  });

  group('resolve selection', () {
    test(
      'passes exact context and returns a safe source plus next snapshot',
      () async {
        final session = _session();
        registry.record(session);
        final resolver = _MockResolver();
        final cancel = RuleCancelToken();
        final result = await registry.resolveEpisodeWithSession(
          session,
          roadIndex: 0,
          episodeIndex: 1,
          resolver: resolver,
          cancelToken: cancel,
        );
        expect(resolver.calls, 1);
        expect(resolver.receivedPlugin!.name, '合成规则');
        expect(resolver.request, {
          'title': '合成番剧',
          'detailUrl': session.detailUrl,
          'roadIndex': 0,
          'roadName': '线路一',
          'episodeIndex': 1,
          'episodeName': '第二集',
          'episodeUrl': '/play/2',
          'cancelToken': cancel,
        });
        final source = result.source;
        expect(source.isNetwork, isTrue);
        expect(source.title, '合成番剧 · 第二集');
        expect(source.networkUrl, 'https://media.example/episode-2.m3u8');
        expect(source.networkReferer, 'https://rules.example/play');
        expect(source.descriptor, matches(r'^net://[0-9a-f]{16}$'));
        expect(source.fields.keys.toSet(), {
          'quarkPath',
          'url',
          'referer',
          'name',
          'isLive',
        });
        final next = result.session;
        expect(next, isNot(same(session)));
        expect(next.scope, session.scope);
        expect(next.roomId, session.roomId);
        expect(next.roomGeneration, session.roomGeneration);
        expect(next.title, session.title);
        expect(next.detailUrl, session.detailUrl);
        expect(next.plugin.toJson(), session.plugin.toJson());
        expect(next.episodeUrlAt(0, 2), '/play/3');
        expect(next.roadIndex, 0);
        expect(next.episodeIndex, 1);
        expect(next.descriptor, source.descriptor);
        expect(_lookup(registry), same(session));
        expect(session.episodeIndex, 0);
        registry.record(next);
        expect(_lookup(registry), isNull);
        expect(_lookup(registry, descriptor: source.descriptor), same(next));
      },
    );

    test(
      'PartySource API also switches roads and supplies fallback labels',
      () async {
        final resolver = _MockResolver();
        final source = await registry.resolveEpisode(
          _session(),
          roadIndex: 1,
          episodeIndex: 1,
          resolver: resolver,
        );
        expect(source.isNetwork, isTrue);
        expect(source.title, '合成番剧 · 第 2 集');
        expect(resolver.request!['roadName'], '线路二');
        expect(resolver.request!['episodeUrl'], '/backup/2');
        expect(resolver.request!['roadIndex'], 1);
        expect(resolver.request!['episodeIndex'], 1);
        expect(_lookup(registry), isNull);
      },
    );

    test(
      'real resolver with injected stream performs no network requests',
      () async {
        final cancel = RuleCancelToken();
        final resolver = NetworkSourceResolver(
          streamResolver: (plugin, url, {required timeout, cancelToken}) async {
            expect(url, 'https://rules.example/play/2');
            expect(cancelToken, same(cancel));
            return const VideoSource(
              url: 'https://media.example/injected.m3u8',
              offset: 0,
              type: VideoSourceType.online,
            );
          },
        );
        final source = await registry.resolveEpisode(
          _session(),
          roadIndex: 0,
          episodeIndex: 1,
          resolver: resolver,
          cancelToken: cancel,
        );
        expect(source.networkUrl, 'https://media.example/injected.m3u8');
        expect(source.networkReferer, 'https://rules.example/play');
      },
    );

    test('rejects invalid indices before calling resolver', () async {
      final resolver = _MockResolver();
      for (final position in [
        (road: -1, episode: 0),
        (road: 2, episode: 0),
        (road: 0, episode: -1),
        (road: 0, episode: 3),
      ]) {
        await expectLater(
          registry.resolveEpisode(
            _session(),
            roadIndex: position.road,
            episodeIndex: position.episode,
            resolver: resolver,
          ),
          throwsRangeError,
        );
      }
      expect(resolver.calls, 0);
    });

    test('rejects empty episode URL before calling resolver', () async {
      final resolver = _MockResolver();
      await expectLater(
        registry.resolveEpisode(
          _session(
            roads: [
              Road(name: '', data: [' '], identifier: []),
            ],
          ),
          roadIndex: 0,
          episodeIndex: 0,
          resolver: resolver,
        ),
        throwsFormatException,
      );
      expect(resolver.calls, 0);
    });

    for (final url in [
      '',
      'not-a-url',
      'file:///synthetic.mp4',
      'https://synthetic:synthetic@media.example/a',
      'http://127.0.0.1/a',
      'http://192.168.1.1/a',
    ]) {
      test('rejects unsafe resolved URL: $url', () async {
        final session = _session();
        registry.record(session);
        await expectLater(
          registry.resolveEpisode(
            session,
            roadIndex: 0,
            episodeIndex: 1,
            resolver: _MockResolver(work: () async => _stream(url: url)),
          ),
          throwsFormatException,
        );
        expect(_lookup(registry), same(session));
      });
    }

    test('rejects unsafe titles and episode labels', () async {
      for (final session in [
        _session(title: 'https://private.example/synthetic'),
        _session(title: 'Cookie=synthetic'),
        _session(
          roads: [
            Road(name: '', data: ['/play/1'], identifier: ['Bearer synthetic']),
          ],
        ),
      ]) {
        await expectLater(
          registry.resolveEpisode(
            session,
            roadIndex: 0,
            episodeIndex: 0,
            resolver: _MockResolver(),
          ),
          throwsFormatException,
        );
      }
    });

    test('invalid optional referer is dropped', () async {
      final source = await registry.resolveEpisode(
        _session(),
        roadIndex: 0,
        episodeIndex: 1,
        resolver: _MockResolver(
          work: () async =>
              _stream(headers: {'Referer': 'http://localhost/private'}),
        ),
      );
      expect(source.networkReferer, isNull);
      expect(source.fields.containsKey('referer'), isFalse);
    });

    test('pre-cancelled token prevents resolver invocation', () async {
      final cancel = RuleCancelToken()..cancel('synthetic');
      final resolver = _MockResolver();
      await expectLater(
        registry.resolveEpisode(
          _session(),
          roadIndex: 0,
          episodeIndex: 1,
          resolver: resolver,
          cancelToken: cancel,
        ),
        throwsA(same(cancel.cancelError)),
      );
      expect(resolver.calls, 0);
    });

    test(
      'in-flight cancellation wins even if a mock ignores the token',
      () async {
        final work = Completer<NetworkResolvedStream>();
        final cancel = RuleCancelToken();
        final session = _session();
        registry.record(session);
        final pending = registry.resolveEpisode(
          session,
          roadIndex: 0,
          episodeIndex: 1,
          resolver: _MockResolver(work: () => work.future),
          cancelToken: cancel,
        );
        final checked = expectLater(
          pending,
          throwsA(predicate((error) => identical(error, cancel.cancelError))),
        );
        cancel.cancel('synthetic');
        await checked;
        work.completeError(StateError('synthetic late failure'));
        await Future<void>.delayed(Duration.zero);
        expect(_lookup(registry), same(session));
      },
    );

    test('cancellation at stream completion suppresses the result', () async {
      final cancel = RuleCancelToken();
      await expectLater(
        registry.resolveEpisode(
          _session(),
          roadIndex: 0,
          episodeIndex: 1,
          resolver: _MockResolver(
            work: () async {
              cancel.cancel('synthetic');
              return _stream();
            },
          ),
          cancelToken: cancel,
        ),
        throwsA(predicate((error) => identical(error, cancel.cancelError))),
      );
    });

    test('clearing while resolving cannot repopulate the registry', () async {
      final work = Completer<NetworkResolvedStream>();
      registry.record(_session());
      final pending = registry.resolveEpisodeWithSession(
        _session(),
        roadIndex: 0,
        episodeIndex: 1,
        resolver: _MockResolver(work: () => work.future),
      );
      registry.clearForScope('account-a');
      work.complete(_stream());
      final result = await pending;
      expect(result.source.isNetwork, isTrue);
      expect(_lookup(registry, descriptor: result.source.descriptor), isNull);
    });
  });
}

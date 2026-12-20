import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_source_playback.dart';

void main() {
  test('同集择优直接使用匹配授权，其他版本仍重新请求', () async {
    final clock = DateTime(2026);
    final requested = <String>[];
    final grant = <String, dynamic>{
      'success': true,
      'resourceId': 'a',
      'mode': 'authorized-direct',
      'url': 'https://synthetic.invalid/grant',
      'expiresAt': clock.add(const Duration(minutes: 2)).millisecondsSinceEpoch,
    };
    final player = PlayerSourcePlayback(
      now: () => clock,
      resolve: (id) async {
        requested.add(id);
        return {'success': false};
      },
      open: (_, _, _, _) async => true,
      stop: () {},
      invalidate: () {},
    );
    addTearDown(player.dispose);
    Future<void> sync(String id) => player.sync(
      scope: 'A',
      mediaId: id,
      selectionVersion: 1,
      enabled: true,
      isLive: false,
      resolvedVersion: grant,
    );
    await sync('a');
    expect(player.ready, true);
    expect(requested, isEmpty);
    await sync('b');
    expect(requested, ['b']);
    expect(player.ready, false);
  });
  test('reuse matches source identity, never legacy or another media', () {
    expect(
      canReuseSourcePlayer('source-v2:file:1', 'source-v2:file:2'),
      isTrue,
    );
    expect(canReuseSourcePlayer('source-v2:a:1', 'source-v2:b:2'), isFalse);
    expect(canReuseSourcePlayer('remote:file:1', 'remote:file:2'), isFalse);
  });
  test('same-media reuse still resolves every version; rejected grant stops retained instance', () async {
    var requests = 0;
    var opens = 0;
    var suspended = 0;
    var stopped = 0;
    final clock = DateTime(2026);
    final pending = Completer<Map<String, dynamic>>();
    final player = PlayerSourcePlayback(
      now: () => clock,
      resolve: (_) async {
        requests++;
        if (requests == 2) return pending.future;
        return {
          'success': true,
          'mode': 'authorized-direct',
          'url': 'https://synthetic.invalid/grant',
          'expiresAt': clock
              .add(const Duration(seconds: 120))
              .millisecondsSinceEpoch,
        };
      },
      open: (_, _, _, _) async {
        opens++;
        return true;
      },
      stop: () => stopped++,
      suspend: () => suspended++,
      invalidate: () {},
    );
    Future<void> sync(int version) => player.sync(
      scope: 'room-a',
      mediaId: 'file',
      selectionVersion: version,
      enabled: true,
      isLive: false,
    );
    await sync(1);
    final next = sync(2);
    await Future<void>.delayed(Duration.zero);
    expect(requests, 2);
    expect(suspended, 1);
    expect(opens, 1);
    pending.complete({'success': false});
    await next;
    expect(stopped, 1);
    expect(opens, 1);
    player.dispose();
  });
  late DateTime clock;
  late List<Completer<Map<String, dynamic>>> requests;
  late List<(bool, double)> opens;
  late PlayerSourcePlayback player;
  late int stops;
  late int invalidations;
  Map<String, dynamic> authorization({int? expires}) => {
    'success': true,
    'mode': 'authorized-direct',
    'url': 'https://synthetic.invalid/private-signature',
    'expiresAt':
        expires ??
        clock.add(const Duration(seconds: 120)).millisecondsSinceEpoch,
  };
  Future<void> sync({
    String id = 'synthetic-media',
    int version = 1,
    bool enabled = true,
    bool recover = false,
    bool retry = false,
    bool live = false,
    double position = 0,
    String scope = 'room-a:7',
  }) => player.sync(
    scope: scope,
    mediaId: id,
    selectionVersion: version,
    enabled: enabled,
    isLive: live,
    recover: recover,
    retry: retry,
    position: position,
  );
  setUp(() {
    clock = DateTime(2026, 12, 18);
    requests = [];
    opens = [];
    stops = 0;
    invalidations = 0;
    player = PlayerSourcePlayback(
      now: () => clock,
      resolve: (_) {
        final request = Completer<Map<String, dynamic>>();
        requests.add(request);
        return request.future;
      },
      open: (_, live, position, current) async {
        if (!current()) return false;
        opens.add((live, position));
        return true;
      },
      stop: () => stops++,
      invalidate: () => invalidations++,
    );
  });
  tearDown(() => player.dispose());

  test(
    'burst errors renew once, then try a sibling or wait for explicit retry',
    () async {
      final start = sync();
      requests.last.complete(authorization());
      await start;
      expect(player.recovery(), PlaybackRecovery.renew);
      expect(player.recovery(), PlaybackRecovery.fallback);
      player.failPlayback();
      expect(player.ready, isFalse);
      expect(player.failed, isTrue);
      expect(stops, 1);
      clock = clock.add(const Duration(minutes: 1));
      await sync();
      expect(requests, hasLength(1));
      final retry = sync(retry: true);
      requests.last.complete(authorization());
      await retry;
      expect(player.recovery(), PlaybackRecovery.renew);
      final next = sync(scope: 'room-b:8');
      requests.last.complete(authorization());
      await next;
      expect(player.recovery(), PlaybackRecovery.renew);
    },
  );

  test(
    'sustained playback rearms recovery, duplicate renewal shares work',
    () async {
      final start = sync();
      requests.last.complete(authorization());
      await start;
      expect(player.recovery(), PlaybackRecovery.renew);
      final first = sync(recover: true, position: 74, retry: true);
      await sync(recover: true, position: 74, retry: true);
      expect(requests, hasLength(2));
      requests.last.complete(authorization());
      await first;
      expect(opens.last, (false, 74.0));
      expect(player.recovery(), PlaybackRecovery.fallback);
      player.noteProgress();
      player.interrupted();
      clock = clock.add(const Duration(minutes: 2));
      player.noteProgress();
      expect(player.recovery(), PlaybackRecovery.fallback);
      clock = clock.add(const Duration(seconds: 31));
      player.noteProgress();
      expect(player.recovery(), PlaybackRecovery.renew);
    },
  );

  test('revocation during recovery stops playback and suppresses automatic retries', () async {
    final start = sync();
    requests.last.complete(authorization());
    await start;
    final recover = sync(recover: true);
    requests.last.complete({'success': false, 'code': 'FORBIDDEN'});
    await recover;
    expect(stops, 1);
    expect(player.canFallback, isFalse);
    expect(player.expiresAt, isNull);
    clock = clock.add(const Duration(seconds: 7));
    await sync();
    expect(requests, hasLength(2));
  });

  test('clearing or capability revocation retires a delayed resolve', () async {
    for (final clear in [true, false]) {
      final pending = sync();
      final request = requests.last;
      await sync(id: clear ? '' : 'synthetic-media', enabled: clear);
      request.complete(authorization());
      await pending;
    }
    expect(opens, isEmpty);
    expect(stops, 2);
    expect(invalidations, greaterThanOrEqualTo(4));
  });

  test('same media selected again has a new selectionVersion and rejects old result', () async {
    final first = sync();
    final second = sync(version: 2);
    requests[1].complete(authorization());
    await second;
    requests[0].complete(authorization());
    await first;
    expect(opens.length, 1);
    final again = sync(version: 3);
    requests.last.complete(authorization());
    await again;
    expect(opens.length, 2);
  });

  test('网盘未配置播放时不误报平台同步，点重试可重新授权', () async {
    final first = sync();
    requests.single.complete({
      'success': false,
      'code': 'OPENLIST_SIGNING_NOT_CONFIGURED',
    });
    await first;
    expect(player.status, contains('网盘'));
    expect(player.status, isNot(contains('平台 App')));
    expect(opens, isEmpty);
    final retry = sync(retry: true);
    requests.last.complete(authorization());
    await retry;
    expect(player.ready, isTrue);
    expect(player.status, isEmpty);
  });

  test('failed authorization is throttled, user can retry, and cooldown permits retry', () async {
    final first = sync();
    requests.last.complete({'success': false});
    await first;
    for (var i = 0; i < 20; i++) {
      await sync();
    }
    expect(requests.length, 1);
    final explicit = sync(retry: true);
    requests.last.complete({'success': false});
    await explicit;
    expect(requests.length, 2);
    clock = clock.add(const Duration(seconds: 5));
    final delayed = sync();
    requests.last.complete(authorization());
    await delayed;
    expect(opens.length, 1);
    expect(player.status, isEmpty);
  });

  test('long playback survives link expiry; failure or seeking reauthorizes at current position', () async {
    final start = sync();
    requests.last.complete(authorization());
    await start;
    clock = clock.add(const Duration(hours: 2));
    for (var i = 0; i < 20; i++) {
      await sync(position: 7200);
    }
    expect(requests.length, 1);
    expect(opens.length, 1);
    final recover = sync(recover: true, position: 7200);
    requests.last.complete(authorization());
    await recover;
    expect(opens.last, (false, 7200.0));
    final seek = sync(recover: true, position: 180);
    requests.last.complete(authorization());
    await seek;
    expect(opens.last, (false, 180.0));
  });

  test('expired or excessive grants fail; live reconnect never seeks; clear stops playback', () async {
    final expired = sync();
    requests.last.complete(
      authorization(expires: clock.millisecondsSinceEpoch),
    );
    await expired;
    expect(opens, isEmpty);
    final excessive = sync(retry: true);
    requests.last.complete(
      authorization(expires: clock.millisecondsSinceEpoch + 120001),
    );
    await excessive;
    expect(opens, isEmpty);
    final live = sync(retry: true, live: true, position: 900);
    requests.last.complete(authorization());
    await live;
    expect(opens.last, (true, 0.0));
    await sync(id: '');
    expect(stops, 1);
    expect(player.expiresAt, isNull);
    expect(player.status, isNot(contains('private-signature')));
  });

  test('account/room change and dispose reject late private grants', () async {
    final old = sync();
    final current = sync(scope: 'room-b:8');
    requests[0].complete(authorization());
    await old;
    expect(opens, isEmpty);
    player.dispose();
    requests[1].complete(authorization());
    await current;
    expect(opens, isEmpty);
  });
}

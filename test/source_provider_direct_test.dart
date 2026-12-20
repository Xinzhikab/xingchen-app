import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_source_playback.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  final start = DateTime.utc(2026, 12, 20);
  Map<String, dynamic> grant(DateTime now) => {
    'success': true,
    'mode': 'provider-direct',
    'url': 'https://synthetic.invalid/original?signature=synthetic',
    'refreshAt': now.millisecondsSinceEpoch + 120000,
    'expiresAt': null,
    'revocable': false,
  };

  test('provider direct retains original URL and distinguishes refresh from expiry', () {
    final authorization = SourcePlaybackAuthorization.fromJson(
      grant(start),
      start,
    ) as SourceDirectAuthorization;
    expect(authorization.url.toString(), grant(start)['url']);
    expect(
      authorization.refreshAt?.toUtc(),
      start.add(const Duration(seconds: 120)),
    );
    expect(authorization.expiresAt, isNull);
    expect(authorization.revocable, isFalse);
    final legacy = SourcePlaybackAuthorization.fromJson({
      ...grant(start),
      'mode': 'authorized-direct',
      'expiresAt': start.millisecondsSinceEpoch + 120000,
    }, start) as SourceDirectAuthorization;
    expect(legacy.expiresAt?.toUtc(), start.add(const Duration(seconds: 120)));
    expect(legacy.refreshAt, isNull);
  });

  final invalid = <String, Object?>{
    'zero': 0,
    'seconds': start.millisecondsSinceEpoch ~/ 1000,
    'past': start.millisecondsSinceEpoch - 1,
    'now': start.millisecondsSinceEpoch,
    'too late': start.millisecondsSinceEpoch + 120001,
    'fractional': start.millisecondsSinceEpoch + 0.5,
    'string': '${start.millisecondsSinceEpoch + 1000}',
    'null': null,
    'overflow': 8640000000000001,
  };
  for (final entry in invalid.entries) {
    test('provider direct rejects ${entry.key} refreshAt', () {
      expect(
        () => SourcePlaybackAuthorization.fromJson({
          ...grant(start),
          'refreshAt': entry.value,
        }, start),
        throwsFormatException,
      );
    });
  }
  test('provider direct requires explicit metadata and a clean HTTPS URL', () {
    final missingRefresh = grant(start)..remove('refreshAt');
    final missingExpiry = grant(start)..remove('expiresAt');
    final missingRevocable = grant(start)..remove('revocable');
    for (final response in [
      missingRefresh,
      missingExpiry,
      missingRevocable,
      {...grant(start), 'expiresAt': start.millisecondsSinceEpoch + 1000},
      {...grant(start), 'revocable': true},
      {...grant(start), 'revocable': 'false'},
      for (final url in <Object?>[
        'http://synthetic.invalid/video',
        '/video',
        'https://user:secret@synthetic.invalid/video',
        'https://synthetic.invalid/video#fragment',
        '',
        null,
        1,
      ])
        {...grant(start), 'url': url},
    ]) {
      expect(
        () => SourcePlaybackAuthorization.fromJson(response, start),
        throwsFormatException,
      );
    }
    expect(
      SourcePlaybackAuthorization.fromJson({
        ...grant(start),
        'refreshAt': start.millisecondsSinceEpoch + 1,
      }, start),
      isA<SourceDirectAuthorization>(),
    );
  });

  for (final code in [
    'OPENLIST_DIRECT_UNAVAILABLE',
    'OPENLIST_DIRECT_UNVERIFIED',
  ]) {
    test('$code survives controller and gives a safe retry prompt', () async {
      final model = SourceV2Controller(
        post: (_, _) async => {
          'success': false,
          'code': code,
          'message': 'private synthetic URL',
        },
      );
      addTearDown(model.dispose);
      model.bind(scope: 'room-a', enabled: true, owner: false);
      expect(await model.resolve('media'), isNull);
      expect(model.code, code);
      expect(sourceV2Message(model.code), contains('重试'));
      expect(sourceV2Message(model.code), isNot(contains('private')));
      final player = PlayerSourcePlayback(
        resolve: (_) async => {'success': false, 'code': code},
        open: (_, _, _, _) async => fail('failed resolve must not open'),
        stop: () {},
        invalidate: () {},
      );
      addTearDown(player.dispose);
      await player.sync(
        scope: 'room-a',
        mediaId: 'media',
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      expect(player.failed, isTrue);
      expect(player.status, contains('重试'));
      expect(player.status, isNot(contains('private')));
    });
  }

  test('refresh deadline feeds existing seek recovery without stopping healthy playback', () async {
    var now = start;
    var resolves = 0;
    final opens = <(SourcePlaybackAuthorization, double)>[];
    final player = PlayerSourcePlayback(
      now: () => now,
      resolve: (_) async {
        resolves++;
        return grant(now);
      },
      open: (authorization, _, position, current) async {
        expect(current(), isTrue);
        opens.add((authorization, position));
        return true;
      },
      stop: () {},
      invalidate: () {},
    );
    addTearDown(player.dispose);
    Future<void> sync({bool recover = false}) => player.sync(
      scope: 'room-a',
      mediaId: 'media',
      selectionVersion: 1,
      enabled: true,
      isLive: false,
      recover: recover,
      position: 75,
    );
    await sync();
    expect(player.ready, isTrue);
    // Legacy accessor is the playback page's re-resolution deadline.
    expect(player.expiresAt?.toUtc(), start.add(const Duration(seconds: 120)));
    now = now.add(const Duration(seconds: 120));
    await sync();
    expect(resolves, 1);
    expect(opens, hasLength(1));
    await sync(recover: true);
    expect(resolves, 2);
    expect(opens.last.$2, 75);
    expect((opens.last.$1 as SourceDirectAuthorization).expiresAt, isNull);
    expect(player.expiresAt?.toUtc(), now.add(const Duration(seconds: 120)));
    player.clear();
    expect(player.expiresAt, isNull);
  });

  test(
    'late provider response cannot cross rooms or revive disposed playback',
    () async {
      final requests = <Completer<Map<String, dynamic>>>[];
      var opened = 0;
      final player = PlayerSourcePlayback(
        now: () => start,
        resolve: (_) {
          final c = Completer<Map<String, dynamic>>();
          requests.add(c);
          return c.future;
        },
        open: (_, _, _, _) async {
          opened++;
          return true;
        },
        stop: () {},
        invalidate: () {},
      );
      Future<void> sync(String scope) => player.sync(
        scope: scope,
        mediaId: 'media',
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      final old = sync('room-a');
      final current = sync('room-b');
      requests.first.complete(grant(start));
      await old;
      expect(opened, 0);
      player.dispose();
      requests.last.complete(grant(start));
      await current;
      expect(opened, 0);
    },
  );
}

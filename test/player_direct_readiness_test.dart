import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_audio_selection.dart';
import 'package:sw_app/player/player_source_playback.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  test(
    'same-origin resolve cannot open raw server URL without a room ticket',
    () async {
      var opens = 0;
      final player = PlayerSourcePlayback(
        resolve: (_) async => {
          'success': true,
          'mode': 'same-origin',
          'source': 'room-file',
          'url': 'https://synthetic.invalid/private-without-ticket',
        },
        open: (_, _, _, _) async {
          opens++;
          return true;
        },
        stop: () {},
        invalidate: () {},
      );
      await player.sync(
        scope: 'synthetic',
        mediaId: List.filled(64, 'a').join(),
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      expect(opens, 0);
      expect(player.status, isNotEmpty);
      player.dispose();
    },
  );
  test(
    'licensed public HLS uses independent model with no revocation deadline',
    () async {
      SourcePlaybackAuthorization? delivered;
      var now = DateTime(2026, 12, 18);
      var resolves = 0;
      final player = PlayerSourcePlayback(
        now: () => now,
        resolve: (_) async {
          resolves++;
          return {
            'success': true,
            'mode': 'licensed-public-direct',
            'url': 'https://synthetic.invalid/public/master.m3u8',
            'expiresAt': null,
            'revocable': false,
          };
        },
        open: (authorization, _, _, _) async {
          delivered = authorization;
          return true;
        },
        stop: () {},
        invalidate: () {},
      );
      Future<void> sync() => player.sync(
        scope: 'synthetic',
        mediaId: 'opaque-resource',
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      await sync();
      expect(delivered, isA<SourcePublicAuthorization>());
      expect(
        (delivered as SourcePublicAuthorization).url.path,
        endsWith('master.m3u8'),
      );
      expect(player.expiresAt, isNull);
      now = now.add(const Duration(hours: 3));
      await sync();
      expect(resolves, 1);
      player.dispose();
    },
  );

  test('public metadata cannot downgrade private grant or claim revocable public playback', () async {
    for (final response in [
      {'mode': 'authorized-direct', 'expiresAt': null, 'revocable': false},
      {'mode': 'licensed-public-direct', 'expiresAt': null, 'revocable': true},
    ]) {
      var opens = 0;
      final player = PlayerSourcePlayback(
        resolve: (_) async => {
          ...response,
          'success': true,
          'url': 'https://synthetic.invalid/stream.m3u8',
        },
        open: (_, _, _, _) async {
          opens++;
          return true;
        },
        stop: () {},
        invalidate: () {},
      );
      await player.sync(
        scope: 'synthetic',
        mediaId: 'opaque',
        selectionVersion: 1,
        enabled: true,
        isLive: true,
      );
      expect(opens, 0);
      expect(player.status, isNotEmpty);
      player.dispose();
    }
  });

  test(
    'audio selection rejects missing tracks and stale source completion',
    () async {
      var current = true;
      var applied = 0;
      final gate = Completer<void>();
      final selection = applyPlayerAudioSelection(
        trackId: 'audio-2',
        availableIds: {'audio-1', 'audio-2'},
        current: () => current,
        apply: (_) {
          applied++;
          return gate.future;
        },
      );
      current = false;
      gate.complete();
      expect(await selection, isFalse);
      expect(
        await applyPlayerAudioSelection(
          trackId: 'missing',
          availableIds: {'audio-1'},
          current: () => true,
          apply: (_) async {
            applied++;
          },
        ),
        isFalse,
      );
      expect(applied, 1);
      expect(
        await applyPlayerAudioSelection(
          trackId: 'audio-1',
          availableIds: {'audio-1'},
          current: () => true,
          apply: (_) async {
            applied++;
          },
        ),
        isTrue,
      );
      expect(applied, 2);
    },
  );
}

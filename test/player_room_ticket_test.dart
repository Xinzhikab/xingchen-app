import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_source_playback.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  final fileId = List.filled(64, 'a').join();
  final ticketUrl = Uri.parse(
    'https://synthetic.invalid/api/files/$fileId/download?media_ticket=${List.filled(64, 'b').join()}',
  );
  final time = DateTime(2026, 12, 18);
  Map<String, dynamic> resolveResult() => {
    'success': true,
    'mode': 'same-origin',
    'source': 'room-file',
    'url': '/untrusted-resolve-url',
  };

  test('room file opens only verified ticket model, retains expiry and renews at current position', () async {
    var now = time;
    var tickets = 0;
    final opened = <(SourcePlaybackAuthorization, double)>[];
    final player = PlayerSourcePlayback(
      now: () => now,
      resolve: (_) async => resolveResult(),
      roomFileTicket: (id) async {
        expect(id, fileId);
        tickets++;
        return SourceRoomFileAuthorization(
          ticketUrl,
          now.add(const Duration(seconds: 120)),
        );
      },
      open: (authorization, _, position, _) async {
        opened.add((authorization, position));
        return true;
      },
      invalidate: () {},
      stop: () {},
    );
    Future<void> sync({bool recover = false}) => player.sync(
      scope: 'room-a:1',
      mediaId: fileId,
      selectionVersion: 1,
      enabled: true,
      isLive: false,
      recover: recover,
      position: recover ? 132 : 0,
    );
    await sync();
    expect(opened.single.$1, isA<SourceRoomFileAuthorization>());
    expect((opened.single.$1 as SourceRoomFileAuthorization).url, ticketUrl);
    expect(player.expiresAt, now.add(const Duration(seconds: 120)));
    now = now.add(const Duration(minutes: 5));
    await sync();
    expect(tickets, 1);
    await sync(recover: true);
    expect(tickets, 2);
    expect(opened.last.$2, 132);
    expect(player.status, isNot(contains('media_ticket')));
    player.dispose();
  });

  test(
    'cleared room cancels delayed ticket before it can reach renderer',
    () async {
      final pendingTicket = Completer<SourceRoomFileAuthorization?>();
      var opens = 0;
      final player = PlayerSourcePlayback(
        now: () => time,
        resolve: (_) async => resolveResult(),
        roomFileTicket: (_) => pendingTicket.future,
        open: (_, _, _, _) async {
          opens++;
          return true;
        },
        invalidate: () {},
        stop: () {},
      );
      final pending = player.sync(
        scope: 'room-a:1',
        mediaId: fileId,
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      await Future<void>.delayed(Duration.zero);
      player.clear();
      pendingTicket.complete(
        SourceRoomFileAuthorization(
          ticketUrl,
          time.add(const Duration(seconds: 120)),
        ),
      );
      await pending;
      expect(opens, 0);
      expect(player.expiresAt, isNull);
      player.dispose();
    },
  );

  test('missing grant, expired grant and non-hash IDs cannot use raw same-origin resolve', () async {
    for (final duration in [
      null,
      Duration.zero,
      const Duration(seconds: 121),
    ]) {
      var opens = 0;
      final player = PlayerSourcePlayback(
        now: () => time,
        resolve: (_) async => resolveResult(),
        roomFileTicket: (_) async => duration == null
            ? null
            : SourceRoomFileAuthorization(ticketUrl, time.add(duration)),
        open: (_, _, _, _) async {
          opens++;
          return true;
        },
        invalidate: () {},
        stop: () {},
      );
      await player.sync(
        scope: 'room-a:1',
        mediaId: fileId,
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      expect(opens, 0);
      expect(player.status, isNotEmpty);
      player.dispose();
    }
    var ticketCalls = 0;
    final player = PlayerSourcePlayback(
      now: () => time,
      resolve: (_) async => resolveResult(),
      roomFileTicket: (_) async {
        ticketCalls++;
        return null;
      },
      open: (_, _, _, _) async => fail('untrusted ID'),
      invalidate: () {},
      stop: () {},
    );
    await player.sync(
      scope: 'room-a:1',
      mediaId: 'legacy-file',
      selectionVersion: 1,
      enabled: true,
      isLive: false,
    );
    expect(ticketCalls, 0);
    player.dispose();
  });
}

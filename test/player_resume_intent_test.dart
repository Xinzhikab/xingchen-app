import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_resume_intent.dart';

void main() {
  final valid = <String, dynamic>{
    'roomId': 'synthetic-room-a',
    'generation': 7,
    'candidateId': 'opaque-candidate',
    'selectionVersion': 2,
  };
  test('only a current room and generation can propose a resume', () async {
    var proposals = 0;
    for (final intent in <Map<String, dynamic>>[
      {},
      {...valid, 'roomId': 'synthetic-room-b'},
      {...valid, 'generation': 6},
      {...valid, 'generation': null},
      {...valid, 'generation': '7'},
      {...valid, 'candidateId': 'hongguo:old'},
      {...valid, 'candidateId': 'remote:/private'},
      {...valid, 'selectionVersion': -1},
      {...valid, 'candidateId': ''},
    ]) {
      final result = await submitRoomResume(
        intent: intent,
        roomId: 'synthetic-room-a',
        generation: 7,
        isCurrent: () => true,
        propose: (_, _) async {
          proposals++;
          return {'success': true};
        },
      );
      expect(result['success'], isFalse);
    }
    expect(proposals, 0);
    final result = await submitRoomResume(
      intent: valid,
      roomId: 'synthetic-room-a',
      generation: 7,
      isCurrent: () => true,
      propose: (id, version) async {
        proposals++;
        expect(id, 'opaque-candidate');
        expect(version, 2);
        return {'success': true};
      },
    );
    expect(result['success'], isTrue);
    expect(proposals, 1);
  });

  test(
    'room change retires pending proposal responses and failures stay failures',
    () async {
      var current = true;
      final ack = Completer<Map<String, dynamic>>();
      final pending = submitRoomResume(
        intent: valid,
        roomId: 'synthetic-room-a',
        generation: 7,
        isCurrent: () => current,
        propose: (_, _) => ack.future,
      );
      current = false;
      ack.complete({'success': true});
      expect((await pending)['code'], 'STALE_REQUEST');
      final failure = await submitRoomResume(
        intent: valid,
        roomId: 'synthetic-room-a',
        generation: 7,
        isCurrent: () => true,
        propose: (_, _) async => throw StateError('synthetic failure'),
      );
      expect(failure['success'], isFalse);
    },
  );

  test(
    'normal resume entry diverts new-server intents before all legacy paths',
    () {
      final source = File('lib/screens/room.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      final consume = source.substring(
        source.indexOf('  void _consumeResumeTarget()'),
        source.indexOf(
          '  @override\n  void dispose()',
          source.indexOf('  void _consumeResumeTarget()'),
        ),
      );
      expect(
        consume.indexOf('_consumeNewServerResume('),
        lessThan(consume.indexOf('_playHongguoEpisode(')),
      );
      expect(
        consume.indexOf('_consumeNewServerResume('),
        lessThan(consume.indexOf('.playRemote(')),
      );
      final sync = source.substring(
        source.indexOf('  Future<void> _syncMedia()'),
        source.indexOf('  Future<void> _safeDisposePlayer('),
      );
      expect(
        sync.indexOf('_syncNewServerMedia()'),
        lessThan(sync.indexOf('Hongguo')),
      );
    },
  );
}

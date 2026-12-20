import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_change_vote_panel.dart';
import 'package:sw_app/player/player_interaction_surface.dart';
import 'package:sw_app/player/player_room_policy.dart';
import 'package:sw_app/player/video_call_overlay.dart';

void main() {
  final room = <String, dynamic>{
    'capabilities': {
      'sourceV2': false,
      'selectionVote': true,
      'temporaryRate': true,
    },
  };

  test(
    'selection and temporary rate capabilities are independent of sourceV2',
    () {
      expect(roomPlaybackCapability(true, room, 'sourceV2'), isFalse);
      expect(roomPlaybackCapability(true, room, 'selectionVote'), isTrue);
      expect(roomPlaybackCapability(true, room, 'temporaryRate'), isTrue);
      expect(roomPlaybackCapability(false, room, 'selectionVote'), isFalse);
      expect(roomPlaybackCapability(true, {}, 'temporaryRate'), isFalse);
    },
  );

  testWidgets(
    'sourceV2 false still allows veto and a paired temporary rate release',
    (tester) async {
      var veto = false;
      final operations = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                if (roomPlaybackCapability(true, room, 'selectionVote'))
                  PlayerChangeVotePanel(
                    proposalId: 'synthetic-vote',
                    title: '合成候选',
                    deadline: DateTime.now().add(const Duration(seconds: 30)),
                    onVote: (_, agree) async => veto = !agree,
                  ),
                SizedBox(
                  width: 300,
                  height: 200,
                  child: PlayerInteractionSurface(
                    options: const PlayerInteractionOptions(),
                    playbackRate: 1.25,
                    temporaryRateEnabled: roomPlaybackCapability(
                      true,
                      room,
                      'temporaryRate',
                    ),
                    onHoldStart: (_) => operations.add('start'),
                    onHoldEnd: () => operations.add('restore'),
                    onRate: (_) => fail('paired protocol must own restoration'),
                    onSeekStart: () {},
                    onSeekUpdate: (_) {},
                    onSeekEnd: (_) {},
                    onSeekBy: (_) {},
                    onBrightness: (_) {},
                    onVolume: (_) {},
                    onFullscreen: () {},
                    onZoom: (_) {},
                    onTap: () {},
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('反对'));
      await tester.pump();
      expect(veto, isTrue);
      final press = await tester.startGesture(
        tester.getCenter(find.byType(PlayerInteractionSurface)),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await press.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(operations, ['start', 'restore']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('partner comes exclusively from an explicit couple room and current members', () {
    final users = [
      {'username': 'me'},
      {'username': 'synthetic-partner'},
    ];
    expect(
      currentRoomCallPartner({'type': 'couple'}, users, 'me'),
      'synthetic-partner',
    );
    expect(currentRoomCallPartner({'type': 'normal'}, users, 'me'), '');
    expect(currentRoomCallPartner({'template': 'couple'}, users, 'me'), '');
    expect(
      currentRoomCallPartner(
        {'type': 'couple'},
        [
          {'username': 'me'},
        ],
        'me',
      ),
      '',
    );
    expect(
      currentRoomCallPartner(
        {'type': 'couple'},
        [
          ...users,
          {'username': 'third'},
        ],
        'me',
      ),
      '',
    );
  });

  testWidgets(
    'unified call entry stays visible in couple room and ordinary chat at both orientations',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final size in [const Size(320, 700), const Size(800, 360)]) {
        tester.view.physicalSize = size;
        for (final couple in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: VoiceCallEntry(
                  isCoupleRoom: couple,
                  inChat: !couple,
                  partnerUsername: '',
                ),
              ),
            ),
          );
          expect(find.text('音视频'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}

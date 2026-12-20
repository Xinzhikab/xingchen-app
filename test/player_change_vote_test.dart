import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_change_vote_panel.dart';

void main() {
  Widget panel({
    required Future<void> Function(String, bool) vote,
    String id = 'synthetic-proposal',
    DateTime? deadline,
    DateTime Function()? now,
    PlayerChangeVoteStatus status = PlayerChangeVoteStatus.pending,
  }) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 260,
          child: PlayerChangeVotePanel(
            proposalId: id,
            title: '合成候选影片',
            deadline:
                deadline ?? DateTime.now().add(const Duration(seconds: 30)),
            status: status,
            onVote: vote,
            now: now ?? DateTime.now,
          ),
        ),
      ),
    ),
  );

  testWidgets('veto sends one vote and server rejection closes the proposal', (
    tester,
  ) async {
    final calls = <bool>[];
    final ack = Completer<void>();
    Future<void> vote(String id, bool agree) {
      calls.add(agree);
      return ack.future;
    }

    await tester.pumpWidget(panel(vote: vote));
    await tester.tap(find.text('反对'));
    await tester.tap(find.text('反对'));
    await tester.pump();
    expect(calls, [false]);
    ack.complete();
    await tester.pump();
    expect(find.text('已投票，等待房间结果'), findsOneWidget);
    await tester.pumpWidget(
      panel(vote: vote, status: PlayerChangeVoteStatus.rejected),
    );
    expect(find.text('有人反对，换片已取消'), findsOneWidget);
    expect(find.text('同意'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '30 second expiry waits for server without committing or sending a vote',
    (tester) async {
      var calls = 0;
      var clock = DateTime(2026, 12, 18);
      final deadline = clock.add(const Duration(seconds: 30));
      await tester.pumpWidget(
        panel(
          deadline: deadline,
          now: () => clock,
          vote: (_, _) async {
            calls++;
          },
        ),
      );
      expect(find.textContaining('剩余 30 秒'), findsOneWidget);
      clock = deadline;
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('投票已截止，等待房间结果'), findsOneWidget);
      await tester.tap(find.text('同意'));
      expect(calls, 0);
    },
  );

  testWidgets(
    'failure retries and late ack cannot mark a newer proposal voted',
    (tester) async {
      var attempts = 0;
      final late = Completer<void>();
      Future<void> vote(String id, bool agree) async {
        attempts++;
        if (attempts == 1) throw StateError('synthetic failure');
        await late.future;
      }

      await tester.pumpWidget(panel(vote: vote));
      await tester.tap(find.text('同意'));
      await tester.pump();
      expect(find.text('投票未发送，请重试'), findsOneWidget);
      await tester.tap(find.text('同意'));
      await tester.pump();
      await tester.pumpWidget(panel(id: 'next-synthetic-proposal', vote: vote));
      late.complete();
      await tester.pump();
      expect(find.text('已投票，等待房间结果'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(attempts, 2);
      expect(tester.takeException(), isNull);
    },
  );
}

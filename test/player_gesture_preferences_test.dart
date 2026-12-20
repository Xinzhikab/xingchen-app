import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/player/player_gesture_preferences.dart';
import 'package:sw_app/player/player_interaction_surface.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'unchanged defaults and local reentry restores all three exact values',
    () async {
      final first = PlayerGesturePreferences();
      await first.load();
      expect(
        [
          first.options.sensitivity,
          first.options.doubleTapSeconds,
          first.options.holdRate,
        ],
        [1, 10, 2],
      );
      await first.save(
        const PlayerInteractionOptions(
          sensitivity: 2.5,
          doubleTapSeconds: 25,
          holdRate: 2.5,
        ),
      );
      final second = PlayerGesturePreferences();
      await second.load();
      expect(
        [
          second.options.sensitivity,
          second.options.doubleTapSeconds,
          second.options.holdRate,
        ],
        [2.5, 25, 2.5],
      );
      first.dispose();
      second.dispose();
    },
  );
  test('late load cannot override user change; writes are serialized and snapshot values', () async {
    final loading = Completer<String?>();
    final gate = Completer<void>();
    final saved = <String>[];
    final prefs = PlayerGesturePreferences(
      read: () => loading.future,
      write: (value) async {
        saved.add(value);
        if (saved.length == 1) await gate.future;
        return true;
      },
    );
    final read = prefs.load();
    final a = prefs.save(const PlayerInteractionOptions(doubleTapSeconds: 15));
    final b = prefs.save(const PlayerInteractionOptions(doubleTapSeconds: 30));
    loading.complete('{"sensitivity":3,"doubleTapSeconds":5,"holdRate":3}');
    await read;
    await Future<void>.delayed(Duration.zero);
    expect(prefs.options.doubleTapSeconds, 30);
    expect(saved.length, 1);
    gate.complete();
    await a;
    await b;
    expect(saved.length, 2);
    final restored = PlayerGesturePreferences(read: () async => saved.last);
    await restored.load();
    expect(restored.options.doubleTapSeconds, 30);
    prefs.dispose();
    restored.dispose();
  });
  test('corrupt, nonfinite, wrong type and out of UI range values use unchanged defaults', () async {
    for (final raw in [
      'bad',
      '[]',
      '{"sensitivity":"2","doubleTapSeconds":0,"holdRate":9}',
      '{"sensitivity":1e999,"doubleTapSeconds":121,"holdRate":-1}',
    ]) {
      final prefs = PlayerGesturePreferences(read: () async => raw);
      await prefs.load();
      expect(
        [
          prefs.options.sensitivity,
          prefs.options.doubleTapSeconds,
          prefs.options.holdRate,
        ],
        [1, 10, 2],
      );
      prefs.dispose();
    }
  });
  test('failed write reports failure, next write can recover; dispose prevents late notifications', () async {
    var succeed = false;
    final prefs = PlayerGesturePreferences(write: (_) async => succeed);
    await expectLater(
      prefs.save(const PlayerInteractionOptions(holdRate: 3)),
      throwsStateError,
    );
    expect(prefs.saveError, isTrue);
    succeed = true;
    await prefs.save(const PlayerInteractionOptions(holdRate: 2.5));
    expect(prefs.saveError, isFalse);
    final gate = Completer<String?>();
    final late = PlayerGesturePreferences(read: () => gate.future);
    final pending = late.load();
    late.dispose();
    gate.complete('{}');
    await pending;
    prefs.dispose();
  });
}

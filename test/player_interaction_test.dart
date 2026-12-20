import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_interaction_surface.dart';
import 'package:sw_app/player/player_room_layout.dart';

void main() {
  Widget surface({
    ValueChanged<double>? seek,
    ValueChanged<double>? rate,
    ValueChanged<double>? brightness,
    ValueChanged<double>? volume,
    ValueChanged<double>? zoom,
    ValueChanged<bool>? seekEnd,
    VoidCallback? fullscreen,
    bool live = false,
    PlayerInteractionOptions options = const PlayerInteractionOptions(),
  }) => MaterialApp(
    home: Center(
      child: SizedBox(
        width: 400,
        height: 300,
        child: PlayerInteractionSurface(
          options: options,
          playbackRate: 1.25,
          portrait: true,
          isLive: live,
          onSeekStart: () {},
          onSeekUpdate: seek ?? (_) {},
          onSeekEnd: seekEnd ?? (_) {},
          onSeekBy: seek ?? (_) {},
          onRate: rate ?? (_) {},
          onBrightness: brightness ?? (_) {},
          onVolume: volume ?? (_) {},
          onFullscreen: fullscreen ?? () {},
          onZoom: zoom ?? (_) {},
          onTap: () {},
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    ),
  );

  testWidgets(
    'double tap seeks left/right by default 10 seconds and configurable amount',
    (tester) async {
      final steps = <double>[];
      for (final seconds in [10.0, 20.0]) {
        await tester.pumpWidget(
          surface(
            seek: steps.add,
            options: PlayerInteractionOptions(doubleTapSeconds: seconds),
          ),
        );
        final rect = tester.getRect(find.byType(PlayerInteractionSurface));
        for (final x in [60.0, 340.0]) {
          final point = rect.topLeft + Offset(x, 100);
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 350));
        }
      }
      expect(steps, [-10, 10, -20, 20]);
    },
  );

  testWidgets('left brightness right volume and bottom upward fullscreen', (
    tester,
  ) async {
    final light = <double>[];
    final sound = <double>[];
    var full = 0;
    await tester.pumpWidget(
      surface(
        brightness: light.add,
        volume: sound.add,
        fullscreen: () => full++,
      ),
    );
    final origin = tester.getTopLeft(find.byType(PlayerInteractionSurface));
    await tester.dragFrom(origin + const Offset(50, 120), const Offset(0, -80));
    await tester.dragFrom(
      origin + const Offset(350, 120),
      const Offset(0, -80),
    );
    expect(light.reduce((a, b) => a + b), greaterThan(0));
    expect(sound.reduce((a, b) => a + b), greaterThan(0));
    await tester.dragFrom(
      origin + const Offset(200, 280),
      const Offset(0, -100),
    );
    expect(full, 1);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets(
    'hold restores original rate on release, cancellation and disposal',
    (tester) async {
      final rates = <double>[];
      for (final exit in ['release', 'cancel', 'dispose']) {
        await tester.pumpWidget(
          surface(
            rate: rates.add,
            options: const PlayerInteractionOptions(holdRate: 3),
          ),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(PlayerInteractionSurface)),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(rates.last, 3);
        if (exit == 'release') {
          await gesture.up();
        } else if (exit == 'cancel') {
          await gesture.cancel();
        } else {
          await tester.pumpWidget(const SizedBox());
          await gesture.up();
        }
        expect(rates.last, 1.25);
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(rates, [3, 1.25, 3, 1.25, 3, 1.25]);
    },
  );

  testWidgets('drag cancellation, sensitivity and live guards', (tester) async {
    final deltas = <double>[];
    final endings = <bool>[];
    for (final sensitivity in [1.0, 2.0]) {
      await tester.pumpWidget(
        surface(
          seek: deltas.add,
          seekEnd: endings.add,
          options: PlayerInteractionOptions(sensitivity: sensitivity),
        ),
      );
      final g = await tester.startGesture(
        tester.getCenter(find.byType(PlayerInteractionSurface)),
      );
      await g.moveBy(const Offset(30, 0));
      await g.moveBy(const Offset(40, 0));
      await g.cancel();
    }
    expect(endings, [true, true]);
    expect(deltas.last, 80);
    final count = deltas.length;
    await tester.pumpWidget(surface(seek: deltas.add, live: true));
    await tester.drag(
      find.byType(PlayerInteractionSurface),
      const Offset(80, 0),
    );
    expect(deltas.length, count);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('two fingers zoom without committing a seek', (tester) async {
    final scales = <double>[];
    final endings = <bool>[];
    await tester.pumpWidget(surface(zoom: scales.add, seekEnd: endings.add));
    final center = tester.getCenter(find.byType(PlayerInteractionSurface));
    final a = await tester.startGesture(
      center - const Offset(30, 0),
      pointer: 1,
    );
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 2,
    );
    await a.moveBy(const Offset(-30, 0));
    await b.moveBy(const Offset(30, 0));
    await a.up();
    await b.up();
    expect(scales, isNotEmpty);
    expect(scales.last, greaterThan(1));
    expect(endings.contains(false), isFalse);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets(
    'portrait stacks video/chat, landscape chat defaults open and retains input when collapsed',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final size in [const Size(360, 700), const Size(800, 360)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: PlayerRoomLayout(
                video: ColoredBox(key: ValueKey('video'), color: Colors.black),
                chat: TextField(),
              ),
            ),
          ),
        );
        final video = tester.getRect(find.byKey(const ValueKey('video')));
        final input = tester.getRect(find.byType(TextField));
        if (size.width < size.height) {
          expect(video.bottom, lessThanOrEqualTo(input.top));
        } else {
          expect(video.right, lessThan(input.left));
          await tester.enterText(find.byType(TextField), '合成草稿');
          await tester.tap(find.byTooltip('收起聊天'));
          await tester.pump();
          expect(find.byType(TextField), findsNothing);
          await tester.tap(find.byTooltip('展开聊天'));
          await tester.pump();
          expect(find.text('合成草稿'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );
}

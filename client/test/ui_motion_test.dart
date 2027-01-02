import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
import 'package:xingchen/ui/motion.dart';

const _content = ValueKey('motion-content');

Widget _app(Widget child, {bool reduce = false, TargetPlatform? platform}) =>
    MaterialApp(
      theme: ThemeData(
        platform: platform,
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: XingchenPageTransitionsBuilder(),
            TargetPlatform.iOS: XingchenPageTransitionsBuilder(),
          },
        ),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: Scaffold(body: child),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('motion tokens and spring have exact, bounded monotonic endpoints', () {
    expect(XingchenMotion.instant, Duration.zero);
    expect(XingchenMotion.quick.inMilliseconds, 140);
    expect(XingchenMotion.standard.inMilliseconds, 240);
    expect(XingchenMotion.emphasized.inMilliseconds, 320);
    final values = [
      for (var i = 0; i <= 1000; i++)
        XingchenMotion.springCurve.transform(i / 1000),
    ];
    expect(values.first, 0);
    expect(values.last, 1);
    expect(
      values.every((value) => value.isFinite && value >= 0 && value <= 1),
      isTrue,
    );
    expect(values, orderedEquals([...values]..sort()));
  });

  test(
    'BiliPai presets convert response and ratio to exact mass-one springs',
    () {
      for (final preset in [
        GlassMorphSpring.expand,
        GlassMorphSpring.returnSpring,
        GlassMorphSpring.popupOpen,
        GlassMorphSpring.popupClose,
        GlassMorphSpring.dockSlide,
      ]) {
        final description = preset.description;
        expect(description.mass, 1);
        expect(
          description.stiffness,
          closeTo(math.pow(2 * math.pi / preset.response, 2), .000001),
        );
        expect(
          description.damping,
          closeTo(
            2 * preset.dampingRatio * math.sqrt(description.stiffness),
            .000001,
          ),
        );
        final curve = preset.curve;
        expect(curve.transform(0), 0);
        expect(curve.transform(1), 1);
        final samples = [
          for (var i = 0; i <= 1000; i++) curve.transform(i / 1000),
        ];
        expect(samples.every((v) => v.isFinite && v >= 0 && v < 1.05), isTrue);
        expect(samples.any((v) => v > 1), isTrue);
        expect(
          samples.map(GlassMorphSpring.opacity).every((v) => v >= 0 && v <= 1),
          isTrue,
        );
      }
      expect(GlassMorphSpring.expand.dampingRatio, .76);
      expect(GlassMorphSpring.expand.response, .38);
      expect(GlassMorphSpring.returnSpring.response, .36);
      expect(GlassMorphSpring.popupOpen.description.stiffness, 400);
      expect(GlassMorphSpring.popupClose.description.stiffness, 165);
      expect(GlassMorphSpring.dockSlide.response, .32);
      expect(
        GlassMorphSpring.expand.curve.transform(.25),
        isNot(
          closeTo(GlassMorphSpring.returnSpring.curve.transform(.25), .0001),
        ),
      );
      expect(
        () => GlassMorphSpring(dampingRatio: 0, response: .38),
        throwsAssertionError,
      );
      expect(
        () => GlassMorphSpring(dampingRatio: .76, response: 0),
        throwsAssertionError,
      );
      expect(
        () => GlassMorphSpring.withStiffness(
          dampingRatio: .76,
          stiffness: double.infinity,
        ),
        throwsAssertionError,
      );
      expect(GlassMorphSpring.opacity(-.02), 0);
      expect(GlassMorphSpring.opacity(1.03), 1);
    },
  );

  testWidgets(
    'stagger starts once, caps delay and settles without delayed futures',
    (t) async {
      late StateSetter rebuild;
      await t.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return const Column(
                children: [
                  StaggeredEntrance(index: 0, child: Text('first')),
                  StaggeredEntrance(index: 1, child: Text('second')),
                  StaggeredEntrance(index: 99, child: Text('last')),
                ],
              );
            },
          ),
        ),
      );
      double opacity(String text) => t
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.text(text),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      expect(opacity('first'), 0);
      expect(
        find.ancestor(of: find.text('first'), matching: find.byType(Transform)),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.text('first'),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      await t.pump(const Duration(milliseconds: 34));
      expect(opacity('first'), greaterThan(0));
      expect(opacity('second'), 0);
      expect(opacity('last'), 0);
      await t.pump(const Duration(milliseconds: 140));
      expect(opacity('second'), greaterThan(0));
      expect(opacity('last'), 0);
      await t.pumpAndSettle();
      expect(opacity('last'), 1);
      rebuild(() {});
      await t.pump();
      expect(opacity('first'), 1);
      expect(opacity('last'), 1);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      expect(t.binding.transientCallbackCount, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'glass transform and opacity hold their endpoint during the route tail',
    (t) async {
      final animation = AnimationController(
        vsync: t,
        duration: XingchenMotion.emphasized,
      );
      addTearDown(animation.dispose);
      await t.pumpWidget(
        _app(
          Builder(
            builder: (context) => XingchenMotion.fadeScale(
              context,
              animation,
              const SizedBox(key: _content, width: 80, height: 80),
            ),
          ),
        ),
      );
      for (final value in [.8, .9, 1.0, .9, .8]) {
        animation.value = value;
        await t.pump();
        final fade = find
            .ancestor(
              of: find.byKey(_content),
              matching: find.byType(FadeTransition),
            )
            .first;
        final scale = find
            .ancestor(
              of: find.byKey(_content),
              matching: find.byType(ScaleTransition),
            )
            .first;
        expect(t.widget<FadeTransition>(fade).opacity.value, 1);
        expect(t.widget<ScaleTransition>(scale).scale.value, 1);
      }
    },
  );

  testWidgets(
    'reduced entrances return their child immediately and never restart',
    (t) async {
      Widget app(bool reduce) => _app(
        const StaggeredEntrance(index: 99, child: Text('ready')),
        reduce: reduce,
      );
      await t.pumpWidget(app(true));
      expect(
        find.ancestor(of: find.text('ready'), matching: find.byType(Transform)),
        findsNothing,
      );
      expect(await t.pumpAndSettle(), 1);
      await t.pumpWidget(app(false));
      final fade = t.widget<FadeTransition>(
        find
            .ancestor(
              of: find.text('ready'),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(fade.opacity.value, 1);
      await t.pumpAndSettle();
    },
  );

  for (final reduce in [false, true]) {
    testWidgets(
      'count starts at target and updates with a finite tabular pulse ($reduce)',
      (t) async {
        Widget app(int count) => _app(
          Center(child: AnimatedCountText(count: count)),
          reduce: reduce,
        );
        await t.pumpWidget(app(42));
        expect(find.text('42'), findsOneWidget);
        expect(find.text('0'), findsNothing);
        expect(
          t.widget<Text>(find.text('42')).style!.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
        await t.pumpWidget(app(108));
        expect(find.text('108'), findsOneWidget);
        await t.pump(const Duration(milliseconds: 90));
        if (reduce) {
          expect(
            find.ancestor(
              of: find.text('108'),
              matching: find.byType(Transform),
            ),
            findsNothing,
          );
          expect(find.text('42'), findsNothing);
        } else {
          final pulse = t.widget<Transform>(
            find
                .ancestor(
                  of: find.text('108'),
                  matching: find.byType(Transform),
                )
                .first,
          );
          expect(pulse.transform.storage[0], closeTo(1.10, .001));
        }
        await t.pumpAndSettle();
        expect(find.text('42'), findsNothing);
        expect(find.text('108'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final reduce in [false, true]) {
    testWidgets('duration resolves accessibility setting ($reduce)', (t) async {
      late Duration actual;
      await t.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              actual = XingchenMotion.duration(
                context,
                XingchenMotion.emphasized,
              );
              return const SizedBox();
            },
          ),
          reduce: reduce,
        ),
      );
      expect(actual, reduce ? Duration.zero : XingchenMotion.emphasized);
    });

    testWidgets('page transition samples the same push/pop path ($reduce)', (
      t,
    ) async {
      final primary = AnimationController(
        vsync: t,
        duration: XingchenMotion.standard,
      );
      final secondary = AnimationController(
        vsync: t,
        duration: XingchenMotion.standard,
      );
      addTearDown(primary.dispose);
      addTearDown(secondary.dispose);
      const child = SizedBox(key: _content, width: 100, height: 100);
      await t.pumpWidget(
        _app(
          Builder(
            builder: (context) =>
                const XingchenPageTransitionsBuilder().buildTransitions(
                  ModalRoute.of(context)! as PageRoute<dynamic>,
                  context,
                  primary,
                  secondary,
                  child,
                ),
          ),
          reduce: reduce,
          platform: TargetPlatform.android,
        ),
      );
      List<SlideTransition> slides() => t
          .widgetList<SlideTransition>(
            find.ancestor(
              of: find.byKey(_content),
              matching: find.byType(SlideTransition),
            ),
          )
          .take(1)
          .toList();
      if (reduce) {
        expect(slides(), isEmpty);
        expect(
          find.ancestor(
            of: find.byKey(_content),
            matching: find.byType(FadeTransition),
          ),
          findsNothing,
        );
        return;
      }
      expect(slides(), hasLength(1));
      expect(slides().single.position.value, const Offset(.08, 0));
      primary.value = .5;
      secondary.value = .5;
      await t.pump();
      final entering = slides().map((s) => s.position.value).toList();
      expect(
        entering.single.dx,
        closeTo(
          .08 * (1 - XingchenMotion.fluidCurve.transform(.5)) -
              .03 * XingchenMotion.fluidCurve.transform(.5),
          .0001,
        ),
      );
      final fade = t.widget<FadeTransition>(
        find
            .ancestor(
              of: find.byKey(_content),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(fade.opacity.value, 1);
      primary.value = 1;
      secondary.value = 1;
      await t.pump();
      expect(slides().single.position.value, const Offset(-.03, 0));
      primary.reverse();
      primary.value = .5;
      secondary.value = .5;
      await t.pump();
      expect(slides().map((s) => s.position.value), entering);
      primary.value = 0;
      secondary.value = 0;
      await t.pump();
      expect(slides().first.position.value, const Offset(.08, 0));
    });
  }

  testWidgets(
    'TactilePress responds on down, cancels movement and resets on up/cancel',
    (t) async {
      var taps = 0;
      await t.pumpWidget(
        _app(
          Center(
            child: TactilePress(
              child: InkWell(
                onTap: () => taps++,
                child: const SizedBox(key: _content, width: 120, height: 80),
              ),
            ),
          ),
        ),
      );
      AnimatedScale scale() =>
          t.widget<AnimatedScale>(find.byType(AnimatedScale));
      final gesture = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      expect(scale().scale, .972);
      await t.pump(const Duration(milliseconds: 110));
      final transform = t.widget<ScaleTransition>(
        find.descendant(
          of: find.byType(AnimatedScale),
          matching: find.byType(ScaleTransition),
        ),
      );
      expect(transform.scale.value, closeTo(.972, .0001));
      await gesture.moveBy(const Offset(11, 0));
      await t.pump();
      expect(scale().scale, 1);
      await gesture.up();
      await t.pumpAndSettle();
      final press = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      expect(scale().scale, .972);
      await press.up();
      await t.pumpAndSettle();
      expect(scale().scale, 1);
      expect(taps, greaterThan(0));
      final cancel = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      await cancel.cancel();
      await t.pumpAndSettle();
      expect(scale().scale, 1);
      expect(t.takeException(), isNull);
    },
  );

  for (final reduce in [false, true]) {
    testWidgets('TactilePress keeps child scrolling and semantics ($reduce)', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await t.pumpWidget(
        _app(
          ListView(
            controller: scroll,
            children: [
              TactilePress(
                child: Semantics(
                  label: 'scroll-card',
                  button: true,
                  child: const SizedBox(key: _content, height: 200),
                ),
              ),
              const SizedBox(height: 1500),
            ],
          ),
          reduce: reduce,
        ),
      );
      final gesture = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      expect(
        t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        reduce ? 1 : .972,
      );
      expect(
        t.widget<AnimatedScale>(find.byType(AnimatedScale)).duration,
        reduce ? Duration.zero : const Duration(milliseconds: 110),
      );
      expect(find.bySemanticsLabel('scroll-card'), findsOneWidget);
      await gesture.moveBy(const Offset(0, -100));
      await gesture.moveBy(const Offset(0, -80));
      await gesture.up();
      await t.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      semantics.dispose();
    });
  }

  testWidgets(
    'disabled and newly reduced TactilePress never retain a pressed scale',
    (t) async {
      Widget app({bool enabled = true, bool reduce = false}) => _app(
        Center(
          child: TactilePress(
            enabled: enabled,
            child: const SizedBox(key: _content, width: 100, height: 80),
          ),
        ),
        reduce: reduce,
      );
      await t.pumpWidget(app());
      final pointer = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, .972);
      await t.pumpWidget(app(reduce: true));
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      await pointer.up();
      await t.pumpWidget(app(enabled: false));
      final disabled = await t.startGesture(t.getCenter(find.byKey(_content)));
      await t.pump();
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      await disabled.up();
      await t.pumpAndSettle();
    },
  );

  for (final kind in ['dialog', 'popup', 'confirmation', 'sheet']) {
    for (final reduce in [false, true]) {
      testWidgets(
        '$kind uses a symmetric accessible route and closes ($reduce)',
        (t) async {
          late BuildContext anchor;
          await t.pumpWidget(
            _app(
              Align(
                alignment: Alignment.topRight,
                child: Builder(
                  builder: (context) {
                    anchor = context;
                    return const SizedBox(width: 48, height: 48);
                  },
                ),
              ),
              reduce: reduce,
            ),
          );
          Widget content(BuildContext context) => SizedBox(
            key: _content,
            height: 160,
            child: TextButton(
              onPressed: () => Navigator.pop(context, 'closed'),
              child: const Text('close'),
            ),
          );
          late Future<Object?> result;
          switch (kind) {
            case 'dialog':
              result = showGlassDialog<String>(
                context: anchor,
                builder: content,
              );
            case 'popup':
              result = showGlassPopupMenu<String>(
                context: anchor,
                builder: content,
              );
            case 'sheet':
              result = showGlassSheet<String>(
                context: anchor,
                builder: content,
              );
            case 'confirmation':
              result = showGlassConfirmation(
                anchor,
                title: 'Confirm',
                message: 'Message',
                confirm: 'Yes',
              );
          }
          await t.pump();
          final target = kind == 'confirmation'
              ? find.text('Confirm')
              : find.byKey(_content);
          final route = ModalRoute.of(t.element(target))!;
          expect(
            route.transitionDuration,
            reduce ? Duration.zero : XingchenMotion.emphasized,
          );
          expect(route.reverseTransitionDuration, route.transitionDuration);
          if (reduce) {
            await t.pumpAndSettle();
            expect(route.animation!.value, 1);
          } else {
            await t.pump(const Duration(milliseconds: 160));
            final midpoint = route.animation!.value;
            expect(midpoint, closeTo(.5, .02));
            if (kind == 'sheet') {
              final style =
                  (route as ModalBottomSheetRoute).sheetAnimationStyle!;
              expect(
                style.curve!.transform(.5),
                closeTo(GlassMorphSpring.expand.curve.transform(.5), .0001),
              );
              expect(
                style.reverseCurve!.transform(.5),
                closeTo(
                  GlassMorphSpring.returnSpring.curve.transform(.5),
                  .0001,
                ),
              );
            } else {
              final scale = t.widget<ScaleTransition>(
                find
                    .ancestor(
                      of: target,
                      matching: find.byType(ScaleTransition),
                    )
                    .first,
              );
              final fade = t.widget<FadeTransition>(
                find
                    .ancestor(of: target, matching: find.byType(FadeTransition))
                    .first,
              );
              final progress =
                  (kind == 'popup'
                          ? GlassMorphSpring.popupOpen
                          : GlassMorphSpring.expand)
                      .curve
                      .transform(midpoint);
              expect(scale.scale.value, closeTo(.94 + .06 * progress, .0001));
              expect(
                fade.opacity.value,
                closeTo(GlassMorphSpring.opacity(progress), .0001),
              );
              expect(
                find.descendant(
                  of: find.byType(GlassPopup),
                  matching: find.byType(TweenAnimationBuilder<double>),
                ),
                findsNothing,
              );
            }
            await t.pumpAndSettle();
            final settled = t.getRect(find.byType(GlassSurface));
            Navigator.of(t.element(target))
                .pop(kind == 'confirmation' ? true : 'closed');
            await t.pump();
            await t.pump(const Duration(milliseconds: 160));
            expect(route.animation!.value, closeTo(midpoint, .02));
            final leaving = t.getTopLeft(find.byType(GlassSurface));
            final closingSpring = kind == 'popup'
                ? GlassMorphSpring.popupClose
                : GlassMorphSpring.returnSpring;
            final progress = closingSpring.curve.transform(
              route.animation!.value,
            );
            if (kind == 'sheet') {
              final height = MediaQuery.sizeOf(t.element(target)).height;
              expect(
                leaving.dy,
                closeTo(height - (height - settled.top) * progress, .1),
              );
            } else {
              final scale = t.widget<ScaleTransition>(
                find
                    .ancestor(
                      of: target,
                      matching: find.byType(ScaleTransition),
                    )
                    .first,
              );
              expect(scale.scale.value, closeTo(.94 + .06 * progress, .0001));
              final anchor = kind == 'popup'
                  ? settled.topRight
                  : settled.center;
              final expected =
                  anchor + (settled.topLeft - anchor) * scale.scale.value;
              expect(leaving.dx, closeTo(expected.dx, .1));
              expect(leaving.dy, closeTo(expected.dy, .1));
            }
          }
          if (reduce) {
            Navigator.of(t.element(target))
                .pop(kind == 'confirmation' ? true : 'closed');
          }
          await t.pumpAndSettle();
          expect(await result, kind == 'confirmation' ? true : 'closed');
          expect(find.byType(GlassSurface), findsNothing);
          expect(t.takeException(), isNull);
        },
      );
    }
  }

  for (final reduce in [false, true]) {
    testWidgets(
      'dock spring overshoots gently and settles without alpha assertions ($reduce)',
      (t) async {
        late StateSetter update;
        var selected = 0;
        await t.pumpWidget(
          _app(
            Center(
              child: SizedBox(
                width: 400,
                height: 64,
                child: StatefulBuilder(
                  builder: (_, setState) {
                    update = setState;
                    return OriginLiquidDock(
                      selected: selected,
                      onSelect: (_) {},
                      pages: const [
                        (title: 'one', icon: Icons.home),
                        (title: 'two', icon: Icons.movie),
                        (title: 'three', icon: Icons.tv),
                        (title: 'four', icon: Icons.person),
                      ],
                    );
                  },
                ),
              ),
            ),
            reduce: reduce,
          ),
        );
        update(() => selected = 1);
        await t.pump();
        final positions = <double>[];
        for (var frame = 0; frame < 16; frame++) {
          await t.pump(const Duration(milliseconds: 16));
          final indicator = t.widget<Positioned>(
            find
                .descendant(
                  of: find.byType(OriginLiquidDock),
                  matching: find.byWidgetPredicate(
                    (w) => w is Positioned && w.width != null,
                  ),
                )
                .first,
          );
          positions.add(indicator.left!);
          expect(t.takeException(), isNull);
        }
        await t.pumpAndSettle();
        // 400px minus dock padding => four slots of 98px, plus 2px inset.
        if (!reduce) expect(positions.reduce(math.max), greaterThan(100));
        expect(
          DefaultTextStyle.of(t.element(find.text('two'))).style.fontWeight,
          FontWeight.w600,
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Android predictive back follows progress, cancels and commits with PopScope',
    (t) async {
      late BuildContext root;
      await t.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              root = context;
              return const Text('home');
            },
          ),
          platform: TargetPlatform.android,
        ),
      );
      late StateSetter update;
      var canPop = false;
      Navigator.of(root).push(
        MaterialPageRoute<void>(
          builder: (_) => StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return PopScope(
                canPop: canPop,
                child: const Scaffold(body: Text('detail')),
              );
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      final route = ModalRoute.of(t.element(find.text('detail')))!;
      Future<void> event(String method, [double? progress]) async {
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.backGesture.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(
              method,
              progress == null
                  ? null
                  : <String, Object>{
                      'touchOffset': <double>[1, 250],
                      'progress': progress,
                      'swipeEdge': 0,
                    },
            ),
          ),
          (_) {},
        );
      }

      await event('startBackGesture', 0);
      expect(route.popGestureInProgress, isFalse);
      await event('cancelBackGesture');
      update(() => canPop = true);
      await t.pump();
      await event('startBackGesture', 0);
      await event('updateBackGestureProgress', .4);
      await t.pump();
      expect(route.popGestureInProgress, isTrue);
      expect(route.animation!.value, closeTo(.6, .001));
      await event('cancelBackGesture');
      await t.pumpAndSettle();
      expect(find.text('detail'), findsOneWidget);
      expect(route.animation!.value, 1);
      await event('startBackGesture', 0);
      await event('updateBackGestureProgress', .8);
      await event('commitBackGesture');
      await t.pumpAndSettle();
      expect(find.text('detail'), findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'dialog retains inherited themes, custom frame and barrier options',
    (t) async {
      late BuildContext anchor;
      await t.pumpWidget(
        _app(
          Theme(
            data: ThemeData.dark(),
            child: Builder(
              builder: (context) {
                anchor = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      showGlassDialog<void>(
        context: anchor,
        barrierDismissible: false,
        hasGlassSurface: true,
        builder: (context) => const Dialog(child: Text('custom-dialog')),
      );
      await t.pumpAndSettle();
      final context = t.element(find.text('custom-dialog'));
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(find.byType(GlassDialogFrame), findsNothing);
      final route = ModalRoute.of(context)!;
      expect(route.barrierDismissible, isFalse);
      expect(route.barrierColor, const Color(0x66071328));
      Navigator.of(context).pop();
      await t.pumpAndSettle();
    },
  );

  testWidgets('dialog keeps keyboard traversal inside the modal', (t) async {
    final first = FocusNode();
    final last = FocusNode();
    addTearDown(first.dispose);
    addTearDown(last.dispose);
    late BuildContext anchor;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            anchor = context;
            return TextButton(onPressed: () {}, child: const Text('outside'));
          },
        ),
      ),
    );
    showGlassDialog<void>(
      context: anchor,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            focusNode: first,
            onPressed: () {},
            child: const Text('first'),
          ),
          TextButton(
            focusNode: last,
            onPressed: () {},
            child: const Text('last'),
          ),
        ],
      ),
    );
    await t.pumpAndSettle();
    last.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(first.hasFocus, isTrue);
    Navigator.of(t.element(find.text('first'))).pop();
    await t.pumpAndSettle();
  });

  testWidgets('iOS edge swipe keeps Hero and PopScope route behavior', (
    t,
  ) async {
    late BuildContext root;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            root = context;
            return const Hero(tag: 'motion-hero', child: Text('home'));
          },
        ),
        platform: TargetPlatform.iOS,
      ),
    );
    var canPop = false;
    late StateSetter update;
    Navigator.of(root).push(
      MaterialPageRoute<void>(
        builder: (_) => StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return PopScope(
              canPop: canPop,
              child: const Scaffold(
                body: Hero(tag: 'motion-hero', child: Text('detail')),
              ),
            );
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    final context = t.element(find.text('detail'));
    final route = ModalRoute.of(context)!;
    expect(route.popGestureEnabled, isFalse);
    await t.dragFrom(const Offset(1, 250), const Offset(650, 0));
    await t.pumpAndSettle();
    expect(find.text('detail'), findsOneWidget);
    update(() => canPop = true);
    await t.pump();
    expect(route.popGestureEnabled, isTrue);
    final gesture = await t.startGesture(const Offset(1, 250));
    await gesture.moveBy(const Offset(50, 0));
    await gesture.moveBy(const Offset(450, 0));
    await t.pump();
    expect(route.popGestureInProgress, isTrue);
    await gesture.up();
    await t.pumpAndSettle();
    expect(find.text('detail'), findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('global theme aligns fields, surfaces and buttons ($dark)', (
      t,
    ) async {
      t.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      await t.pumpWidget(const SwApp());
      await t.pumpAndSettle();
      final theme = Theme.of(t.element(find.byType(MainPage)));
      expect(theme.brightness, dark ? Brightness.dark : Brightness.light);
      final input = theme.inputDecorationTheme;
      expect(
        (input.enabledBorder! as OutlineInputBorder).borderRadius,
        BorderRadius.circular(14),
      );
      expect(
        input.contentPadding,
        const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      );
      expect(input.focusedBorder!.borderSide.color, theme.colorScheme.primary);
      expect(theme.appBarTheme.scrolledUnderElevation, 0);
      expect(theme.appBarTheme.backgroundColor, Colors.transparent);
      expect(theme.appBarTheme.titleTextStyle, isNull);
      expect(theme.cardTheme.elevation, 0);
      expect(
        theme.filledButtonTheme.style!.minimumSize!.resolve({}),
        const Size(64, 48),
      );
      expect(
        theme.outlinedButtonTheme.style!.minimumSize!.resolve({}),
        const Size(64, 48),
      );
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ]) {
        expect(
          theme.pageTransitionsTheme.builders[platform],
          isA<XingchenPageTransitionsBuilder>(),
        );
      }
      expect(find.byType(TactilePress), findsWidgets);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('TactilePress survives unmount while pointer is still down', (
    t,
  ) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, visible, _) => visible
              ? const Center(
                  child: TactilePress(child: SizedBox(width: 120, height: 60)),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
    final gesture = await t.startGesture(
      t.getCenter(find.byType(TactilePress)),
    );
    await t.pump();
    show.value = false;
    await t.pumpAndSettle();
    await gesture.up();
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('AppBar title inherits local foregroundColor over base theme', (
    t,
  ) async {
    await t.pumpWidget(const SwApp());
    await t.pumpAndSettle();
    final appTheme = Theme.of(t.element(find.byType(MainPage)));
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme,
        home: Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('相册照片'),
          ),
        ),
      ),
    );
    await t.pump();
    final style = DefaultTextStyle.of(t.element(find.text('相册照片'))).style;
    expect(style.color, Colors.white);
  });
}

import 'dart:math' as math;

// Keep the framework route gesture implementation without adding a dependency.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart'
    show CupertinoPageTransition, CupertinoRouteTransitionMixin;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;
import 'package:material_ui/material_ui.dart';

/// Shared motion tokens. Always resolve durations at the point of use.
abstract final class XingchenMotion {
  static const instant = Duration.zero;
  static const quick = Duration(milliseconds: 140);
  static const standard = Duration(milliseconds: 240);
  static const emphasized = Duration(milliseconds: 320);

  static const fluidCurve = Cubic(0.22, 1.0, 0.36, 1.0);
  static const exitCurve = Cubic(0.4, 0.0, 1.0, 1.0);
  static const Curve springCurve = _BoundedSpringCurve();

  static Duration duration(BuildContext context, Duration value) =>
      MediaQuery.disableAnimationsOf(context) ? instant : value;

  /// Paired springs preserve the spatial path; only opacity is clamped.
  static Widget fadeScale(
    BuildContext context,
    Animation<double> animation,
    Widget child, {
    Alignment alignment = Alignment.center,
    GlassMorphSpring openSpring = GlassMorphSpring.expand,
    GlassMorphSpring closeSpring = GlassMorphSpring.returnSpring,
  }) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return _GlassMotionTransition(
      animation: animation,
      alignment: alignment,
      openSpring: openSpring,
      closeSpring: closeSpring,
      child: child,
    );
  }
}

/// BiliPai GlassMorphSprings, expressed as mass-one Flutter springs.
class GlassMorphSpring {
  const GlassMorphSpring({required this.dampingRatio, required double response})
    : assert(dampingRatio > 0 && dampingRatio < double.infinity),
      assert(response > 0 && response < double.infinity),
      _response = response,
      _stiffness = null;

  const GlassMorphSpring.withStiffness({
    required this.dampingRatio,
    required double stiffness,
  }) : assert(dampingRatio > 0 && dampingRatio < double.infinity),
       assert(stiffness > 0 && stiffness < double.infinity),
       _response = null,
       _stiffness = stiffness;

  final double dampingRatio;
  final double? _response;
  final double? _stiffness;

  static const expand = GlassMorphSpring(dampingRatio: .76, response: .38);
  static const returnSpring = GlassMorphSpring(
    dampingRatio: .76,
    response: .36,
  );
  static const popupOpen = GlassMorphSpring.withStiffness(
    dampingRatio: .754,
    stiffness: 400,
  );
  static const popupClose = GlassMorphSpring.withStiffness(
    dampingRatio: .80,
    stiffness: 165,
  );
  static const dockSlide = GlassMorphSpring(dampingRatio: .80, response: .32);

  double get response => _response ?? 2 * math.pi / math.sqrt(_stiffness!);
  SpringDescription get description {
    final stiffness =
        _stiffness ?? math.pow(2 * math.pi / response, 2).toDouble();
    return SpringDescription(
      mass: 1,
      stiffness: stiffness,
      damping: 2 * dampingRatio * math.sqrt(stiffness),
    );
  }

  Curve get curve => _GlassMorphCurve(this);

  /// Spring transforms may overshoot; opacity must always stay within [0, 1].
  static double opacity(double progress) => progress.clamp(0.0, 1.0);
}

class _GlassMorphCurve extends Curve {
  _GlassMorphCurve(GlassMorphSpring spring)
    : _simulation = SpringSimulation(spring.description, 0, 1, 0);

  final SpringSimulation _simulation;
  // One shared simulation window preserves the response/stiffness differences
  // between presets when sampling into a finite route duration.
  static const _settleTime = .8;

  @override
  double transformInternal(double t) =>
      _simulation.x(t * _settleTime) / _simulation.x(_settleTime);
}

class _ClampedOpacity extends Animation<double>
    with AnimationWithParentMixin<double> {
  _ClampedOpacity(this.parent);
  @override
  final Animation<double> parent;
  @override
  double get value => GlassMorphSpring.opacity(parent.value);
}

class _GlassMotionTransition extends StatefulWidget {
  const _GlassMotionTransition({
    required this.animation,
    required this.alignment,
    required this.openSpring,
    required this.closeSpring,
    required this.child,
  });
  final Animation<double> animation;
  final Alignment alignment;
  final GlassMorphSpring openSpring, closeSpring;
  final Widget child;

  @override
  State<_GlassMotionTransition> createState() => _GlassMotionTransitionState();
}

class _GlassMotionTransitionState extends State<_GlassMotionTransition> {
  late CurvedAnimation _progress;

  void _bind() {
    _progress = CurvedAnimation(
      parent: widget.animation,
      curve: widget.openSpring.curve,
      reverseCurve: widget.closeSpring.curve,
    );
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(_GlassMotionTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation ||
        widget.openSpring != oldWidget.openSpring ||
        widget.closeSpring != oldWidget.closeSpring) {
      _progress.dispose();
      _bind();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    child: RepaintBoundary(child: widget.child),
    builder: (context, child) {
      // The physical spring has settled by the final fifth of the route.
      // Hold the endpoint so tiny tail oscillations cannot repaint the glass.
      final Animation<double> progress = widget.animation.value >= .8
          ? const AlwaysStoppedAnimation(1)
          : _progress;
      return FadeTransition(
        opacity: _ClampedOpacity(progress),
        child: ScaleTransition(
          scale: progress.drive(Tween(begin: .94, end: 1.0)),
          alignment: widget.alignment,
          child: child,
        ),
      );
    },
  );
}

/// Plays once per mounted item; delay is capped so long lists settle promptly.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
  });
  final int index;
  final Widget child;
  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final _delay = widget.index.clamp(0, 5) * 35;
  late final _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 260 + _delay),
  );
  late final _progress = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _delay / (260 + _delay),
      1,
      curve: XingchenMotion.fluidCurve,
    ),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _progress,
      child: AnimatedBuilder(
        animation: _progress,
        child: RepaintBoundary(child: widget.child),
        builder: (context, child) => Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(0, 10 * (1 - _progress.value), 0, 1)
            ..scaleByDouble(
              .985 + .015 * _progress.value,
              .985 + .015 * _progress.value,
              1,
              1,
            ),
          child: child,
        ),
      ),
    );
  }
}

/// The target text is always available immediately, including the first frame.
class AnimatedCountText extends StatefulWidget {
  const AnimatedCountText({
    super.key,
    required this.count,
    this.style,
    this.formatter,
    this.textAlign,
  });
  final int count;
  final TextStyle? style;
  final String Function(int)? formatter;
  final TextAlign? textAlign;
  @override
  State<AnimatedCountText> createState() => _AnimatedCountTextState();
}

class _AnimatedCountTextState extends State<AnimatedCountText>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _controller.value = 1;
  }

  @override
  void didUpdateWidget(AnimatedCountText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = (widget.style ?? DefaultTextStyle.of(context).style);
    final text = Text(
      widget.formatter?.call(widget.count) ?? '${widget.count}',
      key: ValueKey(widget.count),
      textAlign: widget.textAlign,
      style: style.copyWith(
        fontFeatures: [
          ...?style.fontFeatures,
          const FontFeature.tabularFigures(),
        ],
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return text;
    return AnimatedBuilder(
      animation: _controller,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: XingchenMotion.fluidCurve,
        switchOutCurve: XingchenMotion.fluidCurve,
        child: text,
      ),
      builder: (_, child) => Transform.scale(
        scale: 1 + .10 * math.sin(math.pi * _controller.value),
        child: child,
      ),
    );
  }
}

class _BoundedSpringCurve extends Curve {
  const _BoundedSpringCurve();

  // Critical damping avoids overshoot; normalization makes both ends exact.
  static final _spring = SpringSimulation(
    const SpringDescription(mass: 1, stiffness: 320, damping: 35.77708764),
    0,
    1,
    0,
  );
  static final _end = _spring.x(.42);

  @override
  double transformInternal(double t) =>
      (_spring.x(t * .42) / _end).clamp(0.0, 1.0);
}

class XingchenPageTransitionsBuilder extends PageTransitionsBuilder {
  const XingchenPageTransitionsBuilder();

  @override
  Duration get transitionDuration => XingchenMotion.standard;

  @override
  Duration get reverseTransitionDuration => XingchenMotion.standard;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final platform = Theme.of(context).platform;
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      // Retain Flutter's edge-swipe detector and PopScope eligibility checks.
      // Only replace the Cupertino visual wrapper, never its gesture controller.
      final native = CupertinoRouteTransitionMixin.buildPageTransitions<T>(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
      if (native is CupertinoPageTransition) child = native.child;
    }
    final curve = route.popGestureInProgress
        ? Curves.linear
        : XingchenMotion.fluidCurve;
    final primary = animation.drive(CurveTween(curve: curve));
    final secondary = secondaryAnimation.drive(CurveTween(curve: curve));
    final transition = SlideTransition(
      position: _PageSlide(
        first: primary.drive(
          Tween(begin: const Offset(.08, 0), end: Offset.zero),
        ),
        next: secondary.drive(
          Tween(begin: Offset.zero, end: const Offset(-.03, 0)),
        ),
      ),
      child: FadeTransition(
        opacity: animation.drive(
          CurveTween(curve: Interval(0, .45, curve: curve)),
        ),
        child: RepaintBoundary(child: child),
      ),
    );
    return platform == TargetPlatform.android
        ? _AndroidBackGesture(route: route, child: transition)
        : transition;
  }
}

class _PageSlide extends CompoundAnimation<Offset> {
  _PageSlide({required super.first, required super.next});
  @override
  Offset get value => first.value + next.value;
}

// Forward Android's predictive-back channel to the public route API. The route
// owns cancellation, PopScope, and Navigator gesture lifetime, as on Flutter's
// native predictive transition; only the visual path is supplied above.
class _AndroidBackGesture extends StatefulWidget {
  const _AndroidBackGesture({required this.route, required this.child});
  final PageRoute<dynamic> route;
  final Widget child;
  @override
  State<_AndroidBackGesture> createState() => _AndroidBackGestureState();
}

class _AndroidBackGestureState extends State<_AndroidBackGesture>
    with WidgetsBindingObserver {
  bool _active = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (event.isButtonEvent ||
        !widget.route.isCurrent ||
        !widget.route.popGestureEnabled) {
      return false;
    }
    _active = true;
    widget.route.handleStartBackGesture(progress: 1 - event.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    if (_active) {
      widget.route.handleUpdateBackGestureProgress(
        progress: 1 - event.progress,
      );
    }
  }

  @override
  void handleCancelBackGesture() {
    if (!_active) return;
    _active = false;
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    if (!_active) return;
    _active = false;
    widget.route.handleCommitBackGesture();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Pointer feedback only: the child keeps ownership of gestures and semantics.
class TactilePress extends StatefulWidget {
  const TactilePress({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = .972,
  }) : assert(pressedScale > 0 && pressedScale <= 1);

  final Widget child;
  final bool enabled;
  final double pressedScale;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  int? _pointer;
  Offset? _origin;
  bool _pressed = false;

  void _reset() {
    _pointer = null;
    _origin = null;
    if (!_pressed) return;
    _pressed = false;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pointer = null;
    _origin = null;
    _pressed = false;
    super.dispose();
  }

  @override
  void didUpdateWidget(TactilePress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _reset();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _reset();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (!mounted || !enabled || _pointer != null) return;
        _pointer = event.pointer;
        _origin = event.position;
        setState(() => _pressed = true);
      },
      onPointerMove: (event) {
        if (event.pointer == _pointer &&
            (event.position - _origin!).distance > 10) {
          _reset();
        }
      },
      onPointerUp: (event) {
        if (event.pointer == _pointer) _reset();
      },
      onPointerCancel: (event) {
        if (event.pointer == _pointer) _reset();
      },
      child: AnimatedScale(
        scale: enabled && _pressed ? widget.pressedScale : 1,
        duration: XingchenMotion.duration(
          context,
          const Duration(milliseconds: 110),
        ),
        curve: XingchenMotion.fluidCurve,
        child: widget.child,
      ),
    );
  }
}

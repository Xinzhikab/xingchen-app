import 'package:flutter/material.dart';

@immutable
class PlayerInteractionOptions {
  const PlayerInteractionOptions({
    this.sensitivity = 1,
    this.doubleTapSeconds = 10,
    this.holdRate = 2,
  }) : assert(sensitivity > 0 && sensitivity <= 5),
       assert(doubleTapSeconds > 0 && doubleTapSeconds <= 120),
       assert(holdRate > 0 && holdRate <= 5);

  final double sensitivity;
  final double doubleTapSeconds;
  final double holdRate;
}

/// Input only. The owner applies playback changes through the room protocol.
class PlayerInteractionSurface extends StatefulWidget {
  const PlayerInteractionSurface({
    super.key,
    required this.child,
    required this.options,
    required this.playbackRate,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.onSeekBy,
    required this.onRate,
    required this.onBrightness,
    required this.onVolume,
    required this.onFullscreen,
    required this.onZoom,
    required this.onTap,
    this.portrait = false,
    this.isLive = false,
    this.enabled = true,
    this.temporaryRateEnabled = true,
    this.zoom = 1,
    this.onHoldStart,
    this.onHoldEnd,
  });

  final Widget child;
  final PlayerInteractionOptions options;
  final double playbackRate;
  final VoidCallback onSeekStart;
  final ValueChanged<double> onSeekUpdate;
  final ValueChanged<bool> onSeekEnd;
  final ValueChanged<double> onSeekBy;
  final ValueChanged<double> onRate;
  final ValueChanged<double> onBrightness;
  final ValueChanged<double> onVolume;
  final VoidCallback onFullscreen;
  final ValueChanged<double> onZoom;
  final VoidCallback onTap;
  final bool portrait;
  final bool isLive;
  final bool enabled;
  final bool temporaryRateEnabled;
  final double zoom;
  final ValueChanged<double>? onHoldStart;
  final VoidCallback? onHoldEnd;

  @override
  State<PlayerInteractionSurface> createState() =>
      _PlayerInteractionSurfaceState();
}

enum _Drag { pending, seek, brightness, volume, fullscreen, zoom }

class _PlayerInteractionSurfaceState extends State<PlayerInteractionSurface>
    with WidgetsBindingObserver {
  Offset _start = Offset.zero;
  Offset _travel = Offset.zero;
  Offset _doubleTap = Offset.zero;
  Size _size = Size.zero;
  _Drag _drag = _Drag.pending;
  double? _rateBeforeHold;
  double _zoomStart = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _restoreRate() {
    final rate = _rateBeforeHold;
    _rateBeforeHold = null;
    if (rate != null) {
      if (widget.onHoldEnd != null) {
        widget.onHoldEnd!();
      } else {
        widget.onRate(rate);
      }
    }
  }

  void _cancel() {
    if (_drag == _Drag.seek) widget.onSeekEnd(true);
    _drag = _Drag.pending;
    _restoreRate();
  }

  @override
  void didUpdateWidget(PlayerInteractionSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.enabled && oldWidget.enabled) ||
        widget.isLive != oldWidget.isLive) {
      _cancel();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancel();
    super.dispose();
  }

  void _update(ScaleUpdateDetails details) {
    if (details.pointerCount > 1) {
      if (_drag == _Drag.seek) widget.onSeekEnd(true);
      _restoreRate();
      _drag = _Drag.zoom;
      widget.onZoom((_zoomStart * details.scale).clamp(0.5, 3));
      return;
    }
    if (_drag == _Drag.zoom) return;
    _travel += details.focalPointDelta;
    if (_drag == _Drag.pending) {
      if (_travel.distance < 8) return;
      if (_travel.dx.abs() > _travel.dy.abs()) {
        if (widget.isLive) return;
        _drag = _Drag.seek;
        widget.onSeekStart();
      } else if (widget.portrait && _start.dy > _size.height * 0.8) {
        // Reserve upward drags from the bottom strip for entering fullscreen.
        _drag = _Drag.fullscreen;
      } else {
        _drag = _start.dx < _size.width / 2 ? _Drag.brightness : _Drag.volume;
      }
    }
    final delta = details.focalPointDelta;
    switch (_drag) {
      case _Drag.seek:
        widget.onSeekUpdate(delta.dx * widget.options.sensitivity);
      case _Drag.brightness:
        widget.onBrightness(
          -delta.dy / _size.height * widget.options.sensitivity,
        );
      case _Drag.volume:
        widget.onVolume(-delta.dy / _size.height * widget.options.sensitivity);
      case _Drag.pending || _Drag.fullscreen || _Drag.zoom:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _size = constraints.biggest;
      if (!widget.enabled) return widget.child;
      return Listener(
        onPointerCancel: (_) => _cancel(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTapDown: (details) => _doubleTap = details.localPosition,
          onDoubleTap: widget.isLive
              ? null
              : () => widget.onSeekBy(
                  widget.options.doubleTapSeconds *
                      (_doubleTap.dx < _size.width / 2 ? -1 : 1),
                ),
          onLongPressStart: widget.isLive || !widget.temporaryRateEnabled
              ? null
              : (_) {
                  _rateBeforeHold = widget.playbackRate;
                  (widget.onHoldStart ?? widget.onRate)(
                    widget.options.holdRate,
                  );
                },
          onLongPressEnd: (_) => _restoreRate(),
          onLongPressCancel: _restoreRate,
          onScaleStart: (details) {
            _zoomStart = widget.zoom;
            _start = details.localFocalPoint;
            _travel = Offset.zero;
            _drag = _Drag.pending;
          },
          onScaleUpdate: _update,
          onScaleEnd: (_) {
            if (_drag == _Drag.seek) widget.onSeekEnd(false);
            if (_drag == _Drag.fullscreen && _travel.dy < -60) {
              widget.onFullscreen();
            }
            _drag = _Drag.pending;
          },
          child: widget.child,
        ),
      );
    },
  );
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/services/platform/display_mode_service.dart';

/// Place above Scaffold to measure the window without keyboard insets.
class VideoSystemBars extends StatefulWidget {
  const VideoSystemBars({
    super.key,
    required this.fullscreen,
    required this.isPip,
    required this.child,
  });

  final bool fullscreen;
  final bool isPip;
  final Widget child;

  @override
  State<VideoSystemBars> createState() => _VideoSystemBarsState();
}

class _VideoSystemBarsState extends State<VideoSystemBars>
    with RouteAware, WidgetsBindingObserver {
  Timer? _restore;
  bool _keyboardOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _refresh() {
    _restore?.cancel();
    // Android limits immersive mode changes for one second after IME dismissal.
    _restore = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && _visible && !widget.isPip && !_keyboardOpen) {
        DisplayModeService.refresh(this);
      }
    });
  }

  @override
  void didChangeMetrics() {
    final open = View.of(context).viewInsets.bottom > 0;
    if (_keyboardOpen && !open) _refresh();
    _keyboardOpen = open;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  PageRoute<void>? _route;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void> && !identical(route, _route)) {
      rootRouteObserver.unsubscribe(this);
      _route = route;
      _visible = route.isCurrent;
      rootRouteObserver.subscribe(this, route);
    }
    _sync();
  }

  @override
  void didUpdateWidget(covariant VideoSystemBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didPushNext() => _setVisible(false);

  @override
  void didPopNext() => _setVisible(true);

  @override
  void didPop() => _setVisible(false);

  void _setVisible(bool visible) {
    _visible = visible;
    _sync();
  }

  void _sync() {
    if (!_visible || _route?.isActive == false) {
      unawaited(DisplayModeService.releaseSystemBars(this));
    } else if (!widget.isPip) {
      // PiP keeps the full-window preference until its original metrics return.
      final landscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      unawaited(
        DisplayModeService.setSystemBarsHidden(
          owner: this,
          hidden: widget.fullscreen || landscape,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restore?.cancel();
    rootRouteObserver.unsubscribe(this);
    unawaited(DisplayModeService.releaseSystemBars(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final portrait =
        !widget.fullscreen &&
        !widget.isPip &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final brightness = Theme.of(context).brightness;
    final lightTheme = brightness == Brightness.light;
    final style = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: lightTheme ? Brightness.dark : Brightness.light,
      statusBarBrightness: lightTheme ? Brightness.light : Brightness.dark,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: lightTheme
          ? Brightness.dark
          : Brightness.light,
      systemNavigationBarContrastEnforced: false,
    );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // Keep the player subtree in the same slot in every window mode.
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            // Paint last so SystemChrome's layer lookup sees this style first.
            child: portrait
                ? AnnotatedRegion<SystemUiOverlayStyle>(
                    value: style,
                    child: const SizedBox.expand(),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}

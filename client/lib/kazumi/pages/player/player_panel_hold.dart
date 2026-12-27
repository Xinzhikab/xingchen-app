import 'package:material_ui/material_ui.dart';

/// A one-shot lease that keeps the player panel visible until released.
class PlayerPanelHold {
  PlayerPanelHold({required VoidCallback onRelease}) : _onRelease = onRelease;

  VoidCallback? _onRelease;

  bool get isReleased => _onRelease == null;

  void release() {
    final onRelease = _onRelease;
    if (onRelease == null) {
      return;
    }
    _onRelease = null;
    onRelease();
  }

  void releaseSilently() {
    _onRelease = null;
  }
}

/// Release focus holds when resizing removes the input but preserves its panel.
class PlayerPanelHoldFocusRegion extends StatefulWidget {
  const PlayerPanelHoldFocusRegion({
    super.key,
    required this.acquirePlayerPanelHold,
    required this.child,
  });

  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final Widget child;

  @override
  State<PlayerPanelHoldFocusRegion> createState() =>
      _PlayerPanelHoldFocusRegionState();
}

class _PlayerPanelHoldFocusRegionState
    extends State<PlayerPanelHoldFocusRegion> {
  PlayerPanelHold? _hold;

  void _onFocusChange(bool focused) {
    if (focused) {
      _hold ??= widget.acquirePlayerPanelHold();
    } else {
      _hold?.release();
      _hold = null;
    }
  }

  @override
  void dispose() {
    _hold?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onFocusChange: _onFocusChange,
    child: widget.child,
  );
}

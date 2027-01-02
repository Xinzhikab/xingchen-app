import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/services/platform/desktop_window_config.dart';

/// Reserves space above content for native macOS window controls.
class EmbeddedNativeControlArea extends StatelessWidget {
  const EmbeddedNativeControlArea({
    super.key,
    required this.child,
    this.requireOffset = true,
  });

  final Widget child;
  final bool requireOffset;

  static double get offset =>
      Platform.isMacOS && DesktopWindowConfig.showWindowButton ? 22 : 0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: requireOffset ? offset : 0),
    child: child,
  );
}

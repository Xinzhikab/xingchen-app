import 'package:material_ui/material_ui.dart';

import 'theme_pack_controller.dart';
import 'theme_pack_manifest.dart';

class ThemePackScope extends InheritedNotifier<ThemePackController> {
  const ThemePackScope({
    super.key,
    required ThemePackController controller,
    required super.child,
  }) : super(notifier: controller);
  static ThemePackController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemePackScope>()?.notifier;
  static ResolvedThemePack resolve(
    BuildContext context, [
    Brightness? brightness,
  ]) =>
      maybeOf(context)?.resolve(brightness ?? Theme.of(context).brightness) ??
      const ResolvedThemePack();
}

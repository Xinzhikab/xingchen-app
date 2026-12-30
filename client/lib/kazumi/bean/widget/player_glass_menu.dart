import 'package:material_ui/material_ui.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

import 'kazumi_menu.dart';

const _transparentMenu = MenuStyle(
  padding: WidgetStatePropertyAll(EdgeInsets.zero),
  backgroundColor: WidgetStatePropertyAll(Colors.transparent),
  elevation: WidgetStatePropertyAll(0),
  side: WidgetStatePropertyAll(BorderSide.none),
  shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
);

class PlayerGlassMenuButton extends StatelessWidget {
  const PlayerGlassMenuButton({
    super.key,
    required this.builder,
    required this.menuChildren,
    this.onOpen,
    this.onClose,
    this.enabled = true,
    this.fromBottom = false,
  });

  final KazumiMenuBuilder builder;
  final List<Widget> menuChildren;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;
  final bool enabled;
  final bool fromBottom;

  static final _darkMenuColors = ColorScheme.fromSeed(
    seedColor: const Color(0xffa6b8f7),
    brightness: Brightness.dark,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.brightness == Brightness.dark
          ? theme
          : theme.copyWith(colorScheme: _darkMenuColors),
      child: KazumiMenuButton(
        builder: builder,
        enabled: enabled && menuChildren.isNotEmpty,
        onOpen: onOpen,
        onClose: onClose,
        style: _transparentMenu,
        menuChildren: [
          _PlayerPopup(fromBottom: fromBottom, children: menuChildren),
        ],
      ),
    );
  }
}

class PlayerGlassSubmenuButton extends StatelessWidget {
  const PlayerGlassSubmenuButton({
    super.key,
    required this.menuChildren,
    required this.child,
  });

  final List<Widget> menuChildren;
  final Widget child;

  @override
  Widget build(BuildContext context) => SubmenuButton(
    menuStyle: _transparentMenu,
    menuChildren: [_PlayerPopup(children: menuChildren)],
    child: child,
  );
}

class _PlayerPopup extends StatelessWidget {
  const _PlayerPopup({required this.children, this.fromBottom = false});

  final List<Widget> children;
  final bool fromBottom;

  @override
  Widget build(BuildContext context) {
    // Keep the rounded rim fixed while long menus scroll inside it. MenuAnchor
    // reserves 8 logical pixels on each edge of the view.
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).vertical -
        16;
    return GlassPopup(
      fromBottom: fromBottom,
      useBackdropBlur: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: height.clamp(0.0, double.infinity),
        ),
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

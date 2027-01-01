// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// OriginLiquidDock adapted to the current page index and Material tab semantics.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme_pack/theme_pack_manifest.dart';
import '../../theme_pack/theme_pack_scope.dart';
import '../../theme_pack/theme_pack_widgets.dart';
import '../motion.dart';
import 'shaders.dart';
import 'surfaces.dart';

class OriginLiquidDock extends StatefulWidget {
  const OriginLiquidDock({
    super.key,
    required this.selected,
    required this.pages,
    required this.onSelect,
  });
  static const double height = 64;

  final int selected;
  final List<({String title, IconData icon})> pages;
  final ValueChanged<int> onSelect;

  @override
  State<OriginLiquidDock> createState() => _OriginLiquidDockState();
}

class _OriginLiquidDockState extends State<OriginLiquidDock> {
  static const _icons = [
    (ThemeAssetSlot.navRoomOn, ThemeAssetSlot.navRoomOff),
    (ThemeAssetSlot.navLibraryOn, ThemeAssetSlot.navLibraryOff),
    (ThemeAssetSlot.navSourceOn, ThemeAssetSlot.navSourceOff),
    (ThemeAssetSlot.navMineOn, ThemeAssetSlot.navMineOff),
  ];

  Widget? _items;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _items = null;
  }

  @override
  void didUpdateWidget(OriginLiquidDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _items = null;
  }

  double? _touch;
  bool _dragging = false;

  void _release() => setState(() {
    _dragging = false;
    _touch = null;
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = XingchenMotion.duration(context, XingchenMotion.standard);
    final count = widget.pages.length;
    final highContrast = MediaQuery.highContrastOf(context);
    final labelStyle = DefaultTextStyle.of(context).style;
    final dark = colors.brightness == Brightness.dark;
    final pack = ThemePackScope.resolve(context);
    final background = pack.asset(ThemeAssetSlot.navBg);
    final indicator = pack.asset(ThemeAssetSlot.navIndicator);
    final indicatorColor = pack.colors['navIndicator'];
    final activeColor = pack.colors['navTextActive'] ?? colors.primary;
    final inactiveColor =
        pack.colors['navTextInactive'] ??
        (highContrast
            ? colors.onSurface
            : colors.onSurfaceVariant.withValues(alpha: .72));
    return RepaintBoundary(
      child: GlassSurface(
        radius: pack.surfaces['navRadius'] as double? ?? 32,
        borderColor: pack.surfaces['navBorderColor'] as Color?,
        backgroundOpacity: pack.surfaces['navBgOpacity'] as double?,
        background: background == null
            ? null
            : ThemePackImage(file: background),
        blurSigma: 16,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(1.0, constraints.maxWidth / count);
                double position(Offset local) =>
                    (local.dx / width - .5).clamp(0.0, count - 1.0);
                return Listener(
                  onPointerDown: (event) =>
                      setState(() => _touch = position(event.localPosition)),
                  onPointerCancel: (_) => _release(),
                  onPointerUp: (_) {
                    if (!_dragging) _release();
                  },
                  child: GestureDetector(
                    excludeFromSemantics: true,
                    onHorizontalDragStart: (details) => setState(() {
                      _dragging = true;
                      _touch = position(details.localPosition);
                    }),
                    onHorizontalDragUpdate: (details) => setState(
                      () => _touch = position(details.localPosition),
                    ),
                    onHorizontalDragCancel: _release,
                    onHorizontalDragEnd: (_) {
                      final index = _touch?.round();
                      _release();
                      if (index != null) widget.onSelect(index);
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        TweenAnimationBuilder<double>(
                          tween: Tween(
                            end: _touch ?? widget.selected.toDouble(),
                          ),
                          duration: _dragging ? Duration.zero : duration,
                          curve: GlassMorphSpring.dockSlide.curve,
                          builder: (_, value, _) => TweenAnimationBuilder<double>(
                            tween: Tween(end: _touch == null || reduce ? 0 : 1),
                            duration: XingchenMotion.duration(
                              context,
                              XingchenMotion.quick,
                            ),
                            curve: XingchenMotion.fluidCurve,
                            builder: (_, press, _) => Stack(
                              children: [
                                Positioned(
                                  top: 2 - 2 * press,
                                  bottom: 2 - 2 * press,
                                  left: width * value + 2 - press * 2,
                                  width: width - 4 + press * 4,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (_touch != null &&
                                          press > .02 &&
                                          !highContrast)
                                        GlassFilter.lens(press: press),
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                          color: indicatorColor,
                                          gradient: indicatorColor != null
                                              ? null
                                              : LinearGradient(
                                                  begin: Alignment.topLeft,
                                                  end: Alignment.bottomRight,
                                                  colors: highContrast
                                                      ? [
                                                          colors.surface,
                                                          colors.surface,
                                                        ]
                                                      : dark
                                                      ? [
                                                          Colors.white
                                                              .withValues(
                                                                alpha:
                                                                    .17 +
                                                                    .04 * press,
                                                              ),
                                                          Colors.white
                                                              .withValues(
                                                                alpha:
                                                                    .11 +
                                                                    .03 * press,
                                                              ),
                                                        ]
                                                      : [
                                                          Colors.white
                                                              .withValues(
                                                                alpha:
                                                                    .76 +
                                                                    .1 * press,
                                                              ),
                                                          Color.lerp(
                                                            Colors.white,
                                                            colors.primary,
                                                            .09,
                                                          )!.withValues(
                                                            alpha: .53,
                                                          ),
                                                        ],
                                                ),
                                          border:
                                              indicatorColor != null ||
                                                  indicator != null
                                              ? null
                                              : Border.all(
                                                  color: highContrast
                                                      ? colors.primary
                                                      : Colors.white.withValues(
                                                          alpha: dark
                                                              ? .20
                                                              : .78,
                                                        ),
                                                  width: highContrast ? 1 : .75,
                                                ),
                                        ),
                                      ),
                                      if (indicator != null)
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                          child: ThemePackImage(
                                            file: indicator,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        _items ??= RepaintBoundary(
                          child: Row(
                            children: [
                              for (final (i, page) in widget.pages.indexed)
                                Expanded(
                                  child: Semantics(
                                    button: true,
                                    selected: widget.selected == i,
                                    child: InkWell(
                                      customBorder: const StadiumBorder(),
                                      onTap: () => widget.onSelect(i),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          AnimatedScale(
                                            scale:
                                                widget.selected == i && !reduce
                                                ? 1.06
                                                : 1,
                                            duration: duration,
                                            curve: XingchenMotion.fluidCurve,
                                            child: ThemePackNavIcon(
                                              slotOn: _icons[i].$1,
                                              slotOff: _icons[i].$2,
                                              selected: widget.selected == i,
                                              fallback: Icon(
                                                page.icon,
                                                color: widget.selected == i
                                                    ? activeColor
                                                    : inactiveColor,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: AnimatedDefaultTextStyle(
                                                duration: duration,
                                                curve:
                                                    XingchenMotion.fluidCurve,
                                                style: labelStyle.copyWith(
                                                  fontSize: 12,
                                                  fontWeight:
                                                      widget.selected == i
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                  color: widget.selected == i
                                                      ? activeColor
                                                      : inactiveColor,
                                                ),
                                                child: Text(page.title),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'theme_pack_manifest.dart';
import 'theme_pack_scope.dart';

// On replacement the path stays the same but the validated File instance
// changes. Keep cache entries scoped to that installation, including resizes.
class _PackImage extends FileImage {
  const _PackImage(super.file);
  @override
  bool operator ==(Object other) =>
      other is _PackImage && identical(file, other.file);
  @override
  int get hashCode => identityHashCode(file);
}

class ThemePackImage extends StatelessWidget {
  const ThemePackImage({
    super.key,
    required this.file,
    this.fit = ThemePackFit.cover,
    this.fallback = const SizedBox.shrink(),
  });
  final File file;
  final ThemePackFit fit;
  final Widget fallback;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final width = box.hasBoundedWidth
          ? box.maxWidth
          : MediaQuery.sizeOf(context).width;
      final height = box.hasBoundedHeight
          ? box.maxHeight
          : MediaQuery.sizeOf(context).height;
      final repeat = fit == ThemePackFit.repeat;
      final boxFit = fit == ThemePackFit.cover ? BoxFit.cover : BoxFit.contain;
      if (file.path.toLowerCase().endsWith('.svg')) {
        final image = SvgPicture.file(
          file,
          fit: boxFit,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => fallback,
        );
        if (!repeat) return image;
        const tile = 112.0;
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              for (var y = 0.0; y < height; y += tile)
                for (var x = 0.0; x < width; x += tile)
                  Positioned(
                    left: x,
                    top: y,
                    width: tile,
                    height: tile,
                    child: image,
                  ),
            ],
          ),
        );
      }
      return Image(
        image: ResizeImage(
          _PackImage(file),
          width: (width * dpr).ceil().clamp(1, 2048),
          height: (height * dpr).ceil().clamp(1, 3072),
          policy: ResizeImagePolicy.fit,
        ),
        fit: repeat ? BoxFit.none : boxFit,
        repeat: repeat ? ImageRepeat.repeat : ImageRepeat.noRepeat,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      );
    },
  );
}

/// Uses the original codec so GIF, animated WebP and APNG keep every frame.
class ThemePackPlayerLoading extends StatelessWidget {
  const ThemePackPlayerLoading({
    super.key,
    required this.fallback,
    this.size = 96,
  });
  final Widget fallback;
  final double size;

  @override
  Widget build(BuildContext context) {
    final file = ThemePackScope.resolve(context)
        .asset(ThemeAssetSlot.playerLoading);
    if (file == null) return fallback;
    return SizedBox.square(
      dimension: size,
      child: file.path.toLowerCase().endsWith('.svg')
          ? SvgPicture.file(
              file,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            )
          : Image(
              image: _PackImage(file),
              gaplessPlayback: true,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class ThemePackEmptyIllustration extends StatelessWidget {
  const ThemePackEmptyIllustration({
    super.key,
    required this.fallback,
    this.size = 120,
  });
  final Widget fallback;
  final double size;

  @override
  Widget build(BuildContext context) {
    final file = ThemePackScope.resolve(context)
        .asset(ThemeAssetSlot.emptyState);
    if (file == null) return fallback;
    return SizedBox.square(
      dimension: size,
      child: ThemePackImage(
        file: file,
        fit: ThemePackFit.contain,
        fallback: fallback,
      ),
    );
  }
}

/// Only mounted by the app for the restored cold-start pack, never on theme changes.
class ThemePackSplashOverlay extends StatefulWidget {
  const ThemePackSplashOverlay({
    super.key,
    required this.child,
    this.onDismissed,
  });
  final Widget child;
  final VoidCallback? onDismissed;
  @override
  State<ThemePackSplashOverlay> createState() => _ThemePackSplashOverlayState();
}

class _ThemePackSplashOverlayState extends State<ThemePackSplashOverlay>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  bool _finished = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_finished) return;
    if (ThemePackScope.resolve(context).asset(ThemeAssetSlot.splashBg) ==
        null) {
      return;
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_controller == null) {
      _controller =
          AnimationController(
              vsync: this,
              duration: Duration(milliseconds: reduced ? 1 : 1180),
            )
            ..addStatusListener((status) {
              if (status == AnimationStatus.completed && mounted) {
                setState(() => _finished = true);
                widget.onDismissed?.call();
              }
            })
            ..forward();
    } else if (reduced) {
      _controller!.animateTo(1, duration: const Duration(milliseconds: 1));
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_finished ||
        controller == null ||
        ThemePackScope.resolve(context).asset(ThemeAssetSlot.splashBg) ==
            null) {
      return widget.child;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: FadeTransition(
            opacity: Tween<double>(begin: 1, end: 0)
                .chain(
                  CurveTween(
                    curve: const Interval(900 / 1180, 1, curve: Curves.easeOut),
                  ),
                )
                .animate(controller),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => controller.value = 1,
              child: Semantics(
                label: '启动页，点击跳过',
                button: true,
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surface,
                  child: const ThemePackBackground(
                    slot: ThemeAssetSlot.splashBg,
                    child: SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class ThemePackBackground extends StatelessWidget {
  const ThemePackBackground({
    super.key,
    required this.slot,
    required this.child,
    this.enabled = true,
  });
  final String slot;
  final Widget child;
  final bool enabled;

  Widget _background(Widget layer) {
    layer = RepaintBoundary(child: layer);
    final fullScreen =
        slot != ThemeAssetSlot.playerBg && slot != ThemeAssetSlot.chatBg;
    if (!const {
      ThemeAssetSlot.homeBg,
      ThemeAssetSlot.otherBg,
      ThemeAssetSlot.libraryBg,
      ThemeAssetSlot.sourceBg,
      ThemeAssetSlot.mineBg,
      ThemeAssetSlot.settingsBg,
      ThemeAssetSlot.playerBg,
      ThemeAssetSlot.chatBg,
      ThemeAssetSlot.splashBg,
    }.contains(slot)) {
      return layer;
    }
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, box) {
          if (!box.hasBoundedHeight) return layer;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final rawInset = View.of(context).viewInsets.bottom / dpr;
          final mqInset = MediaQuery.viewInsetsOf(context).bottom;
          final consumedInset = math.max(0.0, rawInset - mqInset);
          // Keep the image mounted and its decode size stable across keyboard frames.
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: fullScreen
                    ? math.max(
                        box.maxHeight + consumedInset,
                        MediaQuery.sizeOf(context).height,
                      )
                    : box.maxHeight + consumedInset,
                child: layer,
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pack = ThemePackScope.resolve(context);
    final file = enabled ? pack.asset(slot) : null;
    final scrim =
        pack.surfaces['scrimColor'] as Color? ??
        Theme.of(context).colorScheme.surface;
    final alpha = pack.data.scrimOpacity * scrim.a;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // Keep the content mounted when a pack adds or removes this layer.
        if (file != null)
          Positioned.fill(
            child: IgnorePointer(
              child: _background(
                DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        scrim.withValues(alpha: alpha),
                        scrim.withValues(alpha: alpha * .55),
                        scrim.withValues(alpha: alpha),
                      ],
                    ),
                  ),
                  child: ThemePackImage(
                    file: file,
                    fit: pack.data.fitFor(slot),
                  ),
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

class ThemePackNavIcon extends StatelessWidget {
  const ThemePackNavIcon({
    super.key,
    required this.slotOn,
    required this.slotOff,
    required this.selected,
    required this.fallback,
    this.size = 24,
  });
  final String slotOn, slotOff;
  final bool selected;
  final Widget fallback;
  final double size;
  @override
  Widget build(BuildContext context) {
    final file = ThemePackScope.resolve(context)
        .asset(selected ? slotOn : slotOff);
    return file == null
        ? fallback
        : SizedBox.square(
            dimension: size,
            child: ThemePackImage(
              file: file,
              fit: ThemePackFit.contain,
              fallback: fallback,
            ),
          );
  }
}

class ThemePackAvatarFrame extends StatelessWidget {
  const ThemePackAvatarFrame({
    super.key,
    required this.size,
    required this.child,
  });
  final double size;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final file = ThemePackScope.resolve(context)
        .asset(ThemeAssetSlot.avatarFrame);
    if (file == null) return child;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          child,
          Positioned.fill(
            left: -size * .1,
            top: -size * .1,
            right: -size * .1,
            bottom: -size * .1,
            child: IgnorePointer(
              child: ThemePackImage(file: file, fit: ThemePackFit.contain),
            ),
          ),
        ],
      ),
    );
  }
}

abstract final class ThemePackSurfaceDecoration {
  static BoxDecoration of(
    BuildContext context, {
    Color? color,
    double radius = 16,
  }) {
    final theme = Theme.of(context);
    final data = ThemePackScope.resolve(context).data;
    final border = data.cardBorder;
    final base = data.colors['card'] ?? color;
    final inherited = theme.cardTheme.color ?? theme.cardColor;
    return BoxDecoration(
      color:
          base?.withValues(alpha: base.a * data.cardOpacity) ??
          (data.surfaces.containsKey('cardOpacity')
              ? inherited.withValues(alpha: data.cardOpacity)
              : inherited),
      borderRadius: data.radiusForCard(radius),
      border: border == null ? null : Border.fromBorderSide(border),
    );
  }
}

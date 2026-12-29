// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// The capsule lens is adapted from ghn-ui's OriginLiquidDock.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

enum GlassShader {
  lens('kyant_capsule_lens');

  const GlassShader(this.name);
  final String name;
  static final _lensProgram = ValueNotifier<ui.FragmentProgram?>(null);
  ValueListenable<ui.FragmentProgram?> get program => _lensProgram;
  static Future<void>? _loading;

  // Headless widget tests exercise the same tint and outline without sampling
  // the framebuffer. The built-in blur remains available on regular renderers.
  static final backdropEnabled = !Platform.environment.containsKey(
    'FLUTTER_TEST',
  );

  static Future<void> preload() => _loading ??= _preload();

  static Future<void> _preload() async {
    if (!backdropEnabled || !ui.ImageFilter.isShaderFilterSupported) return;
    _lensProgram.value = await tryLoad('shaders/${lens.name}.frag');
  }

  @visibleForTesting
  static Size layoutSizeForTest(BoxConstraints constraints) {
    final candidate =
        constraints.hasBoundedWidth && constraints.hasBoundedHeight
        ? constraints.biggest
        : constraints.smallest;
    return candidate.isFinite ? candidate : constraints.smallest;
  }

  @visibleForTesting
  static Future<ui.FragmentProgram?> tryLoad(String asset) async {
    try {
      return await ui.FragmentProgram.fromAsset(asset);
    } catch (_) {
      return null;
    }
  }
}

/// Samples the framebuffer only inside the active dock capsule.
class GlassFilter extends StatelessWidget {
  const GlassFilter.lens({super.key, required this.press});

  final double press;

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: ValueListenableBuilder(
        valueListenable: GlassShader.lens.program,
        builder: (_, program, _) =>
            program == null || !ui.ImageFilter.isShaderFilterSupported
            ? const _LensPlaceholder()
            : _LensLayer(program, (press: press, dark: dark, view: view)),
      ),
    );
  }
}

Size _lensSize(BoxConstraints constraints) =>
    constraints.hasBoundedWidth && constraints.hasBoundedHeight
    ? constraints.biggest
    : constraints.smallest;

class _LensPlaceholder extends StatelessWidget {
  const _LensPlaceholder();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) =>
        SizedBox.fromSize(size: _lensSize(constraints)),
  );
}

bool _hasArea(Size size) => size.isFinite && !size.isEmpty;

typedef _LensOptions = ({double press, bool dark, ui.FlutterView view});

class _LensLayer extends LeafRenderObjectWidget {
  const _LensLayer(this.program, this.options);
  final ui.FragmentProgram program;
  final _LensOptions options;

  @override
  _RenderLens createRenderObject(BuildContext context) =>
      _RenderLens(program, options);

  @override
  void updateRenderObject(BuildContext context, _RenderLens renderObject) =>
      renderObject.configure(program, options);
}

class _RenderLens extends RenderBox {
  _RenderLens(this._program, this._options);
  ui.FragmentProgram _program;
  _LensOptions _options;
  ui.FragmentShader? _shader;
  bool _failed = false;

  void configure(ui.FragmentProgram program, _LensOptions options) {
    if (_program != program) {
      _release();
      _program = program;
      _failed = false;
    }
    _options = options;
    markNeedsPaint();
  }

  void _release() {
    layer = null;
    _shader?.dispose();
    _shader = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void performLayout() {
    // Keep the size inside the constraint interval even when one axis is
    // unbounded. Size.zero can violate a non-zero minimum on the other axis.
    final candidate =
        constraints.hasBoundedWidth && constraints.hasBoundedHeight
        ? constraints.biggest
        : constraints.smallest;
    size = candidate.isFinite ? candidate : constraints.smallest;
  }

  ui.ImageFilter? _filter() {
    final view = _options.view;
    final dpr = view.devicePixelRatio;
    final screen = view.physicalSize;
    final press = _options.press;
    if (!dpr.isFinite ||
        dpr <= 0 ||
        !_hasArea(screen) ||
        !press.isFinite ||
        press <= 0) {
      return null;
    }

    final rect = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    if (!rect.isFinite || !_hasArea(rect.size)) return null;

    final strength = press.clamp(0.0, 1.0);
    final width = rect.width * dpr;
    final height = rect.height * dpr;
    final uniforms = [
      screen.width,
      screen.height,
      rect.left * dpr,
      rect.top * dpr,
      width,
      height,
      10 * dpr * strength,
      14 * dpr * strength,
      strength,
      _options.dark ? 1.0 : 0.0,
      dpr,
    ];
    // setFloat stores float32 values. Check the scaled values before conversion.
    const maxFloat32 = 3.4028234663852886e38;
    if (width <= 0 ||
        height <= 0 ||
        uniforms.any((value) => !value.isFinite || value.abs() > maxFloat32)) {
      return null;
    }
    final shader = _shader ??= _program.fragmentShader();
    for (final (index, value) in uniforms.indexed) {
      shader.setFloat(index, value);
    }
    return ui.ImageFilter.shader(shader);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_failed ||
        !constraints.hasBoundedWidth ||
        !constraints.hasBoundedHeight ||
        size.isEmpty ||
        !size.width.isFinite ||
        !size.height.isFinite ||
        !offset.dx.isFinite ||
        !offset.dy.isFinite) {
      layer = null;
      return;
    }
    final ui.ImageFilter? filter;
    try {
      filter = _filter();
    } catch (_) {
      _failed = true;
      _release();
      return;
    }
    if (filter == null) {
      layer = null;
      return;
    }
    final backdrop = (layer ??= BackdropFilterLayer()) as BackdropFilterLayer;
    backdrop.filter = filter;
    context.pushLayer(backdrop, (_, _) {}, offset);
  }
}

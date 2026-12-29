// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// Adapted from ghn-ui's shader_loader, OriginLiquidDock and FastTopEdgeBlur.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

enum GlassShader {
  lens('kyant_capsule_lens'),
  blur('top_edge_blur'),
  mochi('mochi_metaball_glass');

  const GlassShader(this.name);
  final String name;
  static final _programs = [
    for (final _ in values) ValueNotifier<ui.FragmentProgram?>(null),
  ];
  ValueNotifier<ui.FragmentProgram?> get program => _programs[index];
  static Future<void>? _loading;

  static Future<void> preload() => _loading ??= _preload();

  static Future<void> _preload() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    await Future.wait(
      values.map((effect) async {
        if (effect != mochi && !ui.ImageFilter.isShaderFilterSupported) return;
        effect.program.value = await tryLoad('shaders/${effect.name}.frag');
      }),
    );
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

/// Clips the live framebuffer to the active lens or feathered edge.
class GlassFilter extends StatelessWidget {
  const GlassFilter.lens({super.key, required this.press}) : bottom = null;
  const GlassFilter.edge({super.key, required this.bottom}) : press = 0;
  final double press;
  final bool? bottom;

  @override
  Widget build(BuildContext context) {
    final effect = bottom == null ? GlassShader.lens : GlassShader.blur;
    final view = View.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder(
      valueListenable: effect.program,
      builder: (_, program, _) =>
          program == null || !ui.ImageFilter.isShaderFilterSupported
          ? const SizedBox.expand()
          : ClipRect(
              child: _ShaderLayer(program, (
                press: press,
                bottom: bottom,
                dark: dark,
                view: view,
              )),
            ),
    );
  }
}

typedef _Options = ({
  double press,
  bool? bottom,
  bool dark,
  ui.FlutterView view,
});

class _ShaderLayer extends LeafRenderObjectWidget {
  const _ShaderLayer(this.program, this.options);
  final ui.FragmentProgram program;
  final _Options options;

  @override
  _RenderGlassFilter createRenderObject(BuildContext context) =>
      _RenderGlassFilter(program, options);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGlassFilter renderObject,
  ) {
    renderObject.configure(program, options);
  }
}

class _RenderGlassFilter extends RenderBox {
  _RenderGlassFilter(this._program, this._options);
  ui.FragmentProgram _program;
  _Options _options;
  ui.FragmentShader? _first, _second;
  bool _failed = false;

  void configure(ui.FragmentProgram program, _Options options) {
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
    _first?.dispose();
    _second?.dispose();
    _first = _second = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing => true;
  @override
  void performLayout() => size = constraints.biggest;

  ui.ImageFilter _filter() {
    final view = _options.view;
    final dpr = view.devicePixelRatio;
    final screen = view.physicalSize;
    final rect = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    final shader = _first ??= _program.fragmentShader();
    final bottom = _options.bottom;
    if (bottom == null) {
      final press = _options.press;
      shader
        ..setFloat(0, screen.width)
        ..setFloat(1, screen.height)
        ..setFloat(2, rect.left * dpr)
        ..setFloat(3, rect.top * dpr)
        ..setFloat(4, rect.width * dpr)
        ..setFloat(5, rect.height * dpr)
        ..setFloat(6, 10 * dpr * press)
        ..setFloat(7, 14 * dpr * press)
        ..setFloat(8, press)
        ..setFloat(9, _options.dark ? 1 : 0)
        ..setFloat(10, dpr);
      return ui.ImageFilter.shader(shader);
    }
    final vertical = _second ??= _program.fragmentShader();
    for (final pass in [shader, vertical]) {
      pass
        ..setFloat(0, screen.width)
        ..setFloat(1, screen.height)
        ..setFloat(2, rect.height * dpr)
        ..setFloat(3, 5 * dpr)
        ..setFloat(4, pass == shader ? 1 : 0)
        ..setFloat(5, pass == vertical ? 1 : 0)
        ..setFloat(
          6,
          bottom ? screen.height - rect.bottom * dpr : rect.top * dpr,
        )
        ..setFloat(7, bottom ? 1 : 0);
    }
    return ui.ImageFilter.compose(
      outer: ui.ImageFilter.shader(vertical),
      inner: ui.ImageFilter.shader(shader),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_failed || size.isEmpty) return;
    late final ui.ImageFilter filter;
    try {
      filter = _filter();
    } catch (_) {
      _failed = true;
      _release();
      return;
    }
    final backdrop = (layer ??= BackdropFilterLayer()) as BackdropFilterLayer;
    backdrop.filter = filter;
    context.pushLayer(backdrop, (_, _) {}, offset);
  }
}

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/widgets.dart';

/// canvas_danmaku 0.3.4 calculates tracks from TextPainter and reads its widget
/// option only at creation. Keep the requested options for the settings sheet,
/// but recompute the effective minimum area on resize and live option changes.
class PlayerDanmakuScreen extends StatefulWidget {
  const PlayerDanmakuScreen({
    super.key,
    required this.option,
    required this.createdController,
  });
  final DanmakuOption option;
  final ValueChanged<DanmakuController> createdController;

  @override
  State<PlayerDanmakuScreen> createState() => _PlayerDanmakuScreenState();
}

class _PlayerDanmakuScreenState extends State<PlayerDanmakuScreen> {
  late DanmakuOption requested = widget.option;
  DanmakuController? canvas;
  double? height;
  late DanmakuOption effective;

  DanmakuOption fit() {
    final size = requested.fontSize.clamp(10.0, 48.0);
    final spacing = requested.lineHeight.clamp(0.1, 3.0);
    final painter = TextPainter(
      text: TextSpan(
        text: '弹幕',
        style: TextStyle(
          fontSize: size,
          height: spacing,
          fontFamily: requested.fontFamily,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final line = painter.height;
    painter.dispose();
    final h = height!;
    final minimum = h > 0 ? ((line + .01) / h).clamp(0.0, 1.0) : 1.0;
    final area = requested.area.clamp(minimum, 1.0);
    // With safeArea the library subtracts a full track at 100%, and
    // disallows bottom comments on the first two tracks.
    return requested.copyWith(
      area: area,
      safeArea:
          requested.safeArea &&
          h * area >= 3 * line &&
          (canvas == null || canvas!.viewHeight >= line),
      fontSize: size,
      opacity: requested.opacity.clamp(.1, 1.0),
      duration: requested.duration > 0 && requested.duration.isFinite
          ? requested.duration
          : 8,
      lineHeight: h >= 2 && h < line ? spacing * (h - 1) / line : spacing,
    );
  }

  void attach(DanmakuController controller) {
    canvas = controller;
    widget.createdController(
      DanmakuController(
        getOption: () => requested,
        updateOption: (option) {
          if (!mounted) return;
          requested = option;
          controller.updateOption(effective = fit());
        },
        addDanmaku: controller.addDanmaku,
        pause: controller.pause,
        resume: controller.resume,
        clear: controller.clear,
        isRunning: controller.isRunning,
        findDanmaku: controller.findDanmaku,
        findSingleDanmaku: controller.findSingleDanmaku,
        getViewWidth: controller.getViewWidth,
        getViewHeight: controller.getViewHeight,
        scrollDanmaku: controller.scrollDanmaku,
        staticDanmaku: controller.staticDanmaku,
        specialDanmaku: controller.specialDanmaku,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      if (height != constraints.maxHeight) {
        height = constraints.maxHeight;
        effective = fit();
        canvas?.updateOption(effective);
      }
      return DanmakuScreen(option: effective, createdController: attach);
    },
  );
}

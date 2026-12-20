import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:math' as math;

Future<Uint8List> screenshotBytes(
  Uint8List source, {
  required bool enabled,
}) async {
  if (!enabled) return source;
  final codec = await ui.instantiateImageCodec(source);
  try {
    final input = (await codec.getNextFrame()).image;
    try {
      final w = input.width.toDouble(), h = input.height.toDouble();
      final unit = math.min(w, h) / 360;
      final paragraph =
          (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 14 * unit))
                ..pushStyle(
                  ui.TextStyle(
                    color: const ui.Color(0xffFFFFFF),
                    fontWeight: ui.FontWeight.w600,
                  ),
                )
                ..addText('星辰'))
              .build();
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      try {
        canvas.drawImage(input, ui.Offset.zero, ui.Paint());
        paragraph.layout(ui.ParagraphConstraints(width: w));
        final box = ui.Rect.fromLTWH(
          w - paragraph.maxIntrinsicWidth - 30 * unit,
          h - paragraph.height - 20 * unit,
          paragraph.maxIntrinsicWidth + 18 * unit,
          paragraph.height + 8 * unit,
        );
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(box, ui.Radius.circular(7 * unit)),
          ui.Paint()..color = const ui.Color(0x99000000),
        );
        canvas.drawParagraph(
          paragraph,
          box.topLeft + ui.Offset(9 * unit, 4 * unit),
        );
      } finally {
        paragraph.dispose();
      }
      final picture = recorder.endRecording();
      try {
        final output = await picture.toImage(input.width, input.height);
        try {
          final data = await output.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError('截图编码失败');
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          output.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      input.dispose();
    }
  } finally {
    codec.dispose();
  }
}

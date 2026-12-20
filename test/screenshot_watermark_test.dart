import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_visual_preferences.dart';
import 'package:sw_app/player/screenshot_watermark.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('默认关闭，原图直接返回，开启后重载仍启用', () async {
    SharedPreferences.setMockInitialValues({});
    final p = AppVisualPreferences.forTesting();
    await p.load();
    expect(p.watermark.value, isFalse);
    final source = Uint8List.fromList([1, 2]);
    expect(await screenshotBytes(source, enabled: false), same(source));
    await p.setWatermark(true);
    final next = AppVisualPreferences.forTesting();
    await next.load();
    expect(next.watermark.value, isTrue);
  });
  test('合成画面仅右下角有标记，原尺寸及左上像素保留', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(640, 360);
    final source = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
    final bytes = await screenshotBytes(source, enabled: true);
    final codec = await ui.instantiateImageCodec(bytes);
    final result = (await codec.getNextFrame()).image;
    expect([result.width, result.height], [640, 360]);
    final rgba = (await result.toByteData())!.buffer.asUint8List();
    expect(rgba.take(640 * 180 * 4).every((v) => v == 255), isTrue);
    expect(rgba.skip(640 * 180 * 4).any((v) => v < 255), isTrue);
    result.dispose();
    codec.dispose();
  });
}

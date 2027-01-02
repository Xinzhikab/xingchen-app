import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/player_audio_sheet.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'DV codec classification separates Profile 5 from other DV profiles',
    () {
      expect(Media3Bridge.isDolbyVisionProfile5Codec('dvhe.05.06'), isTrue);
      expect(Media3Bridge.isDolbyVisionProfile5Codec('dvh1.08.06'), isFalse);
      expect(Media3Bridge.isDolbyVisionCodec('dva1.07.06'), isTrue);
      expect(Media3Bridge.isDolbyVisionCodec('hev1.2.4.L153'), isFalse);
    },
  );

  test('MPV Android DV routes avoid gpu-next and keep SurfaceProducer', () {
    for (final mode in [
      MpvFallbackMode.dolbyVisionProfile5,
      MpvFallbackMode.dolbyVision,
    ]) {
      final config = mpvVideoConfiguration(
        androidRenderer: 'gpu-next',
        forceSoftwareDecode: true,
        enableHardwareAcceleration: false,
        hardwareDecoder: 'no',
        fallbackMode: mode,
      );
      expect(config.vo, 'gpu');
      expect(config.hwdec, 'mediacodec-copy');
      expect(config.enableAndroidSurfaceProducer, isTrue);
      expect(config.enableHardwareAcceleration, isTrue);
    }
  });

  test('四档人声链保留 scaletempo2 且增益受限', () {
    expect(
      mpvAudioFilterChain(AudioLoudnessPreset.off),
      'scaletempo2=max-speed=8',
    );
    for (final preset in AudioLoudnessPreset.values) {
      expect(
        mpvAudioFilterChain(preset),
        startsWith('scaletempo2=max-speed=8'),
      );
      expect(preset.gainMb, inInclusiveRange(0, 1500));
    }
  });

  testWidgets('音轨与人声面板在窄屏深浅色下不溢出', (tester) async {
    final controller = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => '',
      isLocalPlayback: () => false,
    );
    controller.audioTracks.value = const [
      PlayerAudioTrack(
        groupIndex: 0,
        trackIndex: 0,
        label: '国语主音轨',
        language: 'zh',
        mimeType: 'audio/eac3',
        channels: 6,
        selected: true,
      ),
    ];
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(body: PlayerAudioSheet(controller: controller)),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('音轨与人声'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }
    await tester.binding.setSurfaceSize(null);
  });
}

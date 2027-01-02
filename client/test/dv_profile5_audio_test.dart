import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/player_audio_sheet.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/video_log.dart';

class _FakeNativePlayer extends Fake implements NativePlayer {
  _FakeNativePlayer({
    this.failOnProperty,
    this.failOnCommand,
  });

  final String? failOnProperty;
  final String? failOnCommand;
  final properties = <(String, String)>[];
  final commands = <List<String>>[];

  @override
  Future<void> get waitForPlayerInitialization async {}

  @override
  Future<void> get waitForVideoControllerInitializationIfAttached async {}

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (failOnProperty == property) {
      throw StateError('property failed');
    }
    properties.add((property, value));
  }

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    if (failOnCommand != null && args.contains(failOnCommand)) {
      throw StateError('command failed');
    }
    commands.add(List<String>.from(args));
  }
}

class _FakePlayer extends Fake implements Player {
  _FakePlayer(this.native);

  final _FakeNativePlayer native;
  int openCalls = 0;

  @override
  NativePlayer get platform => native;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    openCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'DV codec classification separates Profile 5 from other DV profiles',
    () {
      expect(Media3Bridge.isDolbyVisionProfile5Codec('dvhe.05.06'), isTrue);
      expect(Media3Bridge.isDolbyVisionProfile5Codec('dvc1.05.06'), isTrue);
      expect(Media3Bridge.isDolbyVisionProfile5Codec('dvh1.08.06'), isFalse);
      expect(Media3Bridge.isDolbyVisionCodec('dva1.07.06'), isTrue);
      expect(Media3Bridge.isDolbyVisionCodec('hev1.2.4.L153'), isFalse);
      expect(Media3Bridge.isDolbyVisionCodec('vp09.00.10.08'), isFalse);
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

  test('四档人声链保留 scaletempo2 且仅使用 Android libmpv 已编译的 equalizer 滤镜', () {
    expect(
      mpvAudioFilterChain(AudioLoudnessPreset.off),
      'scaletempo2=max-speed=8',
    );
    for (final preset in AudioLoudnessPreset.values) {
      final chain = mpvAudioFilterChain(preset);
      expect(chain, startsWith('scaletempo2=max-speed=8'));
      if (preset != AudioLoudnessPreset.off) {
        const prefix = 'scaletempo2=max-speed=8,lavfi=[';
        expect(chain, startsWith(prefix));
        expect(chain, endsWith(']'));
        final lavfiBody = chain.substring(prefix.length, chain.length - 1);
        final filters = lavfiBody.split(',');
        expect(filters, isNotEmpty);
        for (final filter in filters) {
          expect(filter, startsWith('equalizer='));
        }
        expect(chain, isNot(contains('dynaudnorm')));
        expect(chain, isNot(contains('highpass')));
      }
      expect(preset.gainMb, inInclusiveRange(0, 1500));
    }
  });

  test('ShaderAssetService 懒初始化并发去重且失败后可重试，未初始化不抛 LateInitializationError', () async {
    final tempDir = await Directory.systemTemp.createTemp('shader_asset_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    var listCalls = 0;
    var shouldFail = true;
    final gate = Completer<void>();
    final service = ShaderAssetService(
      getSupportDirectory: () async => tempDir,
      listShaderAssets: () async {
        listCalls++;
        if (shouldFail) throw StateError('transient manifest error');
        await gate.future;
        return const ['assets/shaders/dv_p5_ipt_pq_c2.glsl'];
      },
      loadShaderAsset: (_) async {
        final bytes = Uint8List.fromList('//!HOOK MAIN\n'.codeUnits);
        return ByteData.sublistView(bytes);
      },
    );

    // Accessing shadersDirectory before initialization must never throw.
    expect(service.isReady, isFalse);
    expect(service.shadersDirectory.path, isEmpty);

    // First attempt fails cleanly.
    expect(
      await service.ensureShadersReady(requiredShader: 'dv_p5_ipt_pq_c2.glsl'),
      isFalse,
    );
    expect(service.isReady, isFalse);
    expect(listCalls, 1);

    // Subsequent concurrent calls share a single retry Future.
    shouldFail = false;
    final f1 = service.ensureShadersReady(
      requiredShader: 'dv_p5_ipt_pq_c2.glsl',
    );
    final f2 = service.ensureShadersReady(
      requiredShader: 'dv_p5_ipt_pq_c2.glsl',
    );
    gate.complete();
    final results = await Future.wait([f1, f2]);
    expect(results, [true, true]);
    expect(listCalls, 2);
    expect(service.isReady, isTrue);

    // Cached fast-path does not re-copy, and missing shader returns false.
    expect(await service.ensureShadersReady(), isTrue);
    expect(listCalls, 2);
    expect(
      await service.ensureShadersReady(requiredShader: 'missing.glsl'),
      isFalse,
    );
  });

  test('DV Profile 5 shader 矩阵、100 nit 归一化、单调肩部与色彩回路验证', () async {
    final source = await rootBundle.loadString(
      'assets/shaders/dv_p5_ipt_pq_c2.glsl',
    );
    expect(source, contains('pqEotf(v) * (10000.0 / 100.0)'));
    expect(source, contains('dot(row0, value)'));
    expect(source, contains('rgbToBt2020Ycbcr'));
    expect(source, contains('hdrShoulder'));
    expect(source, isNot(contains('mat3(')));

    double dot3(List<double> a, List<double> b) =>
        a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    List<double> rows3(List<List<double>> m, List<double> v) => [
      dot3(m[0], v),
      dot3(m[1], v),
      dot3(m[2], v),
    ];

    const iptToLms = [
      [1.0, 0.0975689, 0.2052260],
      [1.0, -0.1138760, 0.1332170],
      [1.0, 0.0326151, -0.6768900],
    ];
    const lmsToXyz = [
      [1.8502, -1.1383, 0.2384],
      [0.3668, 0.6439, -0.0107],
      [0.0, 0.0, 1.0889],
    ];
    const xyzToRec2020 = [
      [1.7167, -0.3557, -0.2534],
      [-0.6667, 1.6165, 0.0158],
      [0.0176, -0.0428, 0.9421],
    ];
    const rec2020ToXyz = [
      [0.636958, 0.144617, 0.168881],
      [0.262700, 0.677998, 0.059302],
      [0.0, 0.028073, 1.060985],
    ];
    const xyzToRec709 = [
      [3.2404542, -1.5371385, -0.4985314],
      [-0.9692660, 1.8760108, 0.0415560],
      [0.0556434, -0.2040259, 1.0572252],
    ];

    List<double> bt2020YcbcrToRgb(double y, double cb, double cr) {
      const kr = 0.2627, kb = 0.0593;
      const kg = 1.0 - kr - kb;
      return [
        y + 2.0 * (1.0 - kr) * cr,
        y - (2.0 * kr * (1.0 - kr) / kg) * cr - (2.0 * kb * (1.0 - kb) / kg) * cb,
        y + 2.0 * (1.0 - kb) * cb,
      ];
    }

    List<double> rgbToBt2020Ycbcr(List<double> rgb) {
      final y = dot3(const [0.2627, 0.6780, 0.0593], rgb);
      return [y, (rgb[2] - y) / 1.8814, (rgb[0] - y) / 1.4746];
    }

    double pqEotf(double value) {
      const m1 = 2610.0 / 16384.0;
      const m2 = 2523.0 / 32.0;
      const c1 = 3424.0 / 4096.0;
      const c2 = 2413.0 / 128.0;
      const c3 = 2392.0 / 128.0;
      final n = math.pow(value.clamp(0.0, 1.0), 1.0 / m2).toDouble();
      return math
          .pow(math.max(n - c1, 0.0) / math.max(c2 - c3 * n, 1e-6), 1.0 / m1)
          .toDouble();
    }

    double hdrShoulder(double x) {
      const knee = 0.70;
      const headroom = 1.0 - knee;
      final y = math.max(x, 0.0);
      if (y <= knee) return y;
      final d = y - knee;
      return knee + headroom * d / (d + headroom);
    }

    double srgb(double value) {
      final y = value.clamp(0.0, 1.0);
      return y <= 0.0031308
          ? 12.92 * y
          : 1.055 * math.pow(y, 1 / 2.4).toDouble() - 0.055;
    }

    List<double> runHook(List<double> sourceRgb) {
      final ycbcr = rgbToBt2020Ycbcr(sourceRgb);
      final ipt = [ycbcr[0], ycbcr[1] * 2.0, ycbcr[2] * 2.0];
      final lmsP = rows3(iptToLms, ipt).map((c) => math.max(c, 0.0)).toList();
      final lms = lmsP.map((c) => pqEotf(c) * 100.0).toList();
      final xyz = rows3(lmsToXyz, lms);
      var rec2020 = rows3(xyzToRec2020, xyz)
          .map((c) => math.max(c, 0.0))
          .toList();
      final m = rec2020.reduce(math.max);
      if (m > 1e-6) {
        final scale = hdrShoulder(m) / m;
        rec2020 = rec2020.map((c) => c * scale).toList();
      }
      final rec2020Xyz = rows3(rec2020ToXyz, rec2020);
      var rec709 = rows3(xyzToRec709, rec2020Xyz);
      final peak = rec709.reduce(math.max);
      if (peak > 1.0) rec709 = rec709.map((c) => c / peak).toList();
      return rec709.map(srgb).toList();
    }

    double previous = -1.0;
    for (final i in [0.1, 0.3, 0.5081, 0.7, 0.9]) {
      final rgb = runHook(bt2020YcbcrToRgb(i, 0.0, 0.0));
      expect((rgb[0] - rgb[1]).abs(), lessThan(0.02));
      expect((rgb[1] - rgb[2]).abs(), lessThan(0.02));
      expect(rgb[0], greaterThan(previous));
      previous = rgb[0];
    }

    final white = runHook(bt2020YcbcrToRgb(0.5081, 0.0, 0.0));
    expect(white[0], inInclusiveRange(0.75, 1.0));
  });

  test('openMpvMedia 正确配置 DV Profile 5 vf/shader 并在失败或切非 DV 片源时彻底清理', () async {
    final log = VideoLog.instance..clear();
    addTearDown(log.clear);

    // 1) Profile 5 mounts vf metadata override + IPT-PQ-C2 shader, never using
    // deleted colormatrix or output-side video-output-levels.
    final p5Native = _FakeNativePlayer();
    final p5Player = _FakePlayer(p5Native);
    await openMpvMedia(
      p5Player,
      Media('https://media.invalid/dv5'),
      forceSoftwareDecode: false,
      fallbackMode: MpvFallbackMode.dolbyVisionProfile5,
      dvProfile5ShaderPath: '/tmp/dv_p5_ipt_pq_c2.glsl',
      isAndroid: true,
      play: true,
      isCurrent: () => true,
    );
    expect(
      p5Native.properties.map((e) => e.$1),
      isNot(anyOf(contains('colormatrix'), contains('video-output-levels'))),
    );
    expect(p5Native.commands, [
      ['change-list', 'vf', 'set', dvProfile5VideoFilter],
      ['change-list', 'glsl-shaders', 'set', '/tmp/dv_p5_ipt_pq_c2.glsl'],
    ]);
    expect(p5Player.openCalls, 1);

    // 2) Switching to non-DV SDR clears both vf and glsl-shaders.
    p5Native.commands.clear();
    await openMpvMedia(
      p5Player,
      Media('https://media.invalid/sdr'),
      forceSoftwareDecode: false,
      fallbackMode: null,
      isAndroid: true,
      play: true,
      isCurrent: () => true,
    );
    expect(p5Native.commands, [
      ['change-list', 'vf', 'clr', ''],
      ['change-list', 'glsl-shaders', 'clr', ''],
    ]);

    // 3) Failure during shader mount rolls back vf and logs sanitized warning.
    final failNative = _FakeNativePlayer(failOnCommand: 'glsl-shaders');
    final failPlayer = _FakePlayer(failNative);
    await openMpvMedia(
      failPlayer,
      Media('https://media.invalid/dv5-fail'),
      forceSoftwareDecode: false,
      fallbackMode: MpvFallbackMode.dolbyVisionProfile5,
      dvProfile5ShaderPath: '/tmp/dv_p5_ipt_pq_c2.glsl',
      isAndroid: true,
      play: true,
      isCurrent: () => true,
    );
    expect(failNative.commands, [
      ['change-list', 'vf', 'set', dvProfile5VideoFilter],
      ['change-list', 'vf', 'clr', ''],
    ]);
    expect(
      log.entries.any((e) => e.message.contains('DV Profile 5 着色器挂载失败')),
      isTrue,
    );
  });

  test('MPV 音频滤镜设置失败记录脱敏告警且不阻断播放', () async {
    final log = VideoLog.instance..clear();
    addTearDown(log.clear);
    final native = _FakeNativePlayer(failOnProperty: 'af');
    final player = _FakePlayer(native);
    final controller = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => '',
      isLocalPlayback: () => false,
    );
    controller.installMpvPlayer(player);
    await controller.setAudioLoudness(AudioLoudnessPreset.standard);
    expect(
      log.entries.any((e) => e.message == 'MPV 音频滤镜设置失败，继续使用默认音频链'),
      isTrue,
    );
  });

  test('切 Anime4K 或关闭超分时彻底清理 DV P5 vf 与着色器', () async {
    final tempDir = await Directory.systemTemp.createTemp('anime4k_shader_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final shaderService = ShaderAssetService(
      getSupportDirectory: () async => tempDir,
      listShaderAssets: () async => const ['assets/shaders/dv_p5_ipt_pq_c2.glsl'],
      loadShaderAsset: (_) async => ByteData.sublistView(
        Uint8List.fromList('//!HOOK MAIN\n'.codeUnits),
      ),
    );
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    final controller = PlayerPlaybackController(
      shaderAssetService: shaderService,
      debug: PlayerDebugController(),
      videoUrl: () => '',
      isLocalPlayback: () => false,
    );
    controller.installMpvPlayer(player);
    await controller.setShader(SuperResolutionMode.off, player: player);
    expect(native.commands, [
      ['change-list', 'vf', 'clr', ''],
      ['change-list', 'glsl-shaders', 'clr', ''],
    ]);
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

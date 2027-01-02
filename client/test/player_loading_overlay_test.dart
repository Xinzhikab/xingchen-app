import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/player_loading_overlay.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [const Size(360, 203), const Size(720, 405)]) {
      testWidgets('创建空窗黑底铺满且加载居中/不拦手势 $brightness $size', (t) async {
        final playback = PlayerPlaybackController(
          shaderAssetService: ShaderAssetService(),
          debug: PlayerDebugController(),
          videoUrl: () => '',
          isLocalPlayback: () => false,
        );
        var taps = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Center(
              child: SizedBox.fromSize(
                size: size,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      key: const ValueKey('video-gesture'),
                      onTap: () => taps++,
                      child: const ColoredBox(color: Colors.red),
                    ),
                    PlayerLoadingOverlay(
                      playback: playback,
                      pageLoading: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final overlay = find.byType(PlayerLoadingOverlay);
        final black = find.descendant(
          of: overlay,
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == Colors.black,
          ),
        );
        expect(t.getSize(black), size);
        expect(
          t.getCenter(find.byType(ThemePackPlayerLoading)),
          t.getCenter(overlay),
        );
        await t.tap(find.byKey(const ValueKey('video-gesture')));
        expect(taps, 1);
        await t.pumpWidget(const SizedBox());
        await playback.stop();
      });
    }
  }
  testWidgets('首帧前黑底，首帧后缓冲透明，切面/回退/挂起/换集恢复黑底', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (_) async => null);
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      (_) async => null,
    );
    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => '',
      isLocalPlayback: () => false,
    );
    addTearDown(() async {
      await playback.stop();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
      messenger.setMockMethodCallHandler(
        MethodChannel(Media3Bridge.events.name),
        null,
      );
    });
    void configure() => playback.configureMedia3(
      const PlaybackInitParams(
        videoUrl: 'https://media.invalid/movie',
        offset: 0,
        isLocalPlayback: false,
        bangumiId: 1,
        pluginName: '星辰',
        episode: 1,
        danmakuEpisodeNumber: 1,
        httpHeaders: {},
        adBlockerEnabled: false,
        episodeTitle: '',
        referer: '',
        currentRoad: 0,
        useMedia3: true,
      ),
      onFailure: fail,
      onSync: () {},
      onPlaying: (_) {},
    );
    Widget scene(bool pageLoading) => MaterialApp(
      home: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.red),
          PlayerLoadingOverlay(playback: playback, pageLoading: pageLoading),
        ],
      ),
    );
    final black = find.descendant(
      of: find.byType(PlayerLoadingOverlay),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == Colors.black,
      ),
    );
    final loading = find.byType(ThemePackPlayerLoading);
    await t.pumpWidget(scene(false));
    expect(black, findsOneWidget);
    expect(loading, findsOneWidget);
    expect(t.getSize(black), t.getSize(find.byType(Stack).first));
    configure();
    final session = playback.media3!;
    await t.runAsync(() => session.attach(1, 'contain'));
    var seq = 0;
    Future<void> event(
      String type, [
      Map<String, Object?> fields = const {},
    ]) async {
      await messenger.handlePlatformMessage(
        Media3Bridge.events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...session.identity,
          'seq': ++seq,
          'viewId': 1,
          'type': type,
          ...fields,
        }),
        (_) {},
      );
      await t.pump();
    }

    playback.loading = false;
    // Known dimensions/READY alone must never uncover a transparent surface.
    await event('ready', {
      'width': 1920,
      'height': 1080,
      'ready': true,
      'hasVideo': true,
    });
    expect(black, findsOneWidget);
    expect(loading, findsOneWidget);
    await event('firstFrame');
    expect(playback.media3FirstFrame, isTrue);
    expect(black, findsNothing);
    expect(loading, findsNothing);
    playback.debug.playerWidth = playback.debug.playerHeight = 0;
    await event('buffering', {'buffering': true});
    expect(loading, findsOneWidget);
    expect(black, findsNothing);
    await event('surfaceReset', {'surfaceEpoch': 1, 'valid': false});
    expect(black, findsOneWidget);
    await event('firstFrame', {
      'surfaceEpoch': 0,
    }); // Stale surface cannot uncover.
    expect(playback.media3FirstFrame, isFalse);
    await event('surfaceReset', {'surfaceEpoch': 2, 'valid': true});
    await event('firstFrame', {'surfaceEpoch': 2});
    expect(black, findsNothing);
    await event('flacFallback', {'surfaceEpoch': 2});
    expect(black, findsOneWidget);
    await event('firstFrame', {'surfaceEpoch': 2});
    await t.runAsync(() => session.setSuspended(true));
    await t.pump();
    expect(black, findsOneWidget);
    await t.runAsync(() => session.setSuspended(false));
    await event('firstFrame', {'surfaceEpoch': 2});
    expect(black, findsNothing);
    await t.runAsync(() => session.attach(2, 'contain'));
    await t.pump();
    expect(black, findsOneWidget);
    configure();
    await t.pump();
    session.onEvent({'type': 'firstFrame'}); // Old generation cannot uncover.
    expect(playback.media3FirstFrame, isFalse);
    expect(black, findsOneWidget);
    // Audio-only is a black frame without an endless loading animation.
    final audio = playback.media3!;
    await t.runAsync(() => audio.attach(1, 'contain'));
    await messenger.handlePlatformMessage(
      Media3Bridge.events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...audio.identity,
        'seq': 1,
        'viewId': 1,
        'type': 'ready',
        'ready': true,
        'hasVideo': false,
        'buffering': false,
      }),
      (_) {},
    );
    await t.pump();
    expect(black, findsOneWidget);
    expect(loading, findsNothing);
    await t.runAsync(() => playback.detachMedia3());
    await t.pump();
    expect(playback.media3FirstFrame, isFalse);
    expect(black, findsNothing);
    await t.pumpWidget(scene(true));
    expect(black, findsOneWidget);
    expect(loading, findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

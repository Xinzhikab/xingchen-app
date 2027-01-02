import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android HTTPS 外部直链与同源片源统一使用 Media3', () {
    for (final path in [
      'media.invalid/show.mkv',
      'media.invalid/show.mp4',
      'room.invalid/api/media',
      'cdn.invalid/master.m3u8',
    ]) {
      final uri = Uri.parse('https://$path');
      expect(RoomInterface.shouldUseMedia3(uri, isAndroid: true), isTrue);
      expect(RoomInterface.shouldUseMedia3(uri, isAndroid: false), isFalse);
    }
    for (final uri in [
      'http://cdn.invalid/film',
      'file:///movie',
      'https://user@cdn.invalid/film',
    ]) {
      expect(
        RoomInterface.shouldUseMedia3(Uri.parse(uri), isAndroid: true),
        isFalse,
      );
    }
  });

  test('重新配置使旧代次失效，未挂载时关闭不需要平台插件', () async {
    final state = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => '',
      isLocalPlayback: () => false,
    );
    const params = PlaybackInitParams(
      videoUrl: 'https://media.invalid/movie.mkv',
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
    );
    void configure() => state.configureMedia3(
      params,
      onFailure: fail,
      onSync: () {},
      onPlaying: (_) {},
    );
    configure();
    final old = state.media3!;
    configure();
    expect(state.media3!.ownerId, old.ownerId);
    expect(state.media3!.generation, greaterThan(old.generation));
    expect(old.active, false);
    old.onEvent({'type': 'position', 'positionMs': 8500});
    expect(state.currentPosition, Duration.zero);
    await state.stop();
    await state.stop();
    expect(state.usingMedia3, false);
  });
}

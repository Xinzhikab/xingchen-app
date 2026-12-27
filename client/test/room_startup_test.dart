import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/services/platform/platform_environment_service.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/video_log.dart';

class _Downloads extends Fake implements DownloadController {}

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Manager extends Fake implements IDownloadManager {}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('xingchen/room');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test('通过星辰原生通道读取 Android 版本', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getAndroidSdkVersion');
      return 35;
    });
    expect(await PlatformEnvironmentService.readAndroidSdk(), 35);
  });
  test('通道缺失或异常回退兼容渲染器', () async {
    expect(await PlatformEnvironmentService.readAndroidSdk(), 0);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'unsupported'),
    );
    expect(await PlatformEnvironmentService.readAndroidSdk(), 0);
  });
  test('初始化失败保留原版重试入口，重试成功清除错误', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    page.roomOpen = (episode, road) async {
      throw StateError('https://fixture.invalid/video');
    };
    await page.changeEpisode(1, playerController: player);
    expect(page.errorMessage, isNotNull);
    expect(player.playback.loading, true);
    expect(page.errorMessage, isNot(contains('fixture.invalid')));
    page.roomOpen = (episode, road) async {
      player.playback.loading = false;
    };
    await page.changeEpisode(1, playerController: player);
    expect(page.errorMessage, isNull);
    expect(page.loading, false);
    expect(player.playback.loading, false);
    expect(
      VideoLog.issue('HTTP 403 https://fixture.invalid/video'),
      'HTTP 403',
    );
  });
}

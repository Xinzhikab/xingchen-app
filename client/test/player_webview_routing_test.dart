import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:xingchen/kazumi/pages/player/chromium_video_player.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/video_log.dart';

class _Downloads extends Fake implements DownloadController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android 外部直链的 MKV 与 MP4 都走 WebView', () {
    for (final extension in ['mkv', 'mp4', 'webm', 'unknown']) {
      expect(
        RoomInterface.shouldUseWebViewForUri(
          Uri.parse('https://media.invalid/episode.$extension'),
          isAndroid: true,
          isLocal: false,
        ),
        isTrue,
        reason: extension,
      );
    }
    expect(
      RoomInterface.shouldUseWebViewForUri(
        Uri.parse('https://xingchen.invalid/api/media.mp4'),
        isAndroid: true,
        isLocal: true,
      ),
      isFalse,
      reason: '同源媒体仍需保留 Authorization 头的原生路径',
    );
    expect(
      RoomInterface.shouldUseWebViewForUri(
        Uri.parse('https://media.invalid/episode.mkv'),
        isAndroid: false,
        isLocal: false,
      ),
      isFalse,
    );
  });

  test('WebView 使用真实 HTTPS Origin 并保留安全回退', () {
    expect(
      ChromiumVideoPlayerState.resolvePageOrigin(
        'https://xingchen.example/room/123?token=redacted',
      ).toString(),
      'https://xingchen.example',
    );
    expect(
      ChromiumVideoPlayerState.resolvePageOrigin('http://insecure.example/path')
          .toString(),
      'https://xingchen.invalid/',
    );
    final source = File('lib/kazumi/pages/player/chromium_video_player.dart')
        .readAsStringSync();
    expect(source, contains('hardwareAcceleration: true'));
    expect(source, contains('MixedContentMode.MIXED_CONTENT_NEVER_ALLOW'));
    expect(source, contains('safeBrowsingEnabled: true'));
    expect(source, contains('useOnRenderProcessGone: true'));
    expect(source, contains('3000'));
    expect(source, contains('playbackIntent'));
    expect(source, contains('__xingchenSetNativeErrorCode'));
    expect(source, contains('pageHost: _pageOrigin.host'));
    expect(source, isNot(contains('hardwareAcceleration: false')));
    expect(source, isNot(contains('referrerpolicy="no-referrer"')));
    expect(source, isNot(contains('name="referrer"')));
  });

  test('页面 Origin 的资源错误不会误归因给视频', () {
    expect(
      ChromiumVideoPlayerState.requestBelongsToVideo(
        'https://cdn.invalid/video.mp4',
        WebUri('https://xingchen.example/favicon.ico'),
        pageHost: 'xingchen.example',
      ),
      isFalse,
    );
  });

  test('受控网络重试使用有限退避，解码与 HTTP 错误不重试', () async {
    expect(ChromiumVideoPlayerState.retryDelaysMs, [500, 1500, 3500]);
    expect(
      ChromiumVideoPlayerState.isRetryableNetError('net::ERR_CONNECTION_RESET'),
      isTrue,
    );
    expect(
      ChromiumVideoPlayerState.isRetryableNetError(
        'net::ERR_BLOCKED_BY_CLIENT',
      ),
      isFalse,
    );
    expect(
      ChromiumVideoPlayerState.isRetryableNetError('net::ERR_FAILED'),
      isFalse,
    );
    expect(
      ChromiumVideoPlayerState.isRetryableMediaError(
        code: 2,
        message: 'net::ERR_FAILED',
      ),
      isFalse,
    );
    expect(ChromiumVideoPlayerState.isRetryableMediaError(code: 2), isTrue);
    expect(ChromiumVideoPlayerState.isRetryableMediaError(code: 4), isFalse);
    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 7;
    var failures = 0;
    playback.onWebVideoFailure = (_) {
      failures++;
    };
    VideoLog.instance.clear();

    playback.onWebVideoState({
      'type': 'networkRetry',
      'retryCount': 1,
      'retryDelayMs': 500,
    }, generation: 7);
    expect(failures, 0);

    playback.onWebVideoState({
      'type': 'error',
      'errorCode': 3,
      'canPlayType': '',
      'networkState': 3,
      'readyState': 0,
    }, generation: 7);
    await Future<void>.delayed(Duration.zero);
    expect(failures, 1);
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('canPlayType='),
      ),
      isTrue,
    );

    final httpPlayback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    httpPlayback.webVideoUrl = 'https://media.invalid/episode.mp4';
    httpPlayback.webVideoGeneration = 8;
    var httpFailures = 0;
    httpPlayback.onWebVideoFailure = (_) {
      httpFailures++;
    };
    httpPlayback.onWebVideoState({
      'type': 'httpError',
      'statusCode': 403,
    }, generation: 8);
    await Future<void>.delayed(Duration.zero);
    expect(httpFailures, 1);
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('HTTP 403'),
      ),
      isTrue,
    );
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('media.invalid'),
      ),
      isFalse,
    );
  });

  test('会话失效取消计时器，重试上限与恢复快照保持不变', () async {
    final source = File('lib/kazumi/pages/player/chromium_video_player.dart')
        .readAsStringSync();
    expect(source, contains('window.__xingchenCancelMedia=cancelMediaSession'));
    expect(source, contains('let cancelled=false'));
    expect(source, contains("activeUrl=''"));
    expect(source, contains('if(cancelled || !activeUrl) return'));
    expect(source, contains('loadNewSource(url)'));
    expect(
      source,
      contains(
        "video.addEventListener('loadedmetadata',function(){\n    if(cancelled || !activeUrl) return;",
      ),
    );
    expect(source, contains('clearTimeout(retryTimer)'));
    expect(source, contains('clearTimeout(stableTimer)'));
    expect(source, contains('sourceGeneration++'));
    expect(source, contains("video.removeAttribute('src')"));
    expect(source, contains('if(retryCount>=retryDelays.length)'));
    expect(source, contains('let retrySnapshot=null'));
    expect(source, contains('if(!retrySnapshot) retrySnapshot=snapshot()'));
    expect(source, contains('if(code===3 || code===4)'));
    expect(
      source,
      contains('clearRetryTimer();retrySnapshot=null;retryCount=0'),
    );
    expect(source, contains('restore ? restore.intentToPlay :'));
    expect(source, contains('playbackIntent'));
    expect(source, contains('shouldPlay'));
    expect(source, contains('internalPause'));
    expect(source, contains('window.__xingchenPlay'));
    expect(source, contains('window.__xingchenPause'));
    expect(source, isNot(contains('preload="auto" autoplay')));
    expect(
      source,
      contains("if(jsText.includes('NET::ERR_FAILED')) return false"),
    );
    expect(
      source,
      contains(
        "const jsText=[error?.message,video.error?.message].filter(Boolean).join(' ').toUpperCase();",
      ),
    );
    expect(
      source,
      contains(
        'window.__xingchenPause=function(){if(cancelled || !activeUrl) return;setPlaybackIntent(false);video.pause();};',
      ),
    );
    expect(source, isNot(contains('NET::ERR_(FAILED|')));

    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 20;
    final generation = playback.webVideoGeneration;
    await playback.stop();
    expect(playback.webVideoGeneration, generation + 1);
    expect(playback.webVideoEnabled, isFalse);

    final unsupported = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mkv',
      isLocalPlayback: () => false,
    );
    unsupported.webVideoUrl = 'https://media.invalid/episode.mkv';
    unsupported.webVideoGeneration = 21;
    var unsupportedFailures = 0;
    unsupported.onWebVideoFailure = (_) {
      unsupportedFailures++;
    };
    unsupported.onWebVideoState({
      'type': 'networkRetry',
      'retryCount': 1,
      'retryDelayMs': 500,
    }, generation: 21);
    unsupported.onWebVideoState({
      'type': 'error',
      'errorCode': 4,
      'networkState': 3,
      'readyState': 0,
      'canPlayType': '',
    }, generation: 21);
    await Future<void>.delayed(Duration.zero);
    expect(unsupportedFailures, 1);
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('不支持当前视频容器或编码'),
      ),
      isTrue,
    );
  });

  test('渲染进程退出进入终态并保留脱敏日志', () async {
    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 9;
    var failures = 0;
    playback.onWebVideoFailure = (_) {
      failures++;
    };
    playback.onWebVideoState({
      'type': 'renderProcessGone',
      'didCrash': true,
    }, generation: 9);
    await Future<void>.delayed(Duration.zero);
    expect(failures, 1);
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('渲染进程崩溃'),
      ),
      isTrue,
    );
    expect(
      VideoLog.instance.entries.any(
        (entry) => entry.message.contains('media.invalid'),
      ),
      isFalse,
    );
  });

  test('切集与销毁会立即失效旧 WebView 会话', () async {
    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 10;
    var failures = 0;
    playback.onWebVideoFailure = (_) {
      failures++;
    };
    await playback.stop();
    playback.onWebVideoState({
      'type': 'error',
      'nativeErrorCode': 'net::ERR_FAILED',
    }, generation: 10);
    expect(playback.webVideoEnabled, isFalse);
    expect(failures, 0);
  });

  test('播放器关闭时清理 WebView 失败回调', () async {
    final controller = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    controller.onWebViewFailure = (_) async {};
    controller.beginShutdown();
    expect(controller.isClosed, isTrue);
    expect(controller.onWebViewFailure, isNull);
    await Future<void>.delayed(Duration.zero);
  });
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_models.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_parser.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';

const _params = PlaybackInitParams(
  videoUrl: 'https://media.invalid/movie',
  offset: 0,
  isLocalPlayback: false,
  bangumiId: 1,
  pluginName: 'fixture',
  episode: 1,
  danmakuEpisodeNumber: 1,
  httpHeaders: {},
  adBlockerEnabled: false,
  episodeTitle: '',
  referer: '',
  currentRoad: 0,
  useMedia3: true,
);
const _srt = '1\n00:00:01,000 --> 00:00:02,000\nHello\n';

class _Native extends Fake implements NativePlayer {
  final properties = <String, String>{};
  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }
}

class _Player extends Fake implements Player {
  @override
  final _Native platform = _Native();
  @override
  PlayerState state = const PlayerState(
    tracks: Tracks(subtitle: [SubtitleTrack('1', 'English', 'en')]),
  );
  final selections = <SubtitleTrack>[];
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selections.add(track);
    state = state.copyWith(track: Track(subtitle: track));
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      (_) async => null,
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      null,
    );
  });
  PlayerPlaybackController playback() => PlayerPlaybackController(
    shaderAssetService: ShaderAssetService(),
    debug: PlayerDebugController(),
    videoUrl: () => '',
    isLocalPlayback: () => false,
  );

  test('Media3 初始样式、事件转发及字幕命令严格包含身份与契约字段', () async {
    final events = <Media3Event>[];
    final bridge = Media3Bridge(
      ownerId: 80,
      generation: 9,
      params: _params,
      onEvent: events.add,
      onFailure: fail,
      speed: 1,
      subtitleStyle: const SubtitleStyleSettings(
        fontScale: 1.3,
        bottomPaddingFraction: .12,
        background: SubtitleBackgroundStyle.opaque,
      ),
    );
    addTearDown(bridge.dispose);
    await bridge.attach(1, 'contain');
    final open = calls.singleWhere((e) => e.method == 'open').arguments as Map;
    expect(open['subtitleFontScale'], 1.3);
    expect(open['subtitleBottomPadding'], .12);
    expect(open['subtitleBackgroundOpacity'], .78);
    await bridge.selectSubtitleTrack(
      enabled: true,
      groupIndex: 2,
      trackIndex: 3,
    );
    expect(calls.last.arguments, {
      'ownerId': 80,
      'generation': 9,
      'enabled': true,
      'groupIndex': 2,
      'trackIndex': 3,
    });
    await bridge.setSubtitleStyle(const SubtitleStyleSettings());
    expect(calls.last.arguments, {
      'ownerId': 80,
      'generation': 9,
      'fontScale': 1.0,
      'bottomPaddingFraction': .08,
      'backgroundOpacity': .45,
    });
    await messenger.handlePlatformMessage(
      Media3Bridge.events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...bridge.identity,
        'seq': 1,
        'viewId': 1,
        'type': 'subtitleTracks',
        'disabled': false,
        'tracks': [],
      }),
      null,
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.single['type'], 'subtitleTracks');
    await bridge.setSuspended(true);
    await messenger.handlePlatformMessage(
      Media3Bridge.events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...bridge.identity,
        'seq': 2,
        'viewId': 1,
        'type': 'subtitleTracks',
        'disabled': true,
        'tracks': [],
      }),
      null,
    );
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(2));
  });

  for (final missing in [true, false]) {
    test('字幕插件异常安全反馈且播放不回退 missing=$missing', () async {
      final failures = <String>[];
      final bridge = Media3Bridge(
        ownerId: 1,
        generation: 1,
        params: _params,
        onEvent: (_) {},
        onFailure: failures.add,
        speed: 1,
      );
      addTearDown(bridge.dispose);
      await bridge.attach(1, 'contain');
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method == 'selectSubtitleTrack' ||
            call.method == 'setSubtitleStyle') {
          if (missing) throw MissingPluginException('private path');
          throw PlatformException(code: 'private', message: 'private text');
        }
        return null;
      });
      await expectLater(
        bridge.selectSubtitleTrack(enabled: false),
        throwsA(isA<SubtitleException>()),
      );
      await expectLater(
        bridge.setSubtitleStyle(const SubtitleStyleSettings()),
        throwsA(isA<SubtitleException>()),
      );
      expect(bridge.active, true);
      expect(failures, isEmpty);
    });
  }

  test('Media3 轨道事件、外挂保持互斥、切集清理与旧代次隔离', () async {
    final p = playback();
    addTearDown(p.stop);
    void configure() => p.configureMedia3(
      _params,
      onFailure: fail,
      onSync: () {},
      onPlaying: (_) {},
    );
    configure();
    final first = p.media3!;
    await first.attach(1, 'contain');
    await Future<void>.delayed(Duration.zero);
    expect(calls.map((e) => e.method), ['open']);
    const tracks = {
      'type': 'subtitleTracks',
      'disabled': false,
      'tracks': [
        {
          'id': 'track:1',
          'groupIndex': 4,
          'trackIndex': 2,
          'label': 'Main',
          'language': 'zh',
          'mimeType': 'text/x-ssa',
          'selected': true,
          'supported': true,
        },
        {
          'id': 'track:2',
          'groupIndex': 5,
          'trackIndex': 0,
          'language': 'en',
          'selected': false,
          'supported': false,
        },
      ],
    };
    first.onEvent(tracks);
    expect(p.subtitleTracks, hasLength(2));
    expect(p.activeSubtitleTrackId, 'track:1');
    await p.subtitles.importBytes(
      utf8.encode(_srt),
      name: 'local.srt',
      expectedEpoch: p.subtitles.epoch,
    );
    expect(p.subtitles.externalActive, true);
    first.onEvent(tracks);
    await Future<void>.delayed(Duration.zero);
    expect(p.subtitles.externalActive, true);
    expect(
      calls.where((e) => e.method == 'selectSubtitleTrack').last.arguments,
      {...first.identity, 'enabled': false},
    );
    await p.subtitles.selectTrack('track:1');
    expect(p.externalSubtitleCues, isEmpty);
    expect(
      calls.where((e) => e.method == 'selectSubtitleTrack').last.arguments,
      {...first.identity, 'enabled': true, 'groupIndex': 4, 'trackIndex': 2},
    );
    await p.subtitles.setStyle(const SubtitleStyleSettings(fontScale: 1.4));
    configure();
    expect(p.subtitleTracks, isEmpty);
    expect(p.subtitleDelayMs, 0);
    expect(p.subtitleStyle.fontScale, 1.4);
    first.onEvent(tracks);
    expect(p.subtitleTracks, isEmpty);
  });

  test('MPV 切轨、外挂禁用原生、偏移符号、样式与退出清理', () async {
    final p = playback(), player = _Player();
    p.installMpvPlayer(player);
    addTearDown(p.stop);
    p.subtitles.updateNativeTracks([
      const PlayerSubtitleTrack(id: 'mpv:1', mpvTrackId: '1', language: 'en'),
    ]);
    await p.subtitles.selectTrack('mpv:1');
    expect(player.selections.last.id, '1');
    await p.subtitles.adjustDelay(500);
    expect(player.platform.properties['sub-delay'], '-0.5');
    await p.subtitles.setStyle(
      const SubtitleStyleSettings(fontScale: 1.5, bottomPaddingFraction: .2),
    );
    expect(player.platform.properties['sub-scale'], '1.5');
    expect(player.platform.properties['sub-pos'], '80.0');
    await p.subtitles.importBytes(
      utf8.encode(_srt),
      name: 'local.srt',
      expectedEpoch: p.subtitles.epoch,
    );
    expect(player.selections.last.id, 'no');
    expect(p.subtitles.externalActive, true);
    await p.stop();
    expect(p.subtitleTracks, isEmpty);
    expect(p.externalSubtitleCues, isEmpty);
    expect(p.subtitleDelayMs, 0);
    expect(p.subtitleStyle.fontScale, 1.5);
  });
}

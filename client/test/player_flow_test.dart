import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/settings_page.dart';

class _RoomService extends Fake implements AuthService {
  @override
  final recovering = ValueNotifier(false);
  @override
  final room = ValueNotifier(
    Room.parse({
      'id': 'A',
      'playback': {'fileId': '', 'selectionVersion': 0, 'revision': 0},
      'files': [
        {'id': 'film'},
        {'id': 'episode'},
      ],
    }),
  );
  @override
  String get accountScope => 'account';
  @override
  String cacheScope(Room expected) => 'scope';
  @override
  bool canControl(Room r) => true;
  @override
  Uri get adminPage => Uri.https('fixture.invalid');
  @override
  Future<Map<String, dynamic>> streamFor(Room r) async => {
    'url': 'https://fixture.invalid/video.mp4',
  };
  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    final p = r.playback;
    if (event == 'select-file') {
      room.value = r.apply('playback-state', {
        'fileId': fields['fileId'],
        'selectionVersion': r.selection + 1,
        'revision': p['revision'] + 1,
        'currentTime': 0,
        'duration': 90,
        'isPlaying': false,
      }, envelope: false);
    } else if (event == 'playback-command') {
      room.value = r.apply('playback-command', {
        ...p,
        ...fields,
        'revision': p['revision'] + 1,
        'isPlaying':
            fields['action'] == 'play' ||
            fields['action'] != 'pause' && p['isPlaying'] == true,
      }, envelope: false);
    }
    return {'success': true};
  }
}

class _Video extends VideoPlayerPlatform {
  int created = 0, released = 0;
  bool playing = false;
  Duration position = Duration.zero;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async =>
      ++created;
  final events = <int, StreamController<VideoEvent>>{};
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final controller = events[playerId] = StreamController<VideoEvent>();
    controller.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(640, 360),
        duration: const Duration(seconds: 90),
      ),
    );
    return controller.stream;
  }

  @override
  Future<void> dispose(int playerId) async {
    await events.remove(playerId)?.close();
    released++;
  }

  @override
  Future<void> play(int playerId) async {
    playing = true;
  }

  @override
  Future<void> pause(int playerId) async {
    playing = false;
  }

  @override
  Future<void> seekTo(int playerId, Duration value) async {
    position = value;
  }

  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool prevents,
  ) async {}
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Colors.black);
}

void main() {
  testWidgets('模拟播放平台：续播、暂停、拖动、旋转、切集、关闭续播、释放', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() {
      VideoPlayerPlatform.instance = old;
    });
    final files = auth.room.value!.files;
    SharedPreferences.setMockInitialValues({
      for (final file in files) positionKey('scope', file): 12.0,
    });
    await playFile(auth.room.value!, files.first, service: auth);
    await t.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, true);
    expect(video.position.inSeconds, 12);
    await t.tap(find.byIcon(Icons.pause));
    await t.pumpAndSettle();
    expect(video.playing, false);
    await t.tap(find.byType(Slider));
    await t.pumpAndSettle();
    expect(video.position.inSeconds, greaterThan(35));
    await t.binding.setSurfaceSize(const Size(568, 320));
    await t.pumpAndSettle();
    await PlaybackPreferences('account').save(false);
    await playFile(auth.room.value!, files.last, service: auth);
    await t.pumpAndSettle();
    expect(video.position.inSeconds, 0);
    expect(video.created, 2);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await t.pump();
    expect(video.released, 2);
  });
}

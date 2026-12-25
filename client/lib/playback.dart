import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'auth_service.dart';
import 'room.dart';
import 'settings_page.dart';

String positionKey(String scope, Map f) =>
    'watch.v1.${jsonEncode([scope, f['work'], f['episodeId'] ?? f['id']])}';

Future<void> command(
  AuthService auth,
  Room r,
  String action, {
  double? seconds,
  double? rate,
}) async {
  await auth.playerRequest(r, 'playback-command', {
    'fileId': r.playback['fileId'],
    'revision': r.playback['revision'],
    'action': action,
    'currentTime': ?seconds,
    'playbackRate': ?rate,
  });
}

// Selection is a proposal. Its ACK can still describe the previous file.
Future<void> playFile(Room r, Map file, {AuthService? service}) async {
  final auth = service ?? AuthService.instance;
  final scope = auth.cacheScope(r);
  if (scope == null || !auth.canControl(r)) throw StateError('无播放权限');
  final id = file['id'];
  if (r.playback['fileId'] == id) {
    await command(auth, r, 'play');
    return;
  }
  final response = await auth.playerRequest(r, 'select-file', {'fileId': id});
  final vote = response['activeVote']?['voteId'];
  final ready = Completer<Room>();
  void check() {
    if (ready.isCompleted) return;
    final next = auth.room.value;
    if (next == null || auth.cacheScope(r) != scope || auth.recovering.value) {
      ready.completeError(StateError('房间切换'));
      return;
    }
    if (next.selection > r.selection && next.playback['fileId'] == id) {
      ready.complete(next);
      return;
    }
    if (next.selection != r.selection ||
        (vote != null && next.data['activeVote']?['voteId'] != vote)) {
      ready.completeError(StateError('未通过'));
    }
  }

  auth.room.addListener(check);
  auth.recovering.addListener(check);
  try {
    check();
    final current = await ready.future.timeout(const Duration(seconds: 35));
    if (current.playback['isPlaying'] == true) return;
    double? seconds;
    if (file['isLive'] != true && (current.playback['currentTime'] ?? 0) == 0) {
      try {
        if (await PlaybackPreferences(auth.accountScope!).read()) {
          seconds = (await SharedPreferences.getInstance()).getDouble(
            positionKey(scope, file),
          );
        }
      } catch (_) {
        /* optional */
      }
    }
    if (auth.cacheScope(r) == scope &&
        auth.room.value?.playback['revision'] == current.playback['revision']) {
      await command(auth, current, 'play', seconds: seconds);
    }
  } finally {
    auth.room.removeListener(check);
    auth.recovering.removeListener(check);
  }
}

class RoomVideo extends StatefulWidget {
  final AuthService? service;
  const RoomVideo({
    super.key,
    this.service,
    required this.room,
    required this.back,
  });
  final Room room;
  final VoidCallback back;
  @override
  State<RoomVideo> createState() => _RoomVideoState();
}

class _RoomVideoState extends State<RoomVideo> {
  late final auth = widget.service ?? AuthService.instance;
  VideoPlayerController? video;
  double? dragging;
  int epoch = 0, offset = 0;
  bool failed = false, ended = false, rotated = false;
  late final Timer timer;
  Room get room => widget.room;
  bool get control => auth.canControl(room) && !auth.recovering.value;
  @override
  void initState() {
    super.initState();
    load();
    auth.recovering.addListener(connection);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => save(room));
  }

  void connection() {
    if (mounted) {
      setState(load);
    }
  }

  @override
  void didUpdateWidget(RoomVideo old) {
    super.didUpdateWidget(old);
    if (old.room.selection != room.selection ||
        old.room.playback['fileId'] != room.playback['fileId']) {
      save(old.room);
      load();
    } else if (old.room.playback != room.playback) {
      sync();
    }
  }

  void load() {
    final ticket = ++epoch;
    video?.dispose();
    video = null;
    dragging = null;
    failed = false;
    ended = false;
    if (!auth.recovering.value && (room.playback['fileId'] ?? '') != '') {
      start(ticket);
    }
  }

  Future<void> start(int ticket) async {
    try {
      final result = await auth.streamFor(room);
      if (!mounted || ticket != epoch) return;
      final uri = auth.adminPage!.resolve(result['url']);
      final local = result['mode'] == 'same-origin';
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          (local && uri.origin != auth.adminPage!.origin)) {
        throw const FormatException();
      }
      offset = (result['delayMs'] as num?)?.round() ?? 0;
      final controller = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: {
          if (local) 'Authorization': 'Bearer ${auth.sessionToken}',
        },
      );
      video = controller;
      await controller.initialize().timeout(const Duration(seconds: 25));
      if (!mounted || ticket != epoch) return;
      controller.addListener(changed);
      setState(() {});
      await sync(force: true);
      if (mounted && ticket == epoch) save(room);
    } catch (_) {
      if (mounted && ticket == epoch) fail();
    }
  }

  void fail() {
    epoch++;
    video?.dispose();
    video = null;
    dragging = null;
    setState(() => failed = true);
  }

  void changed() {
    final v = video?.value;
    if (!mounted || v == null) return;
    if (v.hasError) {
      fail();
      return;
    }
    if (v.isCompleted &&
        !ended &&
        control &&
        !v.isBuffering &&
        room.playback['isLive'] != true) {
      ended = true;
      run(
        () => auth.playerRequest(room, 'playback-ended', {
          'revision': room.playback['revision'],
          'fileId': room.playback['fileId'],
        }),
      );
    }
    if (!v.isCompleted) ended = false;
  }

  Future<void> run(Future<void> Function() op) async {
    try {
      await op();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('操作未生效，请检查权限或重试')));
      }
    }
  }

  Future<void> save(Room r) async {
    final f = r.currentFile, scope = auth.cacheScope(r), v = video?.value;
    if (scope == null ||
        f == null ||
        v == null ||
        !v.isInitialized ||
        f['isLive'] == true) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(
        positionKey(scope, f),
        v.isCompleted
            ? 0
            : (v.position.inMilliseconds - offset).clamp(
                    0,
                    v.duration.inMilliseconds,
                  ) /
                  1000,
      );
    } catch (_) {
      /* optional */
    }
    try {
      if (f['work'] != null) {
        await auth.libraryRequest(r, {
          'op': 'checkpoint',
          'scope': 'personal',
          'resourceId': f['id'],
          'revision': r.playback['revision'],
        });
      }
    } catch (_) {
      /* stale checkpoint */
    }
    if (mounted &&
        control &&
        v.duration.inMilliseconds > 0 &&
        r.playback['duration'] == null) {
      try {
        await auth.playerRequest(r, 'playback-progress', {
          'fileId': f['id'],
          'revision': r.playback['revision'],
          'duration': v.duration.inMilliseconds / 1000,
        });
      } catch (_) {
        /* retry next tick */
      }
    }
  }

  int change = 0;
  Future<void> sync({bool force = false}) async {
    final c = video, p = room.playback;
    if (c == null || !c.value.isInitialized) return;
    final seq = ++change;
    bool valid() => mounted && c == video && seq == change;
    try {
      final pos = Duration(
        milliseconds: ((p['currentTime'] ?? 0) * 1000).round() + offset,
      );
      if (p['isLive'] != true) {
        if (force ||
            (c.value.position - pos).inMilliseconds.abs() >
                (p['isPlaying'] == true ? 1200 : 150)) {
          await c.seekTo(pos);
        }
        if (!valid()) return;
        final speed = (p['playbackRate'] as num?)?.toDouble() ?? 1.0;
        if (c.value.playbackSpeed != speed) await c.setPlaybackSpeed(speed);
      }
      if (!valid()) return;
      if (p['isPlaying'] == true && !c.value.isPlaying) {
        await c.play();
      } else if (p['isPlaying'] != true && c.value.isPlaying) {
        await c.pause();
      }
    } catch (_) {
      if (valid()) fail();
    }
  }

  @override
  void dispose() {
    timer.cancel();
    auth.recovering.removeListener(connection);
    save(room);
    video?.dispose();
    if (rotated) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = video, p = room.playback, vote = room.data['activeVote'];
    final live = p['isLive'] == true;
    final items = room.files
        .where(
          (f) => live
              ? f['isLive'] == true
              : room.currentFile?['work'] != null &&
                    f['work'] == room.currentFile?['work'] &&
                    f['id'] != p['fileId'],
        )
        .toList();
    return SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: widget.back,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(
                child: Text(
                  room.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: '切换横竖屏',
                onPressed: () {
                  rotated = true;
                  SystemChrome.setPreferredOrientations(
                    MediaQuery.orientationOf(context) == Orientation.portrait
                        ? [
                            DeviceOrientation.landscapeLeft,
                            DeviceOrientation.landscapeRight,
                          ]
                        : [DeviceOrientation.portraitUp],
                  );
                },
                icon: const Icon(Icons.screen_rotation),
              ),
            ],
          ),
          if (vote is Map)
            Row(
              children: [
                const Expanded(child: Text('等待确认换片')),
                for (final agree in [true, false])
                  TextButton(
                    onPressed: () => run(
                      () => auth.playerRequest(room, 'selection-vote-cast', {
                        'voteId': vote['voteId'],
                        'choice': agree ? 'agree' : 'reject',
                      }),
                    ),
                    child: Text(agree ? '同意' : '拒绝'),
                  ),
              ],
            ),
          Expanded(
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: failed
                    ? TextButton(
                        onPressed: () => setState(load),
                        child: const Text('播放失败，重新获取片源'),
                      )
                    : c != null && c.value.isInitialized
                    ? AspectRatio(
                        aspectRatio: c.value.aspectRatio,
                        child: VideoPlayer(c),
                      )
                    : Text(
                        auth.recovering.value
                            ? '正在重连'
                            : (p['fileId'] ?? '') == ''
                            ? '请从片库选择影片'
                            : '正在准备播放',
                        style: const TextStyle(color: Colors.white),
                      ),
              ),
            ),
          ),
          Row(
            children: [
              IconButton(
                onPressed: control && c != null
                    ? () => run(
                        () => command(
                          auth,
                          room,
                          p['isPlaying'] == true ? 'pause' : 'play',
                        ),
                      )
                    : null,
                icon: Icon(
                  p['isPlaying'] == true ? Icons.pause : Icons.play_arrow,
                ),
              ),
              Expanded(
                child: live
                    ? const Text('直播')
                    : c == null
                    ? const SizedBox()
                    : ValueListenableBuilder(
                        valueListenable: c,
                        builder: (_, v, _) => Slider(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          value:
                              dragging ??
                              v.position.inMilliseconds
                                  .clamp(0, v.duration.inMilliseconds)
                                  .toDouble(),
                          max: v.duration.inMilliseconds.toDouble(),
                          onChanged: control
                              ? (value) => setState(() => dragging = value)
                              : null,
                          onChangeEnd: (ms) {
                            setState(() => dragging = null);
                            run(
                              () => command(
                                auth,
                                room,
                                'seek',
                                seconds:
                                    (ms - offset).clamp(
                                      0,
                                      v.duration.inMilliseconds,
                                    ) /
                                    1000,
                              ),
                            );
                          },
                        ),
                      ),
              ),
              if (!live)
                PopupMenuButton<double>(
                  enabled: control,
                  onSelected: (rate) =>
                      run(() => command(auth, room, 'rate', rate: rate)),
                  itemBuilder: (_) => [
                    for (final speed in [0.75, 1.0, 1.25, 1.5, 2.0])
                      PopupMenuItem(value: speed, child: Text('$speed×')),
                  ],
                  child: Text('${p['playbackRate'] ?? 1}×'),
                ),
              if (mounted && control && items.isNotEmpty)
                PopupMenuButton<Map>(
                  tooltip: live ? '换台' : '切集与版本',
                  onSelected: (file) => run(() => playFile(room, file)),
                  itemBuilder: (_) => [
                    for (final f in items)
                      PopupMenuItem(
                        value: f,
                        child: Text(
                          (f['originalName'] ?? f['name'] ?? f['title'])
                              .toString(),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

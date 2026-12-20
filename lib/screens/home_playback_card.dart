import 'package:flutter/material.dart';

import '../library_sources.dart';
import '../player/playback_clock.dart';
import 'source_discovery.dart';

String _safeTitle(dynamic raw) {
  final text = (raw ?? '').toString().trim();
  if (text.isEmpty ||
      text.contains('://') ||
      text.contains('/') ||
      text.contains('\\')) {
    return '当前片目';
  }
  return text;
}

double? _seconds(dynamic raw) =>
    raw is num && raw.isFinite && raw >= 0 ? raw.toDouble() : null;

/// 仅使用本房播放快照与文件，不查账号观看历史或其他房间的缓存。
class HomePlaybackCard extends StatelessWidget {
  const HomePlaybackCard({
    super.key,
    required this.room,
    required this.playback,
    required this.files,
    required this.onEnter,
    required this.onPick,
    required this.onJoin,
    this.library,
  });
  final Map<String, dynamic> room;
  final Map<String, dynamic> playback;
  final List<Map<String, dynamic>> files;
  final VoidCallback onEnter;
  final VoidCallback onPick;
  final VoidCallback onJoin;
  final LibrarySources? library;

  Widget _cover(String roomId, String id, Map<String, dynamic>? file) {
    final fallback = Image.asset(
      'assets/ui/tide.png',
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const CustomPaint(painter: _MoonSeaPainter()),
    );
    final model = library;
    if (model == null || id.isEmpty) return fallback;
    return ListenableBuilder(
      listenable: model,
      builder: (_, _) {
        if (!model.belongsToRoom(roomId) || !model.ready) return fallback;
        final source = model.source;
        final row = source.entries
            .where((e) => e.id == id && !e.directory && !e.unavailable)
            .firstOrNull;
        final work = row?.work;
        if (work == null || (file?['work'] != null && file!['work'] != work)) {
          return fallback;
        }
        final poster = source.hasArtwork(work, 'poster')
            ? RoomArtwork(
                source: source,
                work: work,
                slot: 'poster',
                fallback: fallback,
              )
            : fallback;
        if (!source.hasArtwork(work, 'backdrop')) return poster;
        return RoomArtwork(
          source: source,
          work: work,
          slot: 'backdrop',
          placeholder: source.cachedArtwork(work, 'poster') == null
              ? fallback
              : poster,
          fallback: poster,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomId = (room['id'] ?? room['roomId'] ?? '').toString();
    final tagged = (playback['roomId'] ?? roomId).toString();
    final valid = roomId.isNotEmpty && tagged == roomId;
    final pb = valid ? playback : <String, dynamic>{};
    final id = (pb['fileId'] ?? '').toString();
    final remote = pb['remote'];
    final file = files
        .where(
          (f) =>
              id.isNotEmpty &&
              f['id'] == id &&
              (f['roomId'] == null || f['roomId'].toString() == roomId),
        )
        .firstOrNull;
    final hasMedia =
        valid && (id.isNotEmpty || remote is Map && remote.isNotEmpty);
    final title = roomId.isEmpty
        ? '加入一个放映室'
        : !hasMedia
        ? '还没选好今晚的片子'
        : _safeTitle(
            file?['title'] ??
                file?['originalName'] ??
                file?['name'] ??
                (remote is Map ? remote['name'] : null) ??
                pb['title'],
          );
    final pos = _seconds(pb['currentTime']);
    final duration = _seconds(pb['duration'] ?? file?['duration']);
    final overrun = hasMedia && pos != null && duration != null &&
        duration > 0 && pos > duration;
    final ratio = hasMedia && !overrun && pos != null && duration != null && duration > 0
        ? pos / duration
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final enlarged = MediaQuery.textScalerOf(context).scale(1) > 1.25;
        final height = constraints.maxWidth * (enlarged ? .96 : .73);
        final state = roomId.isEmpty
            ? '尚未加入房间'
            : !hasMedia
            ? '本房待选片'
            : overrun
            ? '进入查看播放状态'
            : pb['isPlaying'] == true
            ? '房间正在播放'
            : pb['isPlaying'] == false
            ? '房间已暂停'
            : '进入查看播放状态';
        return SizedBox(
          key: const ValueKey('home-current-playback'),
          height: height.clamp(238.0, 440.0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(25),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _cover(roomId, id, file),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x14040A24),
                        Color(0x22040A24),
                        Color(0xEE070E27),
                      ],
                      stops: [0, .35, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 14,
                  left: 14,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x88051530),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: hasMedia && pb['isPlaying'] == true
                                ? const Color(0xFF70F6CA)
                                : Colors.white60,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          state,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 23,
                          height: 1.18,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        overrun
                            ? '进度待同步'
                            : hasMedia && pos != null
                            ? ratio != null
                                  ? '${playbackClock(pos)} / ${playbackClock(duration!)}'
                                  : '当前进度 ${playbackClock(pos)}'
                            : roomId.isEmpty
                            ? '用房间号或进房码加入'
                            : '去片库挑一部，一起开始',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFE2E6FF),
                        ),
                      ),
                      if (ratio != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 3,
                            color: const Color(0xFFC2D4FF),
                            backgroundColor: Colors.white24,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      const SizedBox(height: 12),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          gradient: const LinearGradient(
                            colors: [
                              Color(0xFFE5F0FF),
                              Color(0xFFB0CAFF),
                              Color(0xFFC6BFFF),
                            ],
                          ),
                        ),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            foregroundColor: const Color(0xFF101835),
                            shadowColor: Colors.transparent,
                            minimumSize: const Size(0, 44),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: roomId.isEmpty
                              ? onJoin
                              : hasMedia
                              ? onEnter
                              : onPick,
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: Text(
                            roomId.isEmpty
                                ? '加入房间'
                                : hasMedia
                                ? '进入房间'
                                : '去片库选片',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      if (roomId.isNotEmpty && !hasMedia)
                        SizedBox(
                          height: 30,
                          child: TextButton(
                            onPressed: onEnter,
                            child: const Text(
                              '进入房间',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 独立绘制的静态月海灯塔氛围图，不作为影片封面或服务端媒体证据。
class _MoonSeaPainter extends CustomPainter {
  const _MoonSeaPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF25345A), Color(0xFF10233D), Color(0xFF080F25)],
        ).createShader(rect),
    );
    final w = size.width, h = size.height;
    // 稀疏星点、薄云与远山都保持静止，不引入计时器或网络素材。
    for (var i = 0; i < 34; i++) {
      final x = ((i * 43 + 19) % 101) / 101 * w;
      final y = ((i * 17 + 9) % 43) / 43 * h * .23;
      canvas.drawCircle(
        Offset(x, y),
        i % 6 == 0 ? 1 : .5,
        Paint()..color = const Color(0x80D9E9F0),
      );
    }
    for (var layer = 0; layer < 3; layer++) {
      final base = h * (.24 + layer * .035);
      final mountain = Path()..moveTo(0, base + 12);
      for (var i = 0; i <= 8; i++) {
        mountain.lineTo(w * i / 8, base + ((i * 19 + layer * 11) % 31) - 10);
      }
      mountain
        ..lineTo(w, h * .45)
        ..lineTo(0, h * .45)
        ..close();
      canvas.drawPath(
        mountain,
        Paint()
          ..color = [
            const Color(0xFF3D536B),
            const Color(0xFF2B425C),
            const Color(0xFF20354E),
          ][layer],
      );
    }
    canvas.drawCircle(
      Offset(w * .76, h * .16),
      32,
      Paint()
        ..shader =
            const RadialGradient(
              colors: [Color(0x55DAE7E0), Colors.transparent],
            ).createShader(
              Rect.fromCircle(center: Offset(w * .76, h * .16), radius: 32),
            ),
    );
    canvas.drawCircle(
      Offset(w * .76, h * .16),
      13,
      Paint()..color = const Color(0xFFE1E8D8),
    );
    final coast = Path()
      ..moveTo(0, h * .34)
      ..lineTo(w * .18, h * .29)
      ..lineTo(w * .31, h * .36)
      ..lineTo(w * .54, h * .31)
      ..lineTo(w, h * .38)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(coast, Paint()..color = const Color(0xFF20374E));
    canvas.drawRect(
      Rect.fromLTWH(0, h * .39, w, h * .61),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2C4B66), Color(0xFF090F24)],
        ).createShader(rect),
    );
    // 月下碎银倒影：越靠近观察者越宽、越淡。
    for (var i = 0; i < 19; i++) {
      final y = h * .40 + i * 4;
      final half = 3.0 + i * 1.5;
      canvas.drawLine(
        Offset(w * .76 - half + i % 3, y),
        Offset(w * .76 + half, y),
        Paint()
          ..strokeWidth = i % 3 == 0 ? 2 : 1
          ..color = const Color(0xFFD6E3DF).withValues(alpha: .35 - i * .014),
      );
    }
    final line = Paint()
      ..color = const Color(0x226EACC7)
      ..strokeWidth = 1;
    for (var i = 0; i < 16; i++) {
      final y = h * .41 + i * 9;
      canvas.drawLine(
        Offset(w * (.08 + i % 4 * .05), y),
        Offset(w * .88, y),
        line,
      );
    }
    final towerX = w * .85, towerY = h * .25;
    final cliff = Path()
      ..moveTo(w, h * .37)
      ..lineTo(w * .9, h * .38)
      ..lineTo(w * .81, h * .43)
      ..lineTo(w * .77, h * .53)
      ..lineTo(w, h * .61)
      ..close();
    canvas.drawPath(cliff, Paint()..color = const Color(0xFF14273A));
    canvas.drawPath(
      Path()
        ..moveTo(towerX + 1, towerY)
        ..lineTo(towerX + 10, towerY)
        ..lineTo(towerX + 15, h * .43)
        ..lineTo(towerX - 4, h * .43)
        ..close(),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF526B80), Color(0xFFC0C7BC), Color(0xFF64788A)],
        ).createShader(Rect.fromLTWH(towerX - 4, towerY, 19, h * .18)),
    );
    canvas.drawRect(
      Rect.fromLTWH(towerX - 3, towerY - 6, 15, 7),
      Paint()..color = const Color(0xFFEDCF98),
    );
    final beam = Path()
      ..moveTo(towerX, towerY - 4)
      ..lineTo(w * .43, towerY - 25)
      ..lineTo(w * .43, towerY + 9)
      ..close();
    canvas.drawPath(beam, Paint()..color = const Color(0x18FFE8AA));
    canvas.drawCircle(
      Offset(towerX + 5, towerY - 4),
      17,
      Paint()
        ..shader =
            const RadialGradient(
              colors: [Color(0x90FFE1A1), Colors.transparent],
            ).createShader(
              Rect.fromCircle(
                center: Offset(towerX + 5, towerY - 4),
                radius: 17,
              ),
            ),
    );
    canvas.drawRect(
      Rect.fromLTWH(towerX - 2, towerY - 9, 15, 11),
      Paint()..color = const Color(0xFFEBCF94),
    );
    canvas.drawLine(
      Offset(towerX + 5, towerY - 9),
      Offset(towerX + 5, towerY + 2),
      Paint()
        ..color = const Color(0xFF283A50)
        ..strokeWidth = 1.5,
    );
    canvas.drawPath(
      Path()
        ..moveTo(towerX - 6, towerY - 10)
        ..lineTo(towerX + 5, towerY - 19)
        ..lineTo(towerX + 17, towerY - 10)
        ..close(),
      Paint()..color = const Color(0xFF1B2D43),
    );
    final boatX = w * .56, boatY = h * .43;
    canvas.drawPath(
      Path()
        ..moveTo(boatX - 7, boatY)
        ..lineTo(boatX + 8, boatY)
        ..lineTo(boatX + 4, boatY + 3)
        ..lineTo(boatX - 4, boatY + 3)
        ..close(),
      Paint()..color = const Color(0xFFADBDC5),
    );
    canvas.drawPath(
      Path()
        ..moveTo(boatX, boatY - 16)
        ..lineTo(boatX, boatY - 2)
        ..lineTo(boatX - 7, boatY - 2)
        ..close(),
      Paint()..color = const Color(0xFFCFD8D7),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0x66070D22), Color(0xF5070D22)],
          stops: [0, .38, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _MoonSeaPainter oldDelegate) => false;
}

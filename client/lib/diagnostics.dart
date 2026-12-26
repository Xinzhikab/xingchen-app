import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'auth_service.dart';
import 'video_log.dart';
import 'artwork_log.dart';

class DiagnosticsOverlay extends StatefulWidget {
  const DiagnosticsOverlay({super.key});
  @override
  State<DiagnosticsOverlay> createState() => _DiagnosticsState();
}

class _DiagnosticsState extends State<DiagnosticsOverlay> {
  bool expanded = false, copied = false;
  int tabIndex = 0;
  Offset? anchor;
  final network = NetworkLogController.instance;
  final playback = VideoLog.instance;
  final artwork = ArtworkLog.instance;
  String line(NetworkLogEntry entry) => entry.time.toString().substring(11, 19);
  Color color(NetworkLogLevel level) => switch (level) {
    NetworkLogLevel.success => const Color(0xff70e4ac),
    NetworkLogLevel.warning => const Color(0xffffca71),
    NetworkLogLevel.error => const Color(0xffff9595),
    NetworkLogLevel.info => const Color(0xffd3e3ff),
  };
  @override
  Widget build(BuildContext context) {
    final recovering = AuthService.instance.recovering;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          8,
          8,
          8,
          MediaQuery.viewInsetsOf(context).bottom + 8,
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: LayoutBuilder(
            builder: (_, bounds) {
              final size = bounds.biggest;
              if (size.height < 42 || size.width < 48) {
                return const SizedBox.shrink();
              }
              return ListenableBuilder(
                listenable: Listenable.merge([
                  network,
                  playback,
                  artwork,
                  recovering,
                ]),
                builder: (_, _) {
                  final logs = network.entries;
                  final error = logs.any(
                    (e) => e.level == NetworkLogLevel.error,
                  );
                  final status = recovering.value
                      ? '正在重连'
                      : network.connected
                      ? '已连接'
                      : error
                      ? '连接异常'
                      : logs.isEmpty
                      ? '待连接'
                      : '未连接';
                  final dot = network.connected && !recovering.value
                      ? color(NetworkLogLevel.success)
                      : color(
                          error
                              ? NetworkLogLevel.error
                              : NetworkLogLevel.warning,
                        );
                  final entries = tabIndex == 1
                      ? playback.entries
                      : tabIndex == 2
                      ? artwork.entries
                      : logs;
                  final open =
                      expanded && size.height >= 120 && size.width >= 235;
                  final width = open
                      ? size.width.clamp(0, 344).toDouble()
                      : size.width.clamp(0, 122).toDouble();
                  final height = open
                      ? size.height.clamp(0, 316).toDouble()
                      : 40.0;
                  final maxX = size.width - width, maxY = size.height - height;
                  final right = (anchor?.dx ?? 4).clamp(0.0, maxX).toDouble();
                  final bottom = (anchor?.dy ?? 72).clamp(0.0, maxY).toDouble();
                  void move(DragUpdateDetails e) => setState(
                    () => anchor = Offset(
                      (right - e.delta.dx).clamp(0.0, maxX).toDouble(),
                      (bottom - e.delta.dy).clamp(0.0, maxY).toDouble(),
                    ),
                  );
                  return Stack(
                    children: [
                      Positioned(
                        right: right,
                        bottom: bottom,
                        width: width,
                        height: height,
                        child: Material(
                          color: const Color(0xf5182342),
                          elevation: 6,
                          clipBehavior: Clip.antiAlias,
                          borderRadius: BorderRadius.circular(open ? 16 : 22),
                          child: open
                              ? panel(entries, status, dot, move, artwork)
                              : chip(logs, status, dot, move),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget chip(
    List<NetworkLogEntry> logs,
    String status,
    Color dot,
    GestureDragUpdateCallback move,
  ) => GestureDetector(
    key: const Key('network-float'),
    behavior: HitTestBehavior.opaque,
    onPanUpdate: move,
    onTap: () => setState(() {
      expanded = true;
      copied = false;
    }),
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_tethering, size: 17, color: dot),
            const SizedBox(width: 6),
            Text(
              '网络 $status',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (logs.isNotEmpty)
              Text(
                '  ${logs.length}',
                style: TextStyle(color: dot, fontSize: 11),
              ),
          ],
        ),
      ),
    ),
  );
  Widget panel(
    List<NetworkLogEntry> entries,
    String status,
    Color dot,
    GestureDragUpdateCallback move,
    ArtworkLog artwork,
  ) {
    Widget tab(String title, int index) => Expanded(
      child: TextButton(
        onPressed: () => setState(() {
          tabIndex = index;
          copied = false;
        }),
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          foregroundColor: tabIndex == index
              ? Colors.white
              : const Color(0xffafbed8),
          backgroundColor: tabIndex == index ? const Color(0xff374e78) : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(title, style: const TextStyle(fontSize: 13)),
      ),
    );
    Widget action(String label, IconData icon, VoidCallback onTap) => Semantics(
      label: label,
      button: true,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 19, color: Colors.white),
      ),
    );

    return Column(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: move,
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.wifi_tethering, size: 17, color: dot),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
              if (tabIndex != 0)
                action(
                  copied ? '已复制' : '复制视频日志',
                  copied ? Icons.check : Icons.copy_rounded,
                  () async {
                    if (entries.isEmpty) return;
                    await Clipboard.setData(
                      ClipboardData(
                        text: entries
                            .map((e) => '${line(e)}  ${e.message}')
                            .join('\n'),
                      ),
                    );
                    if (mounted) {
                      setState(() => copied = true);
                    }
                  },
                ),
              action('清空日志', Icons.delete_outline, () {
                if (tabIndex == 1) {
                  playback.clear();
                } else if (tabIndex == 2) {
                  artwork.clear();
                } else {
                  network.clear();
                }
                setState(() => copied = false);
              }),
              action(
                '收起',
                Icons.keyboard_arrow_down,
                () => setState(() => expanded = false),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [tab('网络日志', 0), tab('视频加载', 1), tab('海报', 2)]),
        ),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Text(
                    tabIndex == 1
                        ? '播放视频后显示加载过程'
                        : tabIndex == 2
                        ? '打开片库或详情页后显示海报过程'
                        : '暂无网络日志',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                )
              : ListView.builder(
                  key: ValueKey(tabIndex),
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final entry = entries[entries.length - i - 1];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            line(entry),
                            style: const TextStyle(
                              color: Color(0xffa4b5d5),
                              fontSize: 11,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              entry.message,
                              style: TextStyle(
                                color: color(entry.level),
                                fontSize: 12,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

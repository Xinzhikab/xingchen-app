import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:xingchen/auth_service.dart' show NetworkLogLevel;
import 'package:xingchen/video_log.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/connected_tabs.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/bean/widget/empty_state_widget.dart';
import 'package:xingchen/kazumi/bean/widget/tonal_card.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';

void showVideoDetailsSheet(
  BuildContext context, {
  required PlayerController playerController,
}) {
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black38,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    transitionBuilder: (context, animation, secondary, child) =>
        SlideTransition(
          position:
              Tween<Offset>(
                begin:
                    MediaQuery.orientationOf(context) == Orientation.landscape
                    ? const Offset(1, 0)
                    : const Offset(0, 0.12),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
          child: FadeTransition(opacity: animation, child: child),
        ),
    pageBuilder: (context, animation, secondary) => LayoutBuilder(
      builder: (context, constraints) {
        final child = Padding(
          padding: const EdgeInsets.only(top: 16),
          child: _VideoDetailsSheet(playerController: playerController),
        );
        if (constraints.maxWidth > constraints.maxHeight) {
          return Align(
            alignment: Alignment.centerRight,
            child: VideoSidePanelSurface(
              width: constraints.maxWidth,
              child: child,
            ),
          );
        }
        return SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: 560,
                height:
                    (constraints.maxHeight -
                        MediaQuery.paddingOf(context).vertical -
                        24) *
                    0.86,
                child: Theme(
                  data: ThemeData.from(
                    colorScheme: ColorScheme.fromSeed(
                      seedColor: Theme.of(context).colorScheme.primary,
                      brightness: Brightness.dark,
                    ),
                  ),
                  child: GlassSurface(
                    radius: 28,
                    useBackdropBlur: false,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _LogEntry {
  const _LogEntry({
    required this.raw,
    required this.level,
    required this.prefix,
    required this.message,
  });

  static final RegExp _pattern = RegExp(
    r'^PlayerLog\(prefix: (.*?), level: (.*?), text: (.*)\)$',
    dotAll: true,
  );

  factory _LogEntry.parse(String raw) {
    final match = _pattern.firstMatch(raw);
    if (match == null) {
      return _LogEntry(raw: raw, level: '', prefix: '', message: raw);
    }
    return _LogEntry(
      raw: raw,
      level: match.group(2)!.trim(),
      prefix: match.group(1)!.trim(),
      message: match.group(3)!.trim(),
    );
  }

  final String raw;
  final String level;
  final String prefix;
  final String message;

  bool get isProblem => level == 'fatal' || level == 'error' || level == 'warn';
}

class _VideoDetailsSheet extends StatefulWidget {
  const _VideoDetailsSheet({required this.playerController});

  final PlayerController playerController;

  @override
  State<_VideoDetailsSheet> createState() => _VideoDetailsSheetState();
}

class _VideoDetailsSheetState extends State<_VideoDetailsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
  );
  final ScrollController _logScrollController = ScrollController();
  bool _logInitialScrollDone = false;
  int _lastLogCount = 0;

  PlayerController get playerController => widget.playerController;

  @override
  void dispose() {
    _tabController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  void _copyToClipboard(BuildContext context, String value) {
    Clipboard.setData(ClipboardData(text: _safeText(value)));
    KazumiDialog.showToast(message: '已复制到剪贴板', context: context);
  }

  String _safeText(String value) {
    if (value.trim().isEmpty || value.trim() == 'null') return '';
    final urls = value.replaceAllMapped(
      RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false),
      (match) {
        final uri = Uri.tryParse(match.group(0)!);
        if (uri == null || uri.host.isEmpty) return '[已隐藏地址]';
        final port = uri.hasPort ? ':${uri.port}' : '';
        return '${uri.scheme}://${uri.host}$port';
      },
    );
    return urls
        .replaceAll(
          RegExp(r'\bBearer\s+[^\s,;)]+', caseSensitive: false),
          'Bearer [已隐藏]',
        )
        .replaceAllMapped(
          RegExp(
            r'''\b(token|access_token|refresh_token|authorization|cookie|password|credential|signature|sign|secret|api[_-]?key)\b["']?\s*[:=]\s*[^\r\n]+''',
            caseSensitive: false,
          ),
          (match) => '${match.group(1)}=[已隐藏]',
        );
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              MaterialBottomSheetHeader(
                title: '播放信息',
                onClose: () => Navigator.of(context).pop(),
              ),
              ConnectedTabs(
                padding: materialBottomSheetTabsPadding,
                controller: _tabController,
                labels: const ['概览', '日志'],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [_buildStatusTab(context), _buildLogTab(context)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusTab(BuildContext context) {
    return Observer(
      builder: (context) {
        final debug = playerController.debug;
        if (playerController.playback.usingMedia3) {
          return _buildMedia3Status(context);
        }
        final theme = Theme.of(context);
        final resolution = debug.playerWidth > 0 && debug.playerHeight > 0
            ? '${debug.playerWidth} × ${debug.playerHeight}'
            : '等待画面';
        return ListView(
          key: const PageStorageKey('video-details-overview'),
          padding: materialBottomSheetContentPadding,
          children: [
            _statusField(context, '播放内核', 'MPV'),
            ContentSection(
              title: '画面与声音',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(resolution, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _metric(
                          context,
                          '视频码率',
                          debug.playerVideoBitrate,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _metric(
                          context,
                          '音频码率',
                          debug.playerAudioBitrate,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '媒体',
              children: [
                _statusField(
                  context,
                  '媒体地址',
                  playerController.videoUrl,
                  compact: true,
                ),
                _statusField(
                  context,
                  '播放列表',
                  debug.playerPlaylist,
                  compact: true,
                ),
              ],
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '技术信息',
              children: [
                ExpansionTile(
                  key: const PageStorageKey('video-parameters'),
                  title: const Text('视频参数'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    _statusField(context, '编码参数', debug.playerVideoParams),
                    _statusField(context, '轨道', debug.playerVideoTracks),
                  ],
                ),
                ExpansionTile(
                  key: const PageStorageKey('audio-parameters'),
                  title: const Text('音频参数'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    _statusField(context, '编码参数', debug.playerAudioParams),
                    _statusField(context, '轨道', debug.playerAudioTracks),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildMedia3Status(BuildContext context) {
    final session = playerController.playback.media3!;
    final data = session.telemetry;
    String duration(int? ms) {
      if (ms == null) return '尚未获取';
      final seconds = ms ~/ 1000;
      return '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    }

    String size(int? bytes) {
      if (bytes == null) return '尚未获取';
      if (bytes >= 1024 * 1024) {
        return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
      }
      return '${(bytes / 1024).toStringAsFixed(2)} KB';
    }

    String track(String mime, String codecs) =>
        [mime, codecs].where((v) => v.isNotEmpty).join(' · ');
    final resolution = (data.width ?? 0) > 0 && (data.height ?? 0) > 0
        ? '${data.width} × ${data.height}'
        : '等待画面';
    return SingleChildScrollView(
      key: const PageStorageKey('video-details-media3'),
      padding: materialBottomSheetContentPadding,
      child: Column(
        children: [
          ContentSection.group(
            title: '画面与声音',
            children: [
              _statusField(
                context,
                '播放内核',
                'Media3（${VideoLog.decoderMode(data.decoderMode)}）',
              ),
              _statusField(context, '分辨率', resolution),
              _statusField(
                context,
                '视频轨道',
                track(data.videoMime, data.videoCodecs),
              ),
              _statusField(
                context,
                '帧率',
                data.fps == null ? '' : '${data.fps!.toStringAsFixed(2)} fps',
              ),
              _statusField(
                context,
                '视频解码器',
                [
                  data.videoDecoder,
                  VideoLog.decoderMode(data.decoderMode),
                ].join(' · '),
              ),
              _statusField(
                context,
                '音频轨道',
                track(data.audioMime, data.audioCodecs),
              ),
              _statusField(
                context,
                '声道',
                data.channels == null ? '' : '${data.channels} channels',
              ),
              _statusField(
                context,
                '采样率',
                data.sampleRate == null ? '' : '${data.sampleRate} Hz',
              ),
              _statusField(
                context,
                '音频解码器',
                [
                  data.audioDecoder,
                  VideoLog.decoderMode(data.audioDecoderMode),
                ].join(' · '),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ContentSection.group(
            title: '播放与缓冲',
            children: [
              _statusField(
                context,
                '播放状态',
                data.buffering == true
                    ? '缓冲中'
                    : data.playing == true
                    ? '播放中'
                    : data.playing == false
                    ? '已暂停'
                    : '尚未获取',
              ),
              _statusField(
                context,
                '播放位置 / 总时长',
                '${duration(data.positionMs)} / ${duration(data.durationMs)}',
              ),
              _statusField(context, '已缓冲位置', duration(data.bufferedMs)),
              _statusField(
                context,
                '前方缓冲 ahead',
                data.aheadMs == null
                    ? ''
                    : '${(data.aheadMs! / 1000).toStringAsFixed(2)} s',
              ),
              _statusField(context, '累计读取', size(data.bytes)),
              _statusField(context, '已渲染帧数', data.frames?.toString() ?? ''),
              _statusField(
                context,
                '播放倍速',
                '${(data.speed ?? session.speed).toStringAsFixed(2)}×',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _safeText(value).isEmpty ? '—' : _safeText(value),
          style: theme.textTheme.titleMedium,
        ),
      ],
    );
  }

  Widget _statusField(
    BuildContext context,
    String label,
    String value, {
    bool compact = false,
  }) {
    final safeValue = _safeText(value);
    return ListTile(
      title: Text(label),
      subtitle: Text(
        safeValue.isEmpty ? '尚未获取' : safeValue,
        maxLines: compact ? 2 : null,
        overflow: compact ? TextOverflow.ellipsis : null,
      ),
      trailing: safeValue.isEmpty
          ? null
          : IconButton(
              tooltip: '复制$label',
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              onPressed: () => _copyToClipboard(context, value),
            ),
      onTap: safeValue.isEmpty
          ? null
          : () => _copyToClipboard(context, safeValue),
    );
  }

  // Follow new logs only while the user stays near the bottom.
  void _scheduleLogAutoScroll(int logCount) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logScrollController.hasClients) {
        return;
      }
      final position = _logScrollController.position;
      if (!_logInitialScrollDone) {
        _logInitialScrollDone = true;
        _lastLogCount = logCount;
        position.jumpTo(position.maxScrollExtent);
        return;
      }
      if (logCount != _lastLogCount) {
        _lastLogCount = logCount;
        if (position.maxScrollExtent - position.pixels < 120) {
          position.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  Widget _buildLogTab(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: VideoLog.instance,
      builder: (context, child) => Observer(
        builder: (context) {
          final playerLogs = playerController.debug.playerLog;
          final logs =
              playerController.playback.usingMedia3 && playerLogs.isEmpty
              ? VideoLog.instance.entries.map((entry) {
                  final level = switch (entry.level) {
                    NetworkLogLevel.error => 'error',
                    NetworkLogLevel.warning => 'warn',
                    NetworkLogLevel.success => 'status',
                    NetworkLogLevel.info => 'info',
                  };
                  final time = entry.time.toIso8601String().substring(11, 23);
                  return _LogEntry(
                    raw: '[$time] $level ${entry.message}',
                    level: level,
                    prefix: time,
                    message: entry.message,
                  );
                }).toList()
              : playerLogs.map(_LogEntry.parse).toList();
          _scheduleLogAutoScroll(logs.length);
          return Padding(
            padding: materialBottomSheetContentPadding,
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      '${logs.length} 条记录',
                      style: theme.textTheme.labelMedium,
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: logs.isEmpty
                          ? null
                          : () => _copyToClipboard(
                              context,
                              logs.map((entry) => entry.raw).join('\n'),
                            ),
                      icon: const Icon(Icons.content_copy_rounded, size: 18),
                      label: const Text('复制全部'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: TonalCard(
                    child: logs.isEmpty
                        ? const GeneralEmptyState(
                            icon: Icons.receipt_long_rounded,
                            title: '还没有运行日志',
                            compact: true,
                          )
                        : ListView.builder(
                            key: const PageStorageKey('videoDetailsLogList'),
                            controller: _logScrollController,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            itemCount: logs.length,
                            itemBuilder: (context, index) =>
                                _buildLogRow(context, logs[index]),
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildLogRow(BuildContext context, _LogEntry entry) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final levelColor = switch (entry.level) {
      'fatal' || 'error' => colorScheme.error,
      'warn' => colorScheme.tertiary,
      'info' || 'status' => colorScheme.primary,
      _ => colorScheme.outline,
    };

    return InkWell(
      onTap: () => _copyToClipboard(context, entry.raw),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Text.rich(
          TextSpan(
            children: [
              if (entry.level.isNotEmpty)
                TextSpan(
                  text: '${_safeText(entry.level)} ',
                  style: TextStyle(
                    color: levelColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (entry.prefix.isNotEmpty)
                TextSpan(
                  text: '${_safeText(entry.prefix)}  ',
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              TextSpan(
                text: _safeText(entry.message),
                style: TextStyle(
                  color: entry.isProblem
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.4,
            fontFamily: 'monospace',
            fontFamilyFallback: const ['Consolas', 'Menlo', 'Roboto Mono'],
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/bean/widget/scroll_field.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';

class TimedShutdownService {
  static final TimedShutdownService _instance =
      TimedShutdownService._internal();
  factory TimedShutdownService() => _instance;
  TimedShutdownService._internal();

  Timer? _shutdownTimer;
  int _remainingSeconds = 0;
  KazumiDialogHandle<void>? _expiryDialog;
  int _lastSetMinutes = 0;
  VoidCallback? _onExpiredCallback;

  final ValueNotifier<int> remainingSecondsNotifier = ValueNotifier<int>(0);

  /// Bumped every time the timer actually expires, so the mounted player panel
  /// can drop its resume ownership without the service holding a stale widget.
  final ValueNotifier<int> expiryTicks = ValueNotifier<int>(0);
  final ValueNotifier<int> setMinutesNotifier = ValueNotifier<int>(0);

  bool get isActive => _shutdownTimer != null && _shutdownTimer!.isActive;
  int get setMinutes => setMinutesNotifier.value;

  void start(int minutes, {VoidCallback? onExpired}) {
    cancel();
    if (minutes <= 0) return;

    _lastSetMinutes = minutes;
    _remainingSeconds = minutes * 60;
    remainingSecondsNotifier.value = _remainingSeconds;
    setMinutesNotifier.value = minutes;
    _onExpiredCallback = onExpired;
    _shutdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_remainingSeconds > 0) {
        _remainingSeconds--;
        remainingSecondsNotifier.value = _remainingSeconds;
      }

      if (_remainingSeconds <= 0) {
        timer.cancel();
        _shutdownTimer = null;
        _onTimerExpired();
      }
    });
  }

  void cancel() {
    _shutdownTimer?.cancel();
    _shutdownTimer = null;
    _remainingSeconds = 0;
    _onExpiredCallback = null;
    if (remainingSecondsNotifier.value != 0) {
      remainingSecondsNotifier.value = 0;
    }
    if (setMinutesNotifier.value != 0) {
      setMinutesNotifier.value = 0;
    }
    _expiryDialog?.dismiss();
    _expiryDialog = null;
  }

  void _onTimerExpired() {
    setMinutesNotifier.value = 0;
    expiryTicks.value++;
    final callback = _onExpiredCallback;
    _onExpiredCallback = null;
    try {
      callback?.call();
    } catch (e) {
      KazumiLogger().e(
        'TimedShutdownService: onExpired callback failed',
        error: e,
      );
    }

    if (!isActive) unawaited(_showTimerExpiredDialog(callback));
  }

  static BuildContext? get _navigatorContext =>
      rootNavigatorKey.currentContext ??
      KazumiDialog.observer.navigator?.context;

  Future<void> _showTimerExpiredDialog(VoidCallback? callback) async {
    final context = _navigatorContext;
    if (context == null || !context.mounted || _expiryDialog != null) return;
    final dialog = _expiryDialog = KazumiDialogHandle<void>();
    void close() => dialog.dismiss();
    void repeat() {
      if (!dialog.isActive) return;
      // start() cancels the previous timer and its exact route, even if covered.
      start(_lastSetMinutes, onExpired: callback);
      KazumiDialog.showToast(message: '已重新开始 $_lastSetMinutes 分钟定时');
    }

    try {
      await PlayerSheet.expiry.show<void>(
        context,
        handle: dialog,
        builder: (_) => PlayerSheetBody(
          header: MaterialBottomSheetHeader(
            title: '定时关闭',
            description: '定时时间已到，视频已暂停',
            onClose: close,
          ),
          children: [
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(onPressed: repeat, child: const Text('重复')),
                FilledButton(onPressed: close, child: const Text('关闭')),
              ],
            ),
          ],
        ),
      );
    } finally {
      if (identical(_expiryDialog, dialog)) _expiryDialog = null;
    }
  }

  String formatRemainingTime() {
    int totalSeconds = remainingSecondsNotifier.value;
    if (totalSeconds <= 0) return '00:00';
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String formatMinutesToDisplay(int totalMinutes) {
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours > 0 && minutes > 0) {
      return '$hours 小时 $minutes 分钟';
    } else if (hours > 0) {
      return '$hours 小时';
    } else {
      return '$minutes 分钟';
    }
  }

  static Future<void> showCustomTimerDialog({
    BuildContext? context,
    bool useSidePanel = false,
    VoidCallback? onExpired,
  }) async {
    final host = context ?? _navigatorContext;
    if (host == null || !host.mounted) return;
    await PlayerSheet.timer.show<void>(
      host,
      useSidePanel:
          useSidePanel ||
          MediaQuery.orientationOf(host) == Orientation.landscape,
      builder: (_) => _CustomTimerDialog(onExpired: onExpired),
    );
  }
}

class _CustomTimerDialog extends StatefulWidget {
  const _CustomTimerDialog({required this.onExpired});

  final VoidCallback? onExpired;

  @override
  State<_CustomTimerDialog> createState() => _CustomTimerDialogState();
}

class _CustomTimerDialogState extends State<_CustomTimerDialog> {
  int _hours = 0;
  int _minutes = 0;

  int get _totalMinutes => _hours * 60 + _minutes;

  void _confirm() {
    if (_totalMinutes == 0 || ModalRoute.of(context)?.isCurrent != true) return;
    final totalMinutes = _totalMinutes;
    KazumiDialog.dismiss(context: context);
    TimedShutdownService().start(totalMinutes, onExpired: widget.onExpired);
    KazumiDialog.showToast(
      message:
          '已设置 ${TimedShutdownService().formatMinutesToDisplay(totalMinutes)} 后定时关闭',
    );
  }

  Widget _buildField({
    required String label,
    required int itemCount,
    required ValueChanged<int> onChanged,
  }) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ScrollField(
          itemCount: itemCount,
          semanticLabel: label,
          onChanged: onChanged,
        ),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSeparator() {
    final theme = Theme.of(context);
    return SizedBox(
      width: 16,
      height: ScrollField.height,
      child: OverflowBox(
        minWidth: 0,
        minHeight: 0,
        maxWidth: double.infinity,
        maxHeight: double.infinity,
        child: Transform.translate(
          offset: const Offset(0, -4),
          child: ExcludeSemantics(
            child: Text(
              ':',
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: ScrollField.maxTextScaleFactor),
              style: theme.textTheme.displayLarge?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PlayerSheetBody(
    header: MaterialBottomSheetHeader(
      title: '自定义定时关闭',
      description: '到达设定时间后自动暂停播放',
      onClose: () => KazumiDialog.dismiss(context: context),
    ),
    children: [
      ContentSection.group(
        title: '定时时长',
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: _buildField(
                    label: '小时',
                    itemCount: 25,
                    onChanged: (index) => setState(() => _hours = index),
                  ),
                ),
                _buildSeparator(),
                Flexible(
                  child: _buildField(
                    label: '分钟',
                    itemCount: 60,
                    onChanged: (index) => setState(() => _minutes = index),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => KazumiDialog.dismiss(context: context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _totalMinutes > 0 ? _confirm : null,
            child: const Text('开始'),
          ),
        ],
      ),
    ],
  );
}

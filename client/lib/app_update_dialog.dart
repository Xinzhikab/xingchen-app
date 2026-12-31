import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'ui/liquid_glass/controls.dart';
import 'ui/liquid_glass/surfaces.dart';

final _playbackOwners = <Object>{};
final _playbackActive = ValueNotifier(false);
_AppUpdateRoute? _updateRoute;

class _AppUpdateRoute extends DialogRoute<Object?> {
  _AppUpdateRoute({
    required super.context,
    required super.themes,
    required super.builder,
    required this.onClosing,
  }) : super(barrierDismissible: false);

  final VoidCallback onClosing;

  @override
  void didComplete(Object? result) {
    onClosing();
    super.didComplete(result);
  }
}

void setAppUpdatePlaybackActive(Object owner, bool active) {
  if (active) {
    _playbackOwners.add(owner);
  } else {
    _playbackOwners.remove(owner);
  }
  _playbackActive.value = _playbackOwners.isNotEmpty;
  if (!active) return;
  final route = _updateRoute;
  if (route != null && route.isActive) {
    // Remove this route even when another modal is above it.
    route.navigator?.removeRoute(route);
  }
}

Future<void> showAppUpdateDialog(
  BuildContext context, {
  AppUpdate? service,
  UpdateCheck? result,
}) async {
  if (_updateRoute != null || _playbackActive.value || !context.mounted) return;
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialogKey = GlobalKey<_AppUpdateDialogState>();
  late final _AppUpdateRoute route;
  route = _AppUpdateRoute(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    onClosing: () => dialogKey.currentState?._cancelPendingInstall(),
    builder: (_) => ValueListenableBuilder<bool>(
      valueListenable: _playbackActive,
      // Also remove the blur if a normal dismissal is already animating.
      builder: (_, playing, _) => playing
          ? const SizedBox.shrink()
          : AppUpdateDialog(
              key: dialogKey,
              service: service ?? AppUpdate.instance,
              result: result,
              isRouteActive: () => route.isActive && !_playbackActive.value,
            ),
    ),
  );
  _updateRoute = route;
  try {
    await navigator.push(route);
    await route.completed;
  } finally {
    if (identical(_updateRoute, route)) _updateRoute = null;
  }
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.service,
    this.result,
    this.isRouteActive,
  });

  final AppUpdate service;
  final UpdateCheck? result;
  final bool Function()? isRouteActive;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  UpdateCheck? _result;
  UpdateDownload? _download;
  UpdateDownloadProgress? _progress;
  File? _verified;
  bool _checking = false;
  int _generation = 0;
  int? _activeOperation;
  bool _needsPermission = false;
  bool _openedSettings = false;
  bool _downloadFailed = false;
  bool _installFailed = false;
  bool _installationRequested = false;
  bool _nativeInstallPending = false;
  bool _installerLeftApp = false;
  bool _cancelling = false;
  String? _status;

  bool get _busy => _activeOperation != null;
  bool get _isActive => mounted && (widget.isRouteActive?.call() ?? true);

  int? _beginOperation() {
    if (!_isActive || _busy) return null;
    final operation = ++_generation;
    setState(() => _activeOperation = operation);
    return operation;
  }

  bool _ownsOperation(int operation) =>
      _isActive && _activeOperation == operation;

  void _endOperation(int operation) {
    if (_ownsOperation(operation)) {
      setState(() => _activeOperation = null);
    }
  }

  AppUpdate get _service => widget.service;
  UpdateRelease? get _release => _result?.release;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _result = widget.result;
    if (_result == null) unawaited(_check());
  }

  @override
  void dispose() {
    _activeOperation = null;
    WidgetsBinding.instance.removeObserver(this);
    _download?.cancel();
    _cancelPendingInstall();
    super.dispose();
  }

  void _cancelPendingInstall() {
    if (!_nativeInstallPending) return;
    _nativeInstallPending = false;
    unawaited(_sendInstallCancellation());
  }

  Future<void> _sendInstallCancellation() async {
    try {
      await _service.platform.cancelInstall();
    } on Exception {
      // The Android bridge also cancels pending installs when it detaches.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isActive && _installationRequested) {
      if (state == AppLifecycleState.inactive ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused) {
        _installerLeftApp = true;
      } else if (state == AppLifecycleState.resumed && _installerLeftApp) {
        setState(() {
          _installationRequested = false;
          _installerLeftApp = false;
        });
      }
    }
    if (state == AppLifecycleState.resumed &&
        _needsPermission &&
        _openedSettings &&
        _verified != null) {
      unawaited(_refreshPermission());
    }
  }

  Future<void> _refreshPermission() async {
    final generation = _generation;
    try {
      final allowed = await _service.platform.canInstall();
      if (_isActive &&
          generation == _generation &&
          allowed &&
          _needsPermission) {
        setState(() {
          _needsPermission = false;
          _status = '安装权限已开启，可以继续安装。';
        });
      }
    } on Exception {
      // The install button can still retry the permission check.
    }
  }

  Future<void> _check() async {
    if (!_isActive || _checking) return;
    setState(() {
      _checking = true;
      _status = null;
    });
    try {
      final result = await _service.check();
      if (_isActive) setState(() => _result = result);
    } on Exception {
      if (_isActive) setState(() => _status = '暂时无法获取更新，请检查网络后重试。');
    } finally {
      if (_isActive) setState(() => _checking = false);
    }
  }

  Future<void> _startDownload() async {
    final release = _release;
    if (release == null) return;
    final operation = _beginOperation();
    if (operation == null) return;
    setState(() {
      _progress = null;
      _downloadFailed = false;
      _installFailed = false;
      _openedSettings = false;
      _needsPermission = false;
      _verified = null;
      _cancelling = false;
      _status = null;
    });
    try {
      final job = _service.download(
        release,
        onProgress: (value) {
          if (_ownsOperation(operation) && !_cancelling) {
            setState(() => _progress = value);
          }
        },
      );
      setState(() => _download = job);
      final file = await job.result;
      if (!_ownsOperation(operation)) return;
      if (_cancelling) {
        setState(() => _status = '下载已取消。');
        return;
      }
      setState(() {
        _verified = file;
        _download = null;
      });
      await _installVerified(operation, file, release);
    } on UpdateCancelled {
      if (_ownsOperation(operation)) setState(() => _status = '下载已取消。');
    } catch (_) {
      if (_ownsOperation(operation)) {
        setState(() {
          _downloadFailed = true;
          _status = '所有线路暂时无法下载或未通过校验，可重试或在浏览器中下载。';
        });
      }
    } finally {
      if (_ownsOperation(operation)) {
        setState(() {
          _download = null;
          _cancelling = false;
          _activeOperation = null;
        });
      }
    }
  }

  void _cancelDownload() {
    final job = _download;
    if (!_isActive || job == null || _cancelling) return;
    setState(() => _cancelling = true);
    // Keep the operation locked until the download finishes deleting its .part.
    job.cancel();
  }

  Future<void> _install() async {
    final file = _verified;
    final release = _release;
    if (file == null || release == null || _installationRequested) return;
    final operation = _beginOperation();
    if (operation == null) return;
    try {
      await _installVerified(operation, file, release);
    } finally {
      _endOperation(operation);
    }
  }

  Future<void> _installVerified(
    int operation,
    File file,
    UpdateRelease release,
  ) async {
    if (!_ownsOperation(operation)) return;
    setState(() {
      _installFailed = false;
      _status = null;
    });
    try {
      final allowed = await _service.platform.canInstall();
      if (!_ownsOperation(operation)) return;
      if (!allowed) {
        setState(() {
          _needsPermission = true;
          _status = '安装包已校验。请在系统设置中允许星辰安装未知应用。';
        });
        return;
      }
      setState(() {
        _needsPermission = false;
        _installationRequested = true;
        _installerLeftApp = false;
      });
      _nativeInstallPending = true;
      try {
        await _service.install(file, release);
      } finally {
        _nativeInstallPending = false;
      }
      if (_ownsOperation(operation)) {
        setState(() => _status = '请在系统安装器中确认更新。');
      }
    } on UpdateCancelled {
      if (_ownsOperation(operation)) {
        setState(() {
          _installationRequested = false;
          _installerLeftApp = false;
          _status = '已取消安装。';
        });
      }
    } on Exception {
      if (_ownsOperation(operation)) {
        setState(() {
          _installationRequested = false;
          _installerLeftApp = false;
          _installFailed = true;
          _status = '无法启动安装，请重试。若安装包已被系统清理，请重新下载。';
        });
      }
    }
  }

  Future<void> _openPermission() async {
    final operation = _beginOperation();
    if (operation == null) return;
    setState(() => _openedSettings = true);
    try {
      await _service.platform.openInstallPermission();
    } on Exception {
      if (_ownsOperation(operation)) {
        setState(() => _status = '无法打开安装权限设置，请在系统设置中为星辰开启。');
      }
    } finally {
      _endOperation(operation);
    }
  }

  Future<void> _skip() async {
    final release = _release;
    if (release == null) return;
    final operation = _beginOperation();
    if (operation == null) return;
    try {
      if (!await _service.preferences.skip(release.tag)) {
        throw const FileSystemException('Update preference unavailable');
      }
      if (_ownsOperation(operation)) _dismiss();
    } on Exception {
      if (_ownsOperation(operation)) setState(() => _status = '无法保存跳过设置，请重试。');
    } finally {
      _endOperation(operation);
    }
  }

  Future<void> _browser() async {
    final release = _release;
    if (release == null) return;
    final operation = _beginOperation();
    if (operation == null) return;
    try {
      await _service.platform.openBrowser(release.downloadUrl);
      if (_ownsOperation(operation)) {
        setState(() => _status = '浏览器下载的文件需手动确认来源并安装。');
      }
    } on Exception {
      if (_ownsOperation(operation)) setState(() => _status = '无法打开浏览器，请重试。');
    } finally {
      _endOperation(operation);
    }
  }

  void _dismiss() {
    if (_isActive && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final release = _release;
    final progress = _progress;
    final downloading = _download != null;
    final installed = _result?.installed;
    final ratio = progress == null || progress.total <= 0
        ? 0.0
        : (progress.received / progress.total).clamp(0.0, 1.0);
    final status = _status;
    final ready = _verified != null;
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      constraints: const BoxConstraints(maxWidth: 520),
      child: GlassSurface(
        radius: 28,
        child: GlassPanelTint(
          radius: 28,
          child: SingleChildScrollView(
            key: const ValueKey('app-update-scroll'),
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF5DABFF),
                            Color(0xFF345DEF),
                            Color(0xFF6951CF),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: colors.primary.withValues(alpha: .18),
                            blurRadius: 16,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        color: Colors.white,
                        size: 27,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          release == null ? '检查更新' : '发现新版本',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (release != null) ...[
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text(
                          '${installed!.label} → ${release.version.label}',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '${_mb(release.apkSize)} MB · Android ARM64',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (release.notes.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _ReleaseNotes(release.notes),
                  ],
                ] else if (_checking)
                  const Text('正在检查可用版本…')
                else if (installed != null)
                  Text('未发现可用更新。当前版本 ${installed.label}。'),
                if (downloading || _checking) ...[
                  const SizedBox(height: 16),
                  if (progress == null)
                    LinearProgressIndicator(
                      borderRadius: BorderRadius.circular(5),
                      semanticsLabel: downloading ? '下载进度' : '检查更新',
                    )
                  else
                    _DownloadBar(ratio),
                  if (downloading) ...[
                    const SizedBox(height: 8),
                    Text(
                      _cancelling
                          ? '正在取消下载…'
                          : progress == null
                          ? '准备下载…'
                          : '${_mb(progress.received)} / ${_mb(progress.total)} MB'
                                ' · ${(ratio * 100).round()}%\n'
                                '线路 ${progress.line}/${progress.lineCount} · ${progress.host}'
                                '${progress.verifying ? ' · 正在校验 SHA-256' : ''}',
                    ),
                  ],
                ],
                if (status != null) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(status)),
                ],
                const SizedBox(height: 16),
                if (downloading)
                  OutlinedButton(
                    onPressed: _cancelling ? null : _cancelDownload,
                    child: const Text('取消下载'),
                  )
                else if (release != null) ...[
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: const StadiumBorder(),
                      textStyle: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: _busy || _installationRequested
                        ? null
                        : !ready
                        ? _startDownload
                        : _needsPermission && !_openedSettings
                        ? _openPermission
                        : _install,
                    child: Text(
                      !ready
                          ? (_downloadFailed ? '重试下载' : '下载更新')
                          : _needsPermission && !_openedSettings
                          ? '去开启安装权限'
                          : '立即安装',
                    ),
                  ),
                  if (ready && _needsPermission && _openedSettings)
                    TextButton(
                      onPressed: _busy ? null : _openPermission,
                      child: const Text('去开启安装权限'),
                    ),
                  if (_installFailed)
                    TextButton(
                      onPressed: _busy ? null : _startDownload,
                      child: const Text('重新下载'),
                    ),
                  if (!ready) ...[
                    const SizedBox(height: 6),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        side: BorderSide(
                          color: colors.primary.withValues(alpha: .25),
                        ),
                      ),
                      onPressed: _busy ? null : _browser,
                      child: const Text('在浏览器中下载'),
                    ),
                  ],
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : _skip,
                        child: const Text('跳过此版本'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _dismiss,
                        child: const Text('稍后再说'),
                      ),
                    ],
                  ),
                ] else
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      if (!_checking && installed == null)
                        TextButton(
                          onPressed: _check,
                          child: const Text('重试检查'),
                        ),
                      TextButton(onPressed: _dismiss, child: const Text('关闭')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReleaseNotes extends StatelessWidget {
  const _ReleaseNotes(this.notes);
  final List<String> notes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .48),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outline.withValues(alpha: .16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              '更新内容',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final note in notes)
            if (note.trim() != '更新内容')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 10),
                      child: Icon(Icons.circle, size: 6, color: colors.primary),
                    ),
                    Expanded(
                      child: Text(
                        note,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _DownloadBar extends StatelessWidget {
  const _DownloadBar(this.ratio);
  final double ratio;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: '下载进度',
      value: '${(ratio * 100).round()}%',
      child: Container(
        height: 8,
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(4),
        ),
        child: TweenAnimationBuilder<double>(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          tween: Tween(begin: 0, end: ratio),
          builder: (_, value, child) => FractionallySizedBox(
            widthFactor: value,
            heightFactor: 1,
            child: child,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              gradient: LinearGradient(
                colors: [colors.primary, colors.tertiary],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

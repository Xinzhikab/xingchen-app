import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../update_service.dart';
import '../widgets.dart';

/// 应用内检查更新与版本日志页
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});

  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  bool _checking = true;
  String _error = '';
  List<AppReleaseInfo> _releases = const [];
  String? _downloadedPath;

  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  double _speedBps = 0;
  DateTime? _lastTickAt;
  int _lastTickBytes = 0;
  CancelToken? _cancelToken;

  AppReleaseInfo? get _latest => _releases.isNotEmpty ? _releases.first : null;

  bool get _hasUpdate {
    final latest = _latest;
    if (latest == null) return false;
    return UpdateService.compareVersions(
          latest.version,
          UpdateService.I.currentVersion,
        ) >
        0;
  }

  @override
  void initState() {
    super.initState();
    if (UpdateService.I.releases.isNotEmpty) {
      _releases = UpdateService.I.releases;
    }
    unawaited(_check());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('page_disposed');
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = '';
    });
    await UpdateService.I.ensureLoaded();
    final res = await UpdateService.I.fetchReleases();
    if (!mounted) return;
    String? cachedPath;
    if (res.releases.isNotEmpty) {
      final f = await UpdateService.I.findDownloadedApk(res.releases.first);
      cachedPath = f?.path;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _releases = res.releases;
      _error = res.error;
      _downloadedPath = cachedPath;
    });
  }

  Future<void> _startDownload(AppReleaseInfo release) async {
    if (_downloading) return;
    final token = CancelToken();
    _cancelToken = token;
    _lastTickAt = DateTime.now();
    _lastTickBytes = 0;
    setState(() {
      _downloading = true;
      _received = 0;
      _total = release.apkSize;
      _speedBps = 0;
    });

    final res = await UpdateService.I.downloadApk(
      release,
      cancelToken: token,
      onProgress: (rec, tot) {
        if (!mounted) return;
        final now = DateTime.now();
        final prev = _lastTickAt;
        if (prev != null) {
          final ms = now.difference(prev).inMilliseconds;
          if (ms >= 350) {
            final delta = rec - _lastTickBytes;
            if (delta >= 0) {
              _speedBps = delta * 1000.0 / ms;
            }
            _lastTickAt = now;
            _lastTickBytes = rec;
            setState(() {
              _received = rec;
              if (tot > 0) _total = tot;
            });
          }
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _cancelToken = null;
      if (res.path != null) {
        _downloadedPath = res.path;
        _received = _total;
      }
    });

    if (res.cancelled) {
      showToast(context, '已取消下载');
      return;
    }
    if (res.path == null) {
      showToast(context, res.error.isEmpty ? '下载失败' : res.error);
      return;
    }
    showToast(context, '下载完成，正在调起安装器');
    await _installNow(res.path!);
  }

  Future<void> _installNow(String path) async {
    final res = await UpdateService.I.installApk(path);
    if (!mounted) return;
    if (res.needPermission) {
      showToast(context, '请允许「安装未知应用」权限后返回再点一次「立即安装」');
      return;
    }
    if (!res.ok) {
      showToast(context, res.error.isEmpty ? '无法调起系统安装器' : res.error);
    }
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _fmtDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final svc = UpdateService.I;
    final latest = _latest;
    final hasUpdate = _hasUpdate;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: 64,
        leading: Center(
          child: AppGlassButton(
            onTap: () => Navigator.of(context).maybePop(),
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 18,
            size: 40,
            tooltip: '返回',
          ),
        ),
        title: Text('检查更新', style: T2.title2),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: AppGlassButton(
                tooltip: '重新检查',
                onTap: _checking ? null : _check,
                size: 40,
                child: _checking
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: P.primary,
                        ),
                      )
                    : Icon(Icons.refresh_rounded, size: 20, color: P.ink),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _check,
          color: P.primary,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 32),
            children: [
              // ---- 版本主卡片 ----
              AppSquircleCard(
                radius: P.rCardLg,
                elevated: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                border: BorderSide(
                  color: hasUpdate
                      ? P.primary.withValues(alpha: 0.4)
                      : P.line.withValues(alpha: 0.45),
                ),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        'assets/app_icon.png',
                        width: 68,
                        height: 68,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('星辰', style: t(18, w: FontWeight.w800, color: P.ink)),
                    const SizedBox(height: 4),
                    Text(
                      svc.currentBuild > 0
                          ? '当前版本 v${svc.currentVersion} (${svc.currentBuild})'
                          : '当前版本 v${svc.currentVersion}',
                      style: T2.tabular(
                        t(12.5, w: FontWeight.w600, color: P.ink3),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _statusPill(latest, hasUpdate),
                    const SizedBox(height: 16),

                    // 下载进度条
                    if (_downloading) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 7,
                          backgroundColor: P.surfaceAlt,
                          color: P.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            _total > 0
                                ? '${_fmtBytes(_received)} / ${_fmtBytes(_total)}'
                                : _fmtBytes(_received),
                            style: T2.tabular(
                              t(11.5, w: FontWeight.w600, color: P.ink2),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _speedBps > 0
                                ? '${_fmtBytes(_speedBps.round())}/s'
                                : '连接中…',
                            style: T2.tabular(
                              t(11.5, w: FontWeight.w600, color: P.primary),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => _cancelToken?.cancel('user_cancel'),
                          icon: const Icon(Icons.close_rounded, size: 17),
                          label: const Text('取消下载'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ] else if (latest != null && hasUpdate) ...[
                      if (_downloadedPath != null) ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () => _installNow(_downloadedPath!),
                            icon: const Icon(Icons.install_mobile_rounded,
                                size: 18),
                            label: Text('立即安装 v${latest.version}'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 46),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () async {
                            await svc.clearDownloadedApk(latest);
                            if (context.mounted) {
                              setState(() => _downloadedPath = null);
                              showToast(context, '已清理本地安装包缓存');
                            }
                          },
                          child: Text('删除已下载安装包重新下载',
                              style: t(12, color: P.ink3)),
                        ),
                      ] else if (latest.hasApk) ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () => _startDownload(latest),
                            icon: const Icon(Icons.download_rounded, size: 18),
                            label: Text(
                              latest.apkSize > 0
                                  ? '下载更新 v${latest.version}（${_fmtBytes(latest.apkSize)}）'
                                  : '下载更新 v${latest.version}',
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 46),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                      ] else ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () => svc.openUrl(latest.htmlUrl),
                            icon: const Icon(Icons.open_in_new_rounded,
                                size: 17),
                            label: const Text('前往 GitHub Release 下载'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 46),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                      ],
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonalIcon(
                          onPressed: _checking ? null : _check,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(_checking ? '正在检查…' : '重新检查更新'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),
                    Divider(height: 1, color: P.line.withValues(alpha: 0.45)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              FilterChip(
                                label: const Text('国内加速下载'),
                                selected: svc.useMirror,
                                onSelected: (v) async {
                                  await svc.setUseMirror(v);
                                  if (mounted) setState(() {});
                                },
                                visualDensity: VisualDensity.compact,
                              ),
                              FilterChip(
                                label: const Text('启动自动检测'),
                                selected: svc.autoCheckEnabled,
                                onSelected: (v) async {
                                  await svc.setAutoCheckEnabled(v);
                                  if (mounted) setState(() {});
                                },
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => svc.openUrl(
                            latest?.htmlUrl.isNotEmpty == true
                                ? latest!.htmlUrl
                                : 'https://github.com/${UpdateService.defaultRepo}/releases',
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('发布页'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ---- 最新版本更新说明 ----
              if (latest != null) ...[
                const SizedBox(height: 18),
                SectionHeader(
                  title: hasUpdate ? '新版本更新内容' : '当前最新 Release',
                  trailing: _fmtDate(latest.publishedAt),
                ),
                const SizedBox(height: 10),
                AppSquircleCard(
                  radius: P.rCard,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 3),
                            decoration: ShapeDecoration(
                              color: P.primary.withValues(alpha: 0.14),
                              shape: P.squircle(8),
                            ),
                            child: Text(
                              latest.tagName,
                              style:
                                  t(11.5, w: FontWeight.w800, color: P.primary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              latest.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(14, w: FontWeight.w700, color: P.ink),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SelectableText(
                        latest.body.isEmpty ? '暂无更新说明' : latest.body,
                        style: t(12.5,
                            w: FontWeight.w500, color: P.ink2, height: 1.6),
                      ),
                    ],
                  ),
                ),
              ],

              // ---- 历史版本列表 ----
              if (_releases.length > 1) ...[
                const SizedBox(height: 20),
                SectionHeader(
                  title: '历史版本',
                  trailing: '最近 ${_releases.length - 1} 个',
                ),
                const SizedBox(height: 10),
                AppGroupedSection(
                  radius: P.rCard,
                  dividerIndent: 16,
                  children: [
                    for (final r in _releases.skip(1).take(6))
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  r.tagName,
                                  style:
                                      t(13.5, w: FontWeight.w800, color: P.ink),
                                ),
                                const Spacer(),
                                Text(
                                  _fmtDate(r.publishedAt),
                                  style: t(11, color: P.ink3),
                                ),
                              ],
                            ),
                            if (r.body.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                r.body,
                                maxLines: 6,
                                overflow: TextOverflow.ellipsis,
                                style: t(12, color: P.ink2, height: 1.5),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusPill(AppReleaseInfo? latest, bool hasUpdate) {
    if (_checking) {
      return _badge('正在检查 GitHub 最新版本…', P.ink2, P.surfaceAlt);
    }
    if (_error.isNotEmpty) {
      return _badge(_error, const Color(0xFFDC2626),
          const Color(0xFFDC2626).withValues(alpha: 0.12));
    }
    if (latest == null) {
      return _badge('暂无已发布版本', P.ink2, P.surfaceAlt);
    }
    if (hasUpdate) {
      return _badge(
        '发现新版本 v${latest.version}',
        const Color(0xFF15803D),
        const Color(0xFF16A34A).withValues(alpha: 0.14),
      );
    }
    return _badge(
      '已是最新版本',
      P.primary,
      P.primary.withValues(alpha: 0.12),
    );
  }

  Widget _badge(String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: ShapeDecoration(
        color: bg,
        shape: P.squircle(P.rCta),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: t(12, w: FontWeight.w700, color: fg),
      ),
    );
  }
}

/// 启动静默检测到新版本时弹出的应用内升级弹窗（支持弹窗内一键下载进度与直接调起安装器）
Future<void> showUpdateAvailableDialog(
  BuildContext context,
  AppReleaseInfo release,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _UpdatePromptDialog(release: release),
  );
}

class _UpdatePromptDialog extends StatefulWidget {
  const _UpdatePromptDialog({required this.release});

  final AppReleaseInfo release;

  @override
  State<_UpdatePromptDialog> createState() => _UpdatePromptDialogState();
}

class _UpdatePromptDialogState extends State<_UpdatePromptDialog> {
  String? _downloadedPath;
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  double _speedBps = 0;
  DateTime? _lastTickAt;
  int _lastTickBytes = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _total = widget.release.apkSize;
    unawaited(_checkLocalCache());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('dialog_disposed');
    super.dispose();
  }

  Future<void> _checkLocalCache() async {
    final f = await UpdateService.I.findDownloadedApk(widget.release);
    if (mounted && f != null) {
      setState(() => _downloadedPath = f.path);
    }
  }

  Future<void> _startDownload() async {
    if (_downloading) return;
    final token = CancelToken();
    _cancelToken = token;
    _lastTickAt = DateTime.now();
    _lastTickBytes = 0;
    setState(() {
      _downloading = true;
      _received = 0;
      _total = widget.release.apkSize;
      _speedBps = 0;
    });

    final res = await UpdateService.I.downloadApk(
      widget.release,
      cancelToken: token,
      onProgress: (rec, tot) {
        if (!mounted) return;
        final now = DateTime.now();
        final prev = _lastTickAt;
        if (prev != null) {
          final ms = now.difference(prev).inMilliseconds;
          if (ms >= 300) {
            final delta = rec - _lastTickBytes;
            if (delta >= 0) _speedBps = delta * 1000.0 / ms;
            _lastTickAt = now;
            _lastTickBytes = rec;
            setState(() {
              _received = rec;
              if (tot > 0) _total = tot;
            });
          }
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _cancelToken = null;
      if (res.path != null) {
        _downloadedPath = res.path;
        _received = _total;
      }
    });

    if (res.cancelled) {
      showToast(context, '已取消下载');
      return;
    }
    if (res.path == null) {
      showToast(context, res.error.isEmpty ? '下载失败' : res.error);
      return;
    }
    showToast(context, '下载完成，正在调起安装器');
    await _install(res.path!);
  }

  Future<void> _install(String path) async {
    final res = await UpdateService.I.installApk(path);
    if (!mounted) return;
    if (res.needPermission) {
      showToast(context, '请允许「安装未知应用」权限后返回再点「立即安装」');
      return;
    }
    if (!res.ok) {
      showToast(context, res.error.isEmpty ? '无法调起系统安装器' : res.error);
    }
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.release;
    final svc = UpdateService.I;
    final notes = UpdateService.formatSummaryNotes(r.body);
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;

    return PopScope(
      canPop: !_downloading,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: AppGlassDialogSurface(
          radius: P.rCardLg,
          preset: AppGlassPreset.alert,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.asset(
                      'assets/app_icon.png',
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '发现新版本',
                              style: t(16.5, w: FontWeight.w800, color: P.ink),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: P.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'v${r.version}',
                                style: t(11.5,
                                    w: FontWeight.w800, color: P.primary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          r.apkSize > 0
                              ? '当前 v${svc.currentVersion} → v${r.version} · ${_fmtBytes(r.apkSize)}'
                              : '当前 v${svc.currentVersion} → v${r.version}',
                          style: T2.tabular(
                            t(11.5, w: FontWeight.w500, color: P.ink3),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_downloading)
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const UpdateScreen(),
                          ),
                        );
                      },
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                      ),
                      child: Text('详情',
                          style: t(12, w: FontWeight.w600, color: P.ink3)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: P.bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      notes,
                      style: t(12.5,
                          w: FontWeight.w500, color: P.ink2, height: 1.55),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_downloading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 7,
                    backgroundColor: P.surfaceAlt,
                    color: P.primary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      _total > 0
                          ? '${_fmtBytes(_received)} / ${_fmtBytes(_total)}'
                          : _fmtBytes(_received),
                      style: T2.tabular(
                          t(11.5, w: FontWeight.w600, color: P.ink2)),
                    ),
                    const Spacer(),
                    Text(
                      _speedBps > 0
                          ? '${_fmtBytes(_speedBps.round())}/s'
                          : '正在加速连接…',
                      style: T2.tabular(
                          t(11.5, w: FontWeight.w600, color: P.primary)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => _cancelToken?.cancel('user_cancel'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('取消下载'),
                ),
              ] else ...[
                FilledButton.icon(
                  onPressed: _downloadedPath != null
                      ? () => _install(_downloadedPath!)
                      : (r.hasApk
                          ? _startDownload
                          : () => svc.openUrl(r.htmlUrl)),
                  icon: Icon(
                    _downloadedPath != null
                        ? Icons.install_mobile_rounded
                        : Icons.download_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _downloadedPath != null
                        ? '立即安装 v${r.version}'
                        : '立即更新 v${r.version}',
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 46),
                    shape: const StadiumBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () async {
                          await svc.ignoreVersion(r.version);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        child: Text('忽略此版本',
                            style: t(12.5, w: FontWeight.w500, color: P.ink3)),
                      ),
                    ),
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text('稍后再说',
                            style: t(12.5, w: FontWeight.w600, color: P.ink2)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_ui/color.dart' as prism;

import '../app_theme_color.dart';
import '../hongguo_api.dart';
import '../hongguo_prefetch.dart';
import '../log.dart';
import '../player/player_tuning.dart';
import '../quark_cache.dart';
import '../scraper.dart';
import '../session.dart';
import '../theme.dart';
import '../update_service.dart';
import '../widgets.dart';
import 'update.dart';

/// 应用级设置页（「我的」页进入）。
/// 房间内的设置（同步/弹幕/房间管理）留在房间设置 tab，这里专管全局：
/// 主题色、播放页参数、待接入功能、关于/连接信息。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final glassDesc = switch (s.liquidGlassMode) {
      AppLiquidGlassMode.none => '纯实色超椭圆外观，最低 GPU 功耗',
      AppLiquidGlassMode.standard => '斜面折射 + 双层雾化（推荐日常开启）',
      AppLiquidGlassMode.ultra => '斜面折射 + 双层雾化 + 额外开启 RGB 色散',
    };
    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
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
        title: Text('设置', style: T2.title2),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 32),
        children: [
          // ---- 外观（iOS 27 分组卡片） ----
          AppGroupedSection(
            title: '外观',
            radius: P.rCard,
            dividerIndent: 16,
            children: [
              // 1. 8 个 iOS 系统种子色
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: ShapeDecoration(
                            color: P.secondaryContainer,
                            shape: P.squircle(12),
                          ),
                          child: Icon(Icons.palette_outlined,
                              size: 20, color: P.onSecondaryContainer),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('主题颜色', style: T2.rowTitle),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: P.surfaceHigh,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            AppThemeColor.paletteNames[AppThemeColor.index],
                            style: T2.labelSmall.copyWith(color: P.ink2),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (var i = 0; i < AppThemeColor.palette.length; i++)
                          GestureDetector(
                            onTap: () async {
                              await AppSession.I.setThemeIndex(i);
                              if (mounted) setState(() {});
                            },
                            child: _ThemeSwatch(
                              color: AppThemeColor.palette[i],
                              selected: AppThemeColor.index == i,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              // 2. 配色风格 4 档分段选择
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('配色风格', style: T2.rowTitle),
                        const Spacer(),
                        Text(
                          AppThemeColor.colorStyleLabel(s.colorStyle),
                          style: T2.caption1.copyWith(color: P.ink3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _segmentedControl<prism.ColorStyle>(
                      items: [
                        for (final style in prism.ColorStyle.values)
                          (style, AppThemeColor.colorStyleLabel(style)),
                      ],
                      selected: s.colorStyle,
                      onSelected: (style) async {
                        await AppSession.I.setColorStyle(style);
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ),
              ),
              // 3. 液态玻璃 3 档分段选择
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('液态玻璃', style: T2.rowTitle),
                        const Spacer(),
                        Text(
                          switch (s.liquidGlassMode) {
                            AppLiquidGlassMode.none => '关闭',
                            AppLiquidGlassMode.standard => '标准',
                            AppLiquidGlassMode.ultra => '满血',
                          },
                          style: T2.caption1.copyWith(color: P.ink3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _segmentedControl<AppLiquidGlassMode>(
                      items: const [
                        (AppLiquidGlassMode.none, '关闭'),
                        (AppLiquidGlassMode.standard, '标准'),
                        (AppLiquidGlassMode.ultra, '满血'),
                      ],
                      selected: s.liquidGlassMode,
                      onSelected: (mode) async {
                        await AppSession.I.setLiquidGlassMode(mode);
                        if (mounted) setState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      glassDesc,
                      style: T2.caption1.copyWith(color: P.ink3),
                    ),
                  ],
                ),
              ),
              // 4. 夜间模式 & 纯黑模式
              _switchTile(
                icon: Icons.dark_mode_outlined,
                title: '夜间模式',
                sub: '全局深色主题，观影更护眼',
                value: s.nightMode,
                onChanged: (v) => setState(() => AppSession.I.setNightMode(v)),
              ),
              Opacity(
                opacity: s.nightMode ? 1.0 : 0.55,
                child: _switchTile(
                  icon: Icons.contrast_rounded,
                  title: '纯黑模式',
                  sub: s.nightMode
                      ? 'OLED 纯黑背景，深色界面更省电沉浸'
                      : '仅在夜间模式下生效（深色 OLED 纯黑底）',
                  value: s.pureBlack,
                  onChanged: s.nightMode
                      ? (v) async {
                          await AppSession.I.setPureBlack(v);
                          if (mounted) setState(() {});
                        }
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 通用与调试 ----
          AppGroupedSection(
            title: '通用',
            radius: P.rCard,
            dividerIndent: 68,
            children: [
              _switchTile(
                icon: Icons.notifications_active_outlined,
                title: '消息弹窗',
                sub: '新聊天 / 新弹幕时画面顶部弹提示',
                value: s.notifyPopups,
                onChanged: (v) => setState(() => AppSession.I.setNotifyPopups(v)),
              ),
              _navTile(
                icon: Icons.tune,
                title: '播放页参数',
                sub: '控件尺寸 JSON · 改完点重载，不用重编译',
                onTap: _showPlayerTuning,
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 后台与小窗播放 ----
          AppGroupedSection(
            title: '后台与小窗播放',
            radius: P.rCard,
            dividerIndent: 68,
            children: [
              _switchTile(
                icon: Icons.headphones_rounded,
                title: '听视频后台音频',
                sub: '切后台或息屏时自动关画面仅播音频，省电防发热，回前台自动恢复',
                value: s.backgroundAudioOnly,
                onChanged: (v) =>
                    setState(() => AppSession.I.setBackgroundAudioOnly(v)),
              ),
              _switchTile(
                icon: Icons.play_circle_outline_rounded,
                title: '后台继续播放',
                sub: '切出应用或息屏时保持播放不中断',
                value: s.backgroundPlay,
                onChanged: (v) =>
                    setState(() => AppSession.I.setBackgroundPlay(v)),
              ),
              _switchTile(
                icon: Icons.picture_in_picture_alt_rounded,
                title: '退出前台自动小窗',
                sub: '返回桌面或切应用时自动缩成画中画（开启听视频后台音频时不弹）',
                value: s.autoPip,
                onChanged: (v) => setState(() => AppSession.I.setAutoPip(v)),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 播放清晰度 ----
          AppGroupedSection(
            title: '播放清晰度',
            radius: P.rCard,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '播放页右下角也能直接切换。4K 片源选 1080p 后解码量降到 1/4，'
                      '弱网和发热明显改善。',
                      style: t(11.5,
                          w: FontWeight.w500, color: P.ink3, height: 1.45),
                    ),
                    const SizedBox(height: 12),
                    _segmentedControl<String>(
                      items: const [
                        ('original', '原画'),
                        ('1080p', '1080p'),
                        ('720p', '720p'),
                        ('360p', '360p'),
                      ],
                      selected: s.playbackQuality,
                      onSelected: (q) async {
                        await AppSession.I.setPlaybackQuality(q);
                        if (!mounted) return;
                        setState(() {});
                        final label = q == 'original' ? '原画' : q;
                        _toast('已切换为$label');
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      s.playbackQuality == 'original'
                          ? '当前：原画（不限制分辨率，码率最高）'
                          : '当前：${s.playbackQualityLabel}'
                              '（解码输出限制在 ${s.playbackQualityHeight}p）',
                      style: t(11, w: FontWeight.w500, color: P.ink3),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 观看体验 ----
          AppGroupedSection(
            title: '观看体验',
            radius: P.rCard,
            dividerIndent: 68,
            children: [
              _navTile(
                icon: Icons.emoji_emotions_outlined,
                title: '自定义表情集',
                sub: '快捷反应栏 · 聊天表情',
                onTap: _editReactions,
              ),
              _navTile(
                icon: Icons.flag_outlined,
                title: '播放标记点',
                sub: '在关键帧打标，下次一键跳转',
                onTap: () => _toast('在看片页底部拖进度条即可打标/跳转'),
              ),
              _navTile(
                icon: Icons.volume_up_outlined,
                title: '共享电脑音源',
                sub: '无片源时同步播放音频（需服务端配合）',
                onTap: () => _toast('共享音源需服务端支持音频同步，尚未开放'),
              ),
              _navTile(
                icon: Icons.picture_in_picture_alt_outlined,
                title: '画中画小窗',
                sub: '全屏播放页右上角菜单可开启悬浮小窗',
                onTap: () => _toast('进入看片页全屏，点右上角设置即可开启画中画'),
              ),
              _navTile(
                icon: Icons.campaign_outlined,
                title: '通知 · 屏幕公告',
                sub: '房主向全员发公告',
                onTap: _openAnnouncement,
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 观影提醒 ----
          AppGroupedSection(
            title: '观影提醒',
            radius: P.rCard,
            children: [
              _navTile(
                icon: Icons.mark_email_unread_outlined,
                title: '一个人看片时提醒对方',
                sub: _watchNotifySub,
                onTap: _showWatchNotify,
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 片库刮削 ----
          AppGroupedSection(
            title: '片库刮削',
            radius: P.rCard,
            dividerIndent: 68,
            children: [
              _navTile(
                icon: Icons.movie_filter_outlined,
                title: 'TMDB API Key',
                sub: Scraper.tmdbReady
                    ? '已配置 · 海报和简介可自动刮削'
                    : '未配置 · 点这里填 Key 才能刮削',
                onTap: _showTmdbKey,
              ),
              // OpenList 配置放到服务端：它和 OpenList 同机，localhost 直连。
              // 这样两台手机都不用装 OpenList 凭据，谁点播放都能换到直链。
              _navTile(
                icon: Icons.cloud_outlined,
                title: '片源（OpenList）',
                sub: _openlistSub,
                onTap: _showOpenlistConfig,
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 存储与缓存 ----
          AppGroupedSection(
            title: '存储与缓存',
            radius: P.rCard,
            dividerIndent: 68,
            children: [
              _navTile(
                icon: Icons.cleaning_services_outlined,
                title: '红果视频缓存',
                sub: _hgCacheSub,
                onTap: _confirmClearHongguoCache,
              ),
              _navTile(
                icon: Icons.download_done_rounded,
                title: '夸克离线缓存',
                sub: _quarkCacheSub,
                onTap: _showQuarkCacheSheet,
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ---- 关于 ----
          AppGroupedSection(
            title: '关于',
            radius: P.rCard,
            dividerIndent: 16,
            children: [
              ListenableBuilder(
                listenable: UpdateService.I,
                builder: (context, _) {
                  final u = UpdateService.I;
                  final latest = u.latestRelease;
                  final hasNew = u.hasUpdate && latest != null;
                  return _navTile(
                    icon: Icons.system_update_rounded,
                    title: hasNew ? '检查更新（发现 v${latest.version}）' : '检查更新',
                    sub: hasNew
                        ? '当前 v${u.currentVersion} → 最新 v${latest.version} · 点击在线升级'
                        : (u.currentVersion.isNotEmpty
                            ? '当前版本 v${u.currentVersion} · 查看更新日志与在线升级'
                            : '查看最新版本日志与在线升级'),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const UpdateScreen()),
                    ),
                  );
                },
              ),
              _navTile(
                icon: Icons.bug_report_outlined,
                title: '上传诊断日志',
                sub: _logSub,
                onTap: _showClientLogSheet,
              ),
              _infoRow('服务器', s.baseUrl),
              _infoRow('账号', (s.me['username'] ?? '未登录').toString()),
              _infoRow('播放内核', 'libmpv (media_kit)'),
              _infoRow('连接', s.connected ? '已连接' : '重连中'),
              _infoRow('片库', '${s.playableFiles.length} 部（云端 ${s.remoteVideos.length}）'),
            ],
          ),
        ],
      ),
    );
  }

  void _toast(String msg) {
    showToast(context, msg);
  }

  /// 服务端 OpenList 配置状态摘要
  String _openlistSub = '检查中…';

  /// 观影提醒状态摘要
  String _watchNotifySub = '检查中…';

  /// 红果本地解密缓存摘要
  String _hgCacheSub = '计算中…';
  int _hgCacheBytes = 0;
  int _hgCacheCount = 0;

  /// 夸克离线缓存摘要
  String _quarkCacheSub = '计算中…';
  int _quarkCacheBytes = 0;
  int _quarkCacheCount = 0;

  /// 诊断日志体积摘要
  String _logSub = '计算中…';

  @override
  void initState() {
    super.initState();
    _checkOpenlist();
    _checkWatchNotify();
    _refreshHongguoCache();
    _refreshQuarkCache();
    _refreshLogSizes();
    UpdateService.I.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _refreshHongguoCache() async {
    final stats = await HongguoApi.I.cacheStats();
    if (!mounted) return;
    setState(() {
      _hgCacheBytes = stats.bytes;
      _hgCacheCount = stats.count;
      _hgCacheSub = stats.count <= 0
          ? '暂无缓存 · 超过 512MB 自动清理'
          : '${_fmtBytes(stats.bytes)}（${stats.count} 个文件）· 超过 512MB 自动清理';
    });
  }

  Future<void> _confirmClearHongguoCache() async {
    if (_hgCacheCount <= 0 && _hgCacheBytes <= 0) {
      _toast('暂无可清理的红果缓存');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清理红果缓存？', style: T2.sheetTitle),
        content: Text(
          '当前共占用 ${_fmtBytes(_hgCacheBytes)}（$_hgCacheCount 个文件）。\n'
          '清理后下次看同一集需重新解密，不影响片库收藏和观看历史。',
          style: t(13, color: P.ink2, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('清理',
                style: t(14, w: FontWeight.w700, color: P.primary)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await HongguoApi.I.clearCache();
    HongguoPrefetch.I.clearIndex();
    await _refreshHongguoCache();
    if (!mounted) return;
    _toast('已清理 ${res.removed} 个文件，释放 ${_fmtBytes(res.freedBytes)}');
  }

  Future<void> _refreshQuarkCache() async {
    final st = await QuarkCacheService.I.stats();
    if (!mounted) return;
    setState(() {
      _quarkCacheBytes = st.bytes;
      _quarkCacheCount = st.files;
      _quarkCacheSub = st.files <= 0
          ? '暂无离线缓存 · 在片库长按或批量缓存分集'
          : '${_fmtBytes(st.bytes)}（${st.files} 个离线视频）· 点击管理或清理';
    });
  }

  Future<void> _showQuarkCacheSheet() async {
    await QuarkCacheService.I.init();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ListenableBuilder(
        listenable: QuarkCacheService.I,
        builder: (ctx, _) {
          final entries = QuarkCacheService.I.cachedEntries();
          final totalBytes = entries.fold<int>(
            0,
            (sum, e) => sum + ((num.tryParse('${e['size'] ?? 0}') ?? 0).toInt()),
          );
          return Container(
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('夸克离线缓存', style: T2.sheetTitle),
                              const SizedBox(height: 2),
                              Text(
                                entries.isEmpty
                                    ? '共 0 个离线视频'
                                    : '${entries.length} 个离线视频 · 共 ${_fmtBytes(totalBytes)}',
                                style: T2.caption,
                              ),
                            ],
                          ),
                        ),
                        if (entries.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _confirmClearQuarkCache();
                            },
                            child: Text('全部清理',
                                style: t(13,
                                    w: FontWeight.w700, color: P.danger)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            '暂无离线视频，在片库详情页可批量或单集缓存',
                            style: T2.caption,
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.of(ctx).size.height * 0.55,
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: P.line.withValues(alpha: 0.4),
                          ),
                          itemBuilder: (_, i) {
                            final item = entries[i];
                            final title =
                                (item['title'] ?? item['quarkPath'] ?? '未知视频')
                                    .toString();
                            final qpath = (item['quarkPath'] ?? '').toString();
                            final size =
                                (num.tryParse('${item['size'] ?? 0}') ?? 0)
                                    .toInt();
                            final rawDt =
                                (item['downloadedAt'] ?? '').toString();
                            final dtText =
                                rawDt.length >= 10 ? rawDt.substring(0, 10) : '';
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t(13.5, w: FontWeight.w600, color: P.ink),
                              ),
                              subtitle: Text(
                                dtText.isEmpty
                                    ? _fmtBytes(size)
                                    : '${_fmtBytes(size)} · $dtText',
                                style: T2.caption,
                              ),
                              trailing: IconButton(
                                icon: Icon(Icons.delete_outline_rounded,
                                    size: 20, color: P.ink2),
                                tooltip: '删除该离线文件',
                                onPressed: () async {
                                  await QuarkCacheService.I.remove(qpath);
                                  await _refreshQuarkCache();
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    await _refreshQuarkCache();
  }

  Future<void> _confirmClearQuarkCache() async {
    if (_quarkCacheCount <= 0 && _quarkCacheBytes <= 0) {
      _toast('暂无可清理的夸克离线缓存');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清理夸克离线缓存？', style: T2.sheetTitle),
        content: Text(
          '当前共占用 ${_fmtBytes(_quarkCacheBytes)}（$_quarkCacheCount 个离线视频）。\n'
          '清理后仅删除手机本地离线副本，不会影响夸克网盘原文件或片库记录。',
          style: t(13, color: P.ink2, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('清理',
                style: t(14, w: FontWeight.w700, color: P.primary)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final freed = _quarkCacheBytes;
    final count = await QuarkCacheService.I.clearAll();
    await _refreshQuarkCache();
    if (!mounted) return;
    _toast('已清理 $count 个离线文件，释放 ${_fmtBytes(freed)}');
  }

  String _fmtLogBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _fmtLogCode(dynamic raw) {
    final c = (raw ?? '').toString().trim().replaceFirst('#', '');
    return c.isEmpty ? '------' : '#$c';
  }

  String _fmtLogTime(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return '';
    final dt = DateTime.tryParse(s)?.toLocal();
    if (dt == null) return s.length >= 16 ? s.substring(0, 16) : s;
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final hm = '${two(dt.hour)}:${two(dt.minute)}';
    if (dt.year == now.year) {
      return '${two(dt.month)}-${two(dt.day)} $hm';
    }
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} $hm';
  }

  Future<void> _refreshLogSizes() async {
    final sz = await Log.fileSizes();
    if (!mounted) return;
    setState(() {
      if (sz.currentBytes <= 0 && sz.prevBytes <= 0) {
        _logSub = '当前暂无日志 · 遇到异常可随时上传或复制';
      } else if (sz.prevBytes > 0) {
        _logSub =
            '当前 ${_fmtLogBytes(sz.currentBytes)} · 上次会话 ${_fmtLogBytes(sz.prevBytes)}';
      } else {
        _logSub = '当前 ${_fmtLogBytes(sz.currentBytes)} · 遇到问题可一键上传排查';
      }
    });
  }

  Widget _buildLogReceiptCard(
    Map<String, dynamic> receipt,
    ValueChanged<String> onCopyCode,
  ) {
    final codeText = _fmtLogCode(receipt['code']);
    final orig = (num.tryParse('${receipt['originalBytes'] ?? 0}') ?? 0).toInt();
    final comp =
        (num.tryParse('${receipt['compressedBytes'] ?? 0}') ?? 0).toInt();
    final timeStr = _fmtLogTime(receipt['uploadedAt']);
    final metaParts = <String>[
      if (orig > 0 && comp > 0)
        '${_fmtLogBytes(orig)} → ${_fmtLogBytes(comp)}'
      else if (comp > 0)
        _fmtLogBytes(comp),
      if (timeStr.isNotEmpty) timeStr,
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: P.primaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded,
                  size: 18, color: P.onPrimaryContainer),
              const SizedBox(width: 6),
              Text(
                '上传成功 · 把回执码发给管理员即可',
                style: t(12.5, w: FontWeight.w700, color: P.onPrimaryContainer),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              SelectableText(
                codeText,
                style: T2.tabular(t(
                  24,
                  w: FontWeight.w800,
                  color: P.onPrimaryContainer,
                  ls: 2.0,
                )),
              ),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: P.primary,
                  foregroundColor: P.onPrimary,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () => onCopyCode(codeText),
                icon: const Icon(Icons.content_copy_rounded, size: 16),
                label: const Text('一键复制回执码'),
              ),
            ],
          ),
          if (metaParts.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              metaParts.join(' · '),
              style: t(11,
                  w: FontWeight.w500,
                  color: P.onPrimaryContainer.withValues(alpha: 0.8)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLogHistorySection({
    required bool isLoggedIn,
    required bool loading,
    required List<Map<String, dynamic>> items,
    required VoidCallback onRefresh,
    required ValueChanged<String> onCopyCode,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('最近上传记录', style: T2.titleSmall.copyWith(color: P.ink)),
            const Spacer(),
            if (isLoggedIn)
              IconButton(
                onPressed: loading ? null : onRefresh,
                icon: Icon(Icons.refresh_rounded, size: 18, color: P.ink2),
                tooltip: '刷新记录',
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (!isLoggedIn)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text('登录后可查看最近上传回执记录', style: T2.caption),
          )
        else if (loading)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 20),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: P.primary),
              ),
            ),
          )
        else if (items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text('暂无上传记录', style: T2.caption),
          )
        else
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 14,
                      endIndent: 14,
                      color: P.line.withValues(alpha: 0.4),
                    ),
                  Builder(builder: (_) {
                    final item = items[i];
                    final codeText = _fmtLogCode(item['code']);
                    final timeStr = _fmtLogTime(item['uploadedAt']);
                    final note = (item['note'] ?? '').toString().trim();
                    final comp =
                        (num.tryParse('${item['compressedBytes'] ?? 0}') ?? 0)
                            .toInt();
                    return InkWell(
                      onTap: () => onCopyCode(codeText),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: P.primaryContainer,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          codeText,
                                          style: T2.tabular(t(
                                            12,
                                            w: FontWeight.w700,
                                            color: P.onPrimaryContainer,
                                          )),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          [
                                            if (timeStr.isNotEmpty) timeStr,
                                            if (comp > 0) _fmtLogBytes(comp),
                                          ].join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: T2.caption,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (note.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      note,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: t(12,
                                          w: FontWeight.w500, color: P.ink),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(Icons.content_copy_rounded,
                                size: 17, color: P.ink3),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// 诊断日志上传面板
  Future<void> _showClientLogSheet() async {
    final sz = await Log.fileSizes();
    if (!mounted) return;

    var curBytes = sz.currentBytes;
    var prevBytes = sz.prevBytes;
    final noteCtrl = TextEditingController();
    var includePrev = prevBytes > 0;
    var uploading = false;
    var copyingTail = false;
    var uploadError = '';
    var copiedTip = '';
    Map<String, dynamic>? lastReceipt;

    final isLoggedIn = (AppSession.I.sessionToken ?? '').isNotEmpty;
    var historyLoading = isLoggedIn;
    var history = <Map<String, dynamic>>[];
    var historyStarted = false;
    var sheetOpen = true;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: StatefulBuilder(
              builder: (ctx2, setSheet) {
                void loadHistory() {
                  if (!isLoggedIn) return;
                  setSheet(() => historyLoading = true);
                  AppSession.I.fetchMyClientLogs(limit: 10).then((items) {
                    if (!sheetOpen) return;
                    setSheet(() {
                      history = items;
                      historyLoading = false;
                    });
                  });
                }

                if (!historyStarted && isLoggedIn) {
                  historyStarted = true;
                  AppSession.I.fetchMyClientLogs(limit: 10).then((items) {
                    if (!sheetOpen) return;
                    setSheet(() {
                      history = items;
                      historyLoading = false;
                    });
                  });
                }

                Future<void> copyCode(String codeText) async {
                  await Clipboard.setData(ClipboardData(text: codeText));
                  if (!sheetOpen) return;
                  setSheet(() => copiedTip = '已复制回执码 $codeText');
                  if (mounted) _toast('已复制回执码 $codeText');
                }

                Future<void> copyTail() async {
                  if (copyingTail) return;
                  setSheet(() {
                    copyingTail = true;
                    copiedTip = '';
                  });
                  final tail = await Log.readCurrentTextTail();
                  if (!sheetOpen) return;
                  if (tail.trim().isEmpty) {
                    setSheet(() {
                      copyingTail = false;
                      copiedTip = '当前暂无可复制的日志内容';
                    });
                    return;
                  }
                  await Clipboard.setData(ClipboardData(text: tail));
                  if (!sheetOpen) return;
                  setSheet(() {
                    copyingTail = false;
                    copiedTip = '已复制最近日志片段（${_fmtLogBytes(tail.length)}）';
                  });
                  if (mounted) _toast('已复制最近日志片段');
                }

                Future<void> doUpload() async {
                  if (uploading) return;
                  setSheet(() {
                    uploading = true;
                    uploadError = '';
                    copiedTip = '';
                  });
                  final res = await AppSession.I.uploadClientLog(
                    note: noteCtrl.text.trim(),
                    includePrev: prevBytes > 0 && includePrev,
                    source: 'settings',
                  );
                  if (!sheetOpen) return;
                  if (res['success'] == true) {
                    noteCtrl.clear();
                    setSheet(() {
                      uploading = false;
                      uploadError = '';
                      lastReceipt = res;
                    });
                    Log.fileSizes().then((fresh) {
                      if (!sheetOpen) return;
                      setSheet(() {
                        curBytes = fresh.currentBytes;
                        prevBytes = fresh.prevBytes;
                      });
                    });
                    loadHistory();
                  } else {
                    setSheet(() {
                      uploading = false;
                      uploadError =
                          (res['error'] ?? '上传失败，请稍后重试').toString();
                    });
                  }
                }

                final showFallback = !isLoggedIn || uploadError.isNotEmpty;

                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: P.line,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text('上传诊断日志', style: T2.sheetTitle),
                      const SizedBox(height: 4),
                      Text(
                        prevBytes > 0
                            ? '当前日志 ${_fmtLogBytes(curBytes)} · 上次会话 ${_fmtLogBytes(prevBytes)} · 仅用于定位故障'
                            : '当前日志 ${_fmtLogBytes(curBytes)} · 仅用于定位故障',
                        style: T2.caption,
                      ),
                      const SizedBox(height: 14),
                      if (lastReceipt != null) ...[
                        _buildLogReceiptCard(lastReceipt!, copyCode),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: noteCtrl,
                        maxLength: 200,
                        minLines: 1,
                        maxLines: 2,
                        style: t(13.5, color: P.ink),
                        cursorColor: P.primary,
                        decoration: InputDecoration(
                          hintText: '可选：一句话描述遇到的问题（如：点播卡住、画面黑屏）',
                          hintStyle: t(12.5, color: P.ink3),
                          filled: true,
                          fillColor: P.surfaceAlt,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (prevBytes > 0) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                          decoration: BoxDecoration(
                            color: P.surface,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '附带上次会话日志（sw.prev.log）',
                                      style: T2.rowTitle,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '体积 ${_fmtLogBytes(prevBytes)} · 适合排查闪退或重启前问题',
                                      style: t(11,
                                          w: FontWeight.w500, color: P.ink3),
                                    ),
                                  ],
                                ),
                              ),
                              AppSwitch(
                                value: includePrev,
                                onChanged: uploading
                                    ? null
                                    : (v) => setSheet(() => includePrev = v),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (showFallback) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: P.errorContainer.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.info_outline_rounded,
                                      size: 16, color: P.onErrorContainer),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      uploadError.isNotEmpty
                                          ? uploadError
                                          : '当前未登录账号，暂无法上传到服务器；你可以先复制最近日志片段发给管理员。',
                                      style: t(12,
                                          w: FontWeight.w600,
                                          color: P.onErrorContainer,
                                          height: 1.4),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              PillButton(
                                label: copyingTail
                                    ? '正在读取日志…'
                                    : '复制最近日志片段',
                                kind: PillKind.soft,
                                icon: Icons.content_copy_rounded,
                                height: 42,
                                fontSize: 13,
                                expand: true,
                                loading: copyingTail,
                                onTap: copyingTail ? null : copyTail,
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      PillButton(
                        label: uploading ? '正在上传…' : '上传日志',
                        icon: Icons.cloud_upload_outlined,
                        expand: true,
                        loading: uploading,
                        onTap: uploading ? null : doUpload,
                      ),
                      if (copiedTip.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Icon(Icons.check_circle_outline_rounded,
                                size: 15, color: P.primary),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                copiedTip,
                                style: t(12, w: FontWeight.w600, color: P.primary),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      _buildLogHistorySection(
                        isLoggedIn: isLoggedIn,
                        loading: historyLoading,
                        items: history,
                        onRefresh: loadHistory,
                        onCopyCode: copyCode,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    sheetOpen = false;
    noteCtrl.dispose();
    if (mounted) _refreshLogSizes();
  }

  Future<void> _checkWatchNotify() async {
    try {
      final r = await AppSession.I.watchNotifyGet();
      if (!mounted) return;
      setState(() {
        if (r['success'] != true) {
          _watchNotifySub = '读取失败';
          return;
        }
        final my = (r['myEmail'] ?? '').toString();
        final smtpReady = r['smtpReady'] == true;
        if (!smtpReady) {
          _watchNotifySub = '未启用 · 需要先配 QQ 邮箱 SMTP';
        } else if (my.isEmpty) {
          _watchNotifySub = '未设置 · 点这里填双方的 QQ 邮箱';
        } else {
          _watchNotifySub = '已开启 · 提醒发到 $my';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _watchNotifySub = '读取失败，点这里重试');
    }
  }

  /// SMTP 配置表单（内嵌在观影提醒面板里）。
  ///
  /// 为什么放这里：服务端有 set-mail-settings 这个 admin action，
  /// 直接在 App 里填就行，不用再去网页管理后台。
  /// QQ 邮箱只需要三样：邮箱地址、授权码、其余走默认（smtp.qq.com:465 SSL）。
  ///
  /// **controller 必须由调用方传入**：这个函数在 StatefulBuilder 的
  /// builder 里调用，每次 setSheet 都会重新执行。如果 controller 在
  /// 函数内 new，重建时就会换成新的空 controller，用户输入的内容
  /// 立刻消失（曾经就是这个 bug）。
  Widget _smtpForm(
    TextEditingController userCtrl,
    TextEditingController codeCtrl,
    void Function(void Function()) setSheet,
    VoidCallback onDone,
    ValueNotifier<bool> busyNotifier,
    ValueNotifier<String> msgNotifier,
  ) {
    return StatefulBuilder(
      builder: (ctx3, setInner) {
        // 用外部 Notifier 存状态，避免每次重建重置
        final busy = busyNotifier.value;
        final msg = msgNotifier.value;
        void setBusy(bool v) => busyNotifier.value = v;
        void setMsg(String v) => msgNotifier.value = v;
        return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('配置 QQ 邮箱 SMTP', style: T2.caption),
            const SizedBox(height: 4),
            Text(
              'QQ邮箱 → 设置 → 账户 → 开启「POP3/SMTP服务」\n'
              '会生成一串 16 位授权码，填在下面（不是QQ密码）',
              style: t(11, color: P.ink3, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: userCtrl,
              keyboardType: TextInputType.emailAddress,
              style: t(13, color: P.ink),
              decoration: InputDecoration(
                hintText: '发件邮箱，如 xxxxxx@qq.com',
                hintStyle: t(12.5, color: P.ink3),
                isDense: true,
                filled: true,
                fillColor: P.surfaceAlt,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: codeCtrl,
              obscureText: true,
              style: t(13, color: P.ink),
              decoration: InputDecoration(
                hintText: 'SMTP 授权码（16 位）',
                hintStyle: t(12.5, color: P.ink3),
                isDense: true,
                filled: true,
                fillColor: P.surfaceAlt,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (msg.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(msg,
                  style: t(11.5,
                      w: FontWeight.w600,
                      color: msg.contains('成功')
                          ? P.primary
                          : const Color(0xFFBA1A1A))),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: PillButton(
                label: '保存并启用',
                height: 40,
                fontSize: 13,
                loading: busy,
                onTap: busy
                    ? null
                    : () async {
                        final u = userCtrl.text.trim();
                        final c = codeCtrl.text.trim();
                        if (u.isEmpty || !u.contains('@')) {
                          setMsg('请填完整的邮箱地址'); setInner(() {});
                          return;
                        }
                        if (c.isEmpty) {
                          setMsg('请填 SMTP 授权码'); setInner(() {});
                          return;
                        }
                        setBusy(true);
                        setMsg('');
                        setInner(() {});
                        final r = await AppSession.I.setMailSettings(
                          host: 'smtp.qq.com',
                          port: 465,
                          user: u,
                          authCode: c,
                          enabled: true,
                          secure: true,
                          useTls: true,
                        );
                        if (!mounted) return;
                        if (r['success'] != true) {
                          final d = (r['error'] ?? r['message'] ?? '').toString();
                          setBusy(false);
                          setMsg(d.isNotEmpty ? d : '保存失败');
                          setInner(() {});
                          return;
                        }
                        // 保存成功 → 立刻测连接
                        final t = await AppSession.I.testMailConnection();
                        if (!mounted) return;
                        setBusy(false);
                        if (t['success'] == true) {
                          setMsg('保存成功，SMTP 连接正常');
                        } else {
                          final e2 =
                              (t['error'] ?? t['message'] ?? '').toString();
                          setMsg('已保存，但连接失败：${e2.isNotEmpty ? e2 : "未知原因"}');
                        }
                        setInner(() {});
                        if (t['success'] == true) {
                          await Future.delayed(
                              const Duration(milliseconds: 800));
                          if (mounted) onDone();
                        }
                      },
              ),
            ),
          ],
        ),
        );
      },
    );
  }

  /// 观影提醒配置面板
  Future<void> _showWatchNotify() async {
    final r = await AppSession.I.watchNotifyGet();
    if (!mounted) return;

    final myEmail = (r['myEmail'] ?? '').toString();
    final smtpReady = r['smtpReady'] == true;
    final accounts = (r['accounts'] is List) ? (r['accounts'] as List) : [];
    final emailCtrl = TextEditingController(text: myEmail);
    // SMTP 表单的 controller 必须在这里创建，不能放进 _smtpForm 内部——
    // 那个函数在 StatefulBuilder 里每次重建都会重新执行，
    // controller 一换，用户刚输入的内容就消失了。
    final smtpUserCtrl = TextEditingController();
    final smtpCodeCtrl = TextEditingController();
    final smtpBusy = ValueNotifier<bool>(false);
    final smtpMsg = ValueNotifier<String>('');
    var busy = false;
    var msg = '';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: StatefulBuilder(
            builder: (ctx2, setSheet) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: P.line,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('观影提醒', style: T2.sheetTitle),
                  const SizedBox(height: 8),

                  // 用途说明卡：讲清「这个功能是干嘛的」
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: P.primaryContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.info_outline,
                                size: 15, color: P.onPrimaryContainer),
                            const SizedBox(width: 6),
                            Text('这个功能做什么',
                                style: t(12.5,
                                    w: FontWeight.w700,
                                    color: P.onPrimaryContainer)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '一个人开始看片、且房间里只有他自己，\n'
                          '连续播放满 3 分钟后，自动给另一个人发一封邮件，\n'
                          '告诉对方「我在看什么、什么时候开始的」。\n\n'
                          '用途：不用特意喊对方，对方看到邮件就知道你在等他了。\n'
                          '同一次观看只发一封，不会反复打扰。',
                          style: t(11.5,
                              color: P.onPrimaryContainer, height: 1.6),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // SMTP 状态
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: smtpReady
                          ? P.primaryContainer
                          : const Color(0xFFFFE8E8),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          smtpReady
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 16,
                          color: smtpReady
                              ? P.onPrimaryContainer
                              : const Color(0xFFBA1A1A),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            smtpReady
                                ? 'SMTP 已配置，可以发信'
                                : '服务器还没配 SMTP，需要填 QQ 邮箱授权码',
                            style: t(12,
                                w: FontWeight.w600,
                                color: smtpReady
                                    ? P.onPrimaryContainer
                                    : const Color(0xFFBA1A1A)),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ---- SMTP 未配置时，直接内嵌配置表单 ----
                  if (!smtpReady) ...[
                    const SizedBox(height: 14),
                    _smtpForm(smtpUserCtrl, smtpCodeCtrl, setSheet, () {
                      Navigator.pop(ctx);
                      _checkWatchNotify();
                    }, smtpBusy, smtpMsg),
                  ],

                  const SizedBox(height: 14),

                  Text('我的邮箱（QQ 邮箱）', style: T2.caption),
                  const SizedBox(height: 4),
                  Text(
                    '对方在看片时，提醒邮件会发到这个邮箱',
                    style: t(11, color: P.ink3),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    style: t(13, color: P.ink),
                    decoration: InputDecoration(
                      hintText: 'xxxxxx@qq.com',
                      hintStyle: t(13, color: P.ink3),
                      isDense: true,
                      filled: true,
                      fillColor: P.surfaceAlt,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 已有邮箱的账号列表
                  if (accounts.isNotEmpty) ...[
                    Text('账号邮箱', style: T2.caption),
                    const SizedBox(height: 6),
                    for (final a in accounts)
                      if (a is Map)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: P.surface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  a['isSelf'] == true
                                      ? Icons.person
                                      : Icons.person_outline,
                                  size: 15,
                                  color: P.ink3,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  (a['username'] ?? '').toString(),
                                  style: t(12.5,
                                      w: FontWeight.w600, color: P.ink),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    (a['email'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: t(12, color: P.ink3),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    const SizedBox(height: 8),
                  ],

                  if (msg.isNotEmpty) ...[
                    Text(msg,
                        style: t(12,
                            w: FontWeight.w600,
                            color: msg.contains('成功') || msg.contains('已保存')
                                ? P.primary
                                : const Color(0xFFBA1A1A))),
                    const SizedBox(height: 10),
                  ],

                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: '发送测试',
                          kind: PillKind.soft,
                          loading: busy,
                          onTap: busy || !smtpReady
                              ? null
                              : () async {
                                  final e = emailCtrl.text.trim();
                                  if (e.isEmpty) {
                                    setSheet(() => msg = '请先填邮箱');
                                    return;
                                  }
                                  setSheet(() {
                                    busy = true;
                                    msg = '';
                                  });
                                  // 先保存邮箱再测
                                  await AppSession.I.watchNotifySetEmail(e);
                                  final t =
                                      await AppSession.I.watchNotifyTest(
                                          email: e);
                                  if (!mounted) return;
                                  setSheet(() {
                                    busy = false;
                                    if (t['success'] == true) {
                                      msg = '测试邮件已发送，请查收';
                                    } else {
                                      // 错误信息可能在 error 或 message 里
                                      // （_ack 超时返回的是 message）
                                      final d = (t['error'] ?? t['message'] ?? '')
                                          .toString();
                                      msg = d.isNotEmpty ? d : '发送失败';
                                    }
                                  });
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PillButton(
                          label: '保存',
                          loading: busy,
                          onTap: busy
                              ? null
                              : () async {
                                  final e = emailCtrl.text.trim();
                                  setSheet(() {
                                    busy = true;
                                    msg = '';
                                  });
                                  final res =
                                      await AppSession.I.watchNotifySetEmail(e);
                                  if (!mounted || !ctx.mounted) return;
                                  setSheet(() => busy = false);
                                  if (res['success'] == true) {
                                    Navigator.pop(ctx);
                                  } else {
                                    final d = (res['error'] ??
                                            res['message'] ??
                                            '')
                                        .toString();
                                    setSheet(() => msg =
                                        d.isNotEmpty ? d : '保存失败');
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    emailCtrl.dispose();
    if (mounted) _checkWatchNotify();
  }

  Future<void> _checkOpenlist() async {
    try {
      final r = await AppSession.I.openlistConfigGet();
      if (!mounted) return;
      setState(() {
        if (r['success'] == true && r['configured'] == true) {
          _openlistSub = '已配置 · ${r['baseUrl']}';
        } else if (r['success'] == true) {
          _openlistSub = '未配置 · 点这里填 OpenList 地址';
        } else {
          _openlistSub = '只有服务器管理员能配置';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _openlistSub = '读取失败，点这里重试';
        });
      }
    }
  }

  /// 配置服务端 OpenList。
  ///
  /// 为什么不放在手机本地：OpenList 跑在 NAS 上，服务端用 localhost
  /// 直连最稳。放服务端后两台手机都不用填账号密码，也不受各自网络影响。
  Future<void> _showOpenlistConfig() async {
    final cur = await AppSession.I.openlistConfigGet();
    if (!mounted) return;
    final baseCtrl = TextEditingController(
        text: (cur['baseUrl'] ?? 'http://127.0.0.1:8877').toString());
    final userCtrl =
        TextEditingController(text: (cur['username'] ?? '').toString());
    final passCtrl = TextEditingController();
    var busy = false;
    String msg = '';

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: StatefulBuilder(
            builder: (ctx2, setSheet) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: P.line,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('片源 · OpenList', style: T2.sheetTitle),
                  const SizedBox(height: 6),
                  Text(
                    'OpenList 和服务器在同一台 NAS 上，填 127.0.0.1:8877 即可。\n'
                    '配置一次，所有客户端共用——换直链由服务器完成。',
                    style: T2.caption,
                  ),
                  const SizedBox(height: 14),
                  _olField(baseCtrl, 'OpenList 地址'),
                  const SizedBox(height: 10),
                  _olField(userCtrl, '账号'),
                  const SizedBox(height: 10),
                  _olField(passCtrl, '密码（留空表示不改）', obscure: true),
                  if (msg.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(msg,
                        style: t(12,
                            w: FontWeight.w600,
                            color: msg.contains('成功')
                                ? P.primary
                                : const Color(0xFFBA1A1A))),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: '测试连接',
                          kind: PillKind.soft,
                          loading: busy,
                          onTap: busy
                              ? null
                              : () async {
                                  setSheet(() {
                                    busy = true;
                                    msg = '';
                                  });
                                  // 先保存再测，否则测的是旧配置
                                  await AppSession.I.openlistConfigSet(
                                    baseUrl: baseCtrl.text.trim(),
                                    username: userCtrl.text.trim(),
                                    password: passCtrl.text,
                                  );
                                  final r =
                                      await AppSession.I.openlistConfigTest();
                                  if (!mounted) return;
                                  setSheet(() {
                                    busy = false;
                                    if (r['success'] == true) {
                                      // 自动探测成功时把真实地址回填，
                                      // 用户能看到服务端最终用了哪个地址
                                      final detected =
                                          (r['baseUrl'] ?? '').toString();
                                      if (detected.isNotEmpty &&
                                          r['autoDetected'] == true) {
                                        baseCtrl.text = detected;
                                      }
                                      msg =
                                          '连接成功，根目录 ${r['items']} 项'
                                          '${r['autoDetected'] == true ? "（自动探测到 $detected）" : ""}';
                                    } else {
                                      final tried = r['tried'];
                                      final list = tried is List
                                          ? tried.take(4).join('、')
                                          : '';
                                      msg = '${r['error'] ?? '连接失败'}'
                                          '${list.isNotEmpty ? "\n试过：$list" : ""}';
                                    }
                                  });
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PillButton(
                          label: '保存',
                          loading: busy,
                          onTap: busy
                              ? null
                              : () async {
                                  final r =
                                      await AppSession.I.openlistConfigSet(
                                    baseUrl: baseCtrl.text.trim(),
                                    username: userCtrl.text.trim(),
                                    password: passCtrl.text,
                                  );
                                  if (!mounted || !ctx.mounted) return;
                                  if (r['success'] == true) {
                                    Navigator.pop(ctx, true);
                                  } else {
                                    setSheet(() {
                                      msg = (r['error'] ?? '保存失败').toString();
                                    });
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    baseCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
    if (ok == true && mounted) {
      _checkOpenlist();
      showToast(context, '已保存片源配置');
    }
  }

  Widget _olField(TextEditingController c, String hint,
      {bool obscure = false}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      style: t(13, color: P.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: t(13, color: P.ink3),
        isDense: true,
        filled: true,
        fillColor: P.surfaceAlt,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  /// TMDB API Key 配置。
  ///
  /// 为什么需要它：实测只有 TMDB 的 API 和图床在手机上都能通
  /// （Bangumi 的 api.bgm.tv / lain.bgm.tv 被 TLS 阻断，
  /// 豆瓣图床 418 防盗链）。没有 Key 就只能手填海报。
  Future<void> _showTmdbKey() async {
    final ctrl = TextEditingController(text: Scraper.tmdbApiKey);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Container(
            decoration: BoxDecoration(
              color: P.bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: P.line,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text('TMDB API Key', style: T2.sheetTitle),
              const SizedBox(height: 6),
              Text(
                '免费申请：themoviedb.org → 设置 → API → 申请开发者 Key\n'
                '填「API Key (auth)」那串 32 位十六进制。',
                style: T2.caption,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: ctrl,
                style: t(13, color: P.ink),
                decoration: InputDecoration(
                  hintText: '粘贴 API Key',
                  hintStyle: t(13, color: P.ink3),
                  isDense: true,
                  filled: true,
                  fillColor: P.surfaceAlt,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: PillButton(
                  label: '保存',
                  onTap: () async {
                    final k = ctrl.text.trim();
                    Scraper.tmdbApiKey = k;
                    await AppSession.I.saveTmdbKey(k);
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  },
                ),
              ),
            ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (saved == true && mounted) {
      setState(() {});
      showToast(context, Scraper.tmdbReady ? '已保存，可以刮削了' : '已清空');
    }
  }

  Future<void> _showPlayerTuning() async {
    final pt = PlayerTuning.I;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: P.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('播放页参数', style: T2.sheetTitle),
            const SizedBox(height: 8),
            SelectableText(pt.filePath,
                style: t(11, color: P.ink3)),
            const SizedBox(height: 10),
            Text(pt.hasFile ? '文件已存在' : '文件不存在，点「生成模板」',
                style: t(12, w: FontWeight.w600,
                    color: pt.hasFile ? P.primary : const Color(0xFFE0A030))),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: PillButton(
                    label: '生成模板',
                    kind: PillKind.soft,
                    onTap: () async {
                      await pt.saveTemplate();
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      setState(() {});
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PillButton(
                    label: '重载',
                    onTap: () async {
                      await pt.load();
                      Log.i('tuning', 'reload from settings');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      setState(() {});
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _segmentedControl<T>({
    required List<(T value, String label)> items,
    required T selected,
    required ValueChanged<T> onSelected,
  }) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
        color: P.surfaceHigh,
        shape: P.squircle(P.rField),
      ),
      child: Row(
        children: [
          for (final (value, label) in items)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (value != selected) onSelected(value);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: ShapeDecoration(
                    color: value == selected ? P.surface : Colors.transparent,
                    shape: P.squircle(12),
                    shadows: value == selected ? P.cardShadowsE1 : const [],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T2.footnote.copyWith(
                      fontWeight:
                          value == selected ? FontWeight.w600 : FontWeight.w500,
                      color: value == selected ? P.primary : P.ink2,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _switchTile({
    required IconData icon,
    required String title,
    required String sub,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: ShapeDecoration(
              color: P.secondaryContainer,
              shape: P.squircle(12),
            ),
            child: Icon(icon, size: 20, color: P.onSecondaryContainer),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: T2.rowTitle),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(sub, style: t(11, w: FontWeight.w500, color: P.ink3)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          AppSwitch(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Future<void> _editReactions() async {
    final s = AppSession.I;
    final ctrl = TextEditingController(text: s.customReactions.join(' '));
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('自定义表情集', style: T2.sheetTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('空格分隔的表情，最多 12 个。改完在聊天/播放页反应栏直接生效。',
                style: t(12, w: FontWeight.w500, color: P.ink2, height: 1.4)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 12,
              style: t(16, w: FontWeight.w600, color: P.ink),
              cursorColor: P.primary,
              decoration: InputDecoration(
                hintText: '💖 😂 👍 🔥 …',
                hintStyle: t(16, w: FontWeight.w500, color: P.ink3),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: P.line),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: t(14, w: FontWeight.w600, color: P.ink2)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text('保存', style: t(14, w: FontWeight.w800, color: P.primary)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null) return;
    final list = res.split(RegExp(r'\s+')).where((e) => e.trim().isNotEmpty).toList();
    s.setCustomReactions(list);
    if (mounted) setState(() {});
    _toast('表情集已更新');
  }

  Future<void> _openAnnouncement() async {
    final s = AppSession.I;
    final isOwner = (s.roomState['owner'] ?? '') == (s.me['username'] ?? '');
    if (!isOwner) {
      _toast('屏幕公告需房主权限，请让房主在房间页设置');
      return;
    }
    final ctrl = TextEditingController(
        text: (s.roomState['marqueeText'] ?? '').toString());
    final enabled = (s.roomState['marqueeEnabled'] ?? false) == true;
    var wantOn = enabled;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('屏幕滚动公告', style: T2.sheetTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppSwitch(
                    value: wantOn,
                    onChanged: (v) => setD(() => wantOn = v),
                  ),
                  const SizedBox(width: 10),
                  Text(wantOn ? '滚动开启' : '滚动关闭',
                      style: t(13, w: FontWeight.w600, color: P.ink)),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                maxLines: 3,
                maxLength: 200,
                style: t(14, w: FontWeight.w500, color: P.ink),
                cursorColor: P.primary,
                decoration: InputDecoration(
                  hintText: '输入公告内容…（全员屏幕顶部滚动）',
                  hintStyle: t(14, w: FontWeight.w500, color: P.ink3),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: P.line),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('取消', style: t(14, w: FontWeight.w600, color: P.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('发布', style: t(14, w: FontWeight.w800, color: P.primary)),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (res == null) return;
    final text = ctrl.text.trim();
    if (!wantOn && text.isEmpty) {
      _toast('公告已关闭');
    }
    await s.setMarquee(enabled: wantOn, text: text.isEmpty ? ' ' : text);
    if (mounted) setState(() {});
    _toast(wantOn ? '公告已发布' : '公告已关闭');
  }

  Widget _navTile({
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: ShapeDecoration(
                  color: P.secondaryContainer,
                  shape: P.squircle(12),
                ),
                child: Icon(icon, size: 20, color: P.onSecondaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: T2.rowTitle),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(sub, style: t(11, w: FontWeight.w500, color: P.ink3)),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: P.ink3),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Text(k, style: t(13, w: FontWeight.w500, color: P.ink2)),
            const Spacer(),
            Flexible(
              child: Text(v,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: t(12.5, w: FontWeight.w600, color: P.ink)),
            ),
          ],
        ),
      );
}

/// 主题色色块。
///
/// 选中态用「外圈留白 + 主题色描边 + 白勾」，未选中是纯色块 + 淡边。
/// 原来选中态是黑色描边（P.ink），在深色主题上边界糊成一片，
/// 而且在浅色卡片上也显得脏——换成主题色自己的描边更清爽。
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.color, required this.selected});

  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: 44,
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? color : P.line,
          width: selected ? 2.5 : 1,
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                size: 18,
                // 浅色底（黄/青）上用深色勾，深色底上用白勾
                color: color.computeLuminance() > 0.6
                    ? const Color(0xFF1A1A1A)
                    : Colors.white,
              )
            : null,
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_theme_color.dart';
import '../session.dart';
import '../theme.dart';
import '../voice.dart';
import '../widgets.dart';

/// 一起看屏幕：复用房间 P2P WebRTC 通道实时共享手机屏幕，支持边看边聊与全屏缩放观看。
class ScreenShareScreen extends StatefulWidget {
  const ScreenShareScreen({super.key});

  @override
  State<ScreenShareScreen> createState() => _ScreenShareScreenState();
}

class _ScreenShareScreenState extends State<ScreenShareScreen> {
  bool _fullscreen = false;
  bool _showLocalPreview = false;
  bool _coverFit = false;
  bool _showFsHud = true;

  @override
  void initState() {
    super.initState();
    VoiceService.I.bind();
    VoiceService.I.ensureRenderers();
  }

  @override
  void dispose() {
    if (_fullscreen) {
      _restoreSystemUi();
    }
    super.dispose();
  }

  void _enterFullscreen() {
    setState(() {
      _fullscreen = true;
      _showFsHud = true;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  void _exitFullscreen() {
    setState(() => _fullscreen = false);
    _restoreSystemUi();
  }

  void _restoreSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }

  Future<void> _startShare() async {
    final ok = await VoiceService.I.startScreenShare();
    if (!mounted) return;
    final msg = VoiceService.I.lastMessage;
    if (msg.isNotEmpty) {
      showToast(context, msg);
    } else if (!ok) {
      showToast(context, '未能开启屏幕共享');
    }
  }

  Future<void> _stopShare() async {
    await VoiceService.I.stopScreenShare();
    if (!mounted) return;
    showToast(context, '已停止屏幕共享');
  }

  Future<void> _joinWatchOnly() async {
    if (AppSession.I.roomState.isEmpty) {
      showToast(context, '请先去「一起看」进入房间');
      return;
    }
    await VoiceService.I.join();
    if (!mounted) return;
    final msg = VoiceService.I.lastMessage;
    if (msg.isNotEmpty) {
      showToast(context, msg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final v = VoiceService.I;

    return ListenableBuilder(
      listenable: Listenable.merge([s, v]),
      builder: (context, _) {
        final inRoom = s.roomState.isNotEmpty;
        final roomName =
            (s.roomState['name'] ?? s.roomState['id'] ?? '').toString();
        final accent = AppThemeColor.primary;

        if (_fullscreen && v.remoteScreenSharing) {
          return _buildFullscreenViewer(v, accent);
        }

        // 若对方停止共享，自动退出全屏
        if (_fullscreen && !v.remoteScreenSharing) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _fullscreen) _exitFullscreen();
          });
        }

        return Scaffold(
          backgroundColor: P.bg,
          appBar: AppBar(
            backgroundColor: P.bg,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 0,
            title: Row(
              children: [
                Text('一起看屏幕', style: T2.pageTitle.copyWith(fontSize: 19)),
                const SizedBox(width: 10),
                _StatusBadge(v: v, inRoom: inRoom, accent: accent),
              ],
            ),
            actions: [
              if (v.active)
                IconButton(
                  tooltip: v.micMuted ? '取消静音' : '静音麦克风',
                  onPressed: v.toggleMic,
                  icon: Icon(
                    v.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    color: v.micMuted ? P.danger : accent,
                  ),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 28),
              children: [
                // 房间状态提示条
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: P.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        inRoom
                            ? Icons.meeting_room_rounded
                            : Icons.info_outline_rounded,
                        size: 18,
                        color: inRoom ? accent : P.ink3,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          inRoom
                              ? '当前房间：$roomName${v.peers.isNotEmpty ? ' · 对方已在通道内' : (v.active ? ' · 等待对方进入' : '')}'
                              : '还没进房间，请先去「一起看」进入房间后再共享屏幕',
                          style: t(12.5, w: FontWeight.w500, color: P.ink2),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 主画面区域
                if (v.remoteScreenSharing)
                  _buildRemoteScreenCard(v, accent)
                else if (v.localScreenSharing)
                  _buildLocalSharingCard(v, accent)
                else
                  _buildIdleHeroCard(v, inRoom, accent),

                const SizedBox(height: 14),

                // 手机内部音频共享开关（未共享时预设，共享中可实时开关）
                if (!v.remoteScreenSharing)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: P.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            v.shareSystemAudio
                                ? Icons.music_note_rounded
                                : Icons.music_off_rounded,
                            size: 19,
                            color: v.shareSystemAudio ? accent : P.ink3,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '同时共享手机音频',
                                style: t(14, w: FontWeight.w700, color: P.ink),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                v.localScreenSharing
                                    ? (v.localSystemAudioActive
                                        ? '正在同步手机媒体/游戏声音'
                                        : '当前仅共享画面（可随时打开）')
                                    : '同步抖音、B站、游戏等手机内部声音',
                                style: t(11.5, color: P.ink3),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: v.localScreenSharing
                              ? v.localSystemAudioActive
                              : v.shareSystemAudio,
                          activeTrackColor: accent,
                          onChanged: (val) async {
                            final ok = await v.setLocalSystemAudio(val);
                            if (!context.mounted) return;
                            if (!ok && v.lastMessage.isNotEmpty) {
                              showToast(context, v.lastMessage);
                            }
                          },
                        ),
                      ],
                    ),
                  ),

                // 画质策略选择（清晰度优先 / 均衡 / 流畅度优先，共享中可实时切换）
                if (!v.remoteScreenSharing) ...[
                  const SizedBox(height: 10),
                  _QualityModeCard(
                    mode: v.screenQualityMode,
                    accent: accent,
                    onChanged: (m) => v.setScreenQualityMode(m),
                  ),
                ],

                const SizedBox(height: 14),

                // 操作按钮区
                if (v.localScreenSharing) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _stopShare,
                      style: FilledButton.styleFrom(
                        backgroundColor: P.danger,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 52),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.stop_screen_share_rounded,
                          size: 20),
                      label: Text('停止共享屏幕',
                          style: t(15.5,
                              w: FontWeight.w700, color: Colors.white)),
                    ),
                  ),
                ] else ...[
                  SizedBox(
                    width: double.infinity,
                    child: PillButton(
                      label: v.screenShareBusy
                          ? '正在准备屏幕共享…'
                          : '开始共享我的屏幕',
                      height: 52,
                      fontSize: 15.5,
                      loading: v.screenShareBusy,
                      onTap: (!inRoom || v.screenShareBusy)
                          ? null
                          : _startShare,
                    ),
                  ),
                  if (!v.active) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed:
                            (!inRoom || v.busy) ? null : _joinWatchOnly,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          shape: const StadiumBorder(),
                          side: BorderSide(color: P.surfaceHigh, width: 1.2),
                          foregroundColor: P.ink,
                        ),
                        icon: const Icon(Icons.visibility_rounded, size: 18),
                        label: Text(
                          v.busy ? '正在连接通道…' : '仅加入观看（等对方共享）',
                          style: t(14, w: FontWeight.w600, color: P.ink),
                        ),
                      ),
                    ),
                  ],
                ],

                // 已连上通道时的快捷控制栏
                if (v.active) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _QuickActionChip(
                          icon: v.micMuted
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          label: v.micMuted ? '麦克风已静音' : '麦克风开启中',
                          active: !v.micMuted,
                          accent: accent,
                          onTap: v.toggleMic,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _QuickActionChip(
                          icon: Icons.call_end_rounded,
                          label: '断开连接',
                          danger: true,
                          accent: accent,
                          onTap: () async {
                            if (v.localScreenSharing) {
                              await v.stopScreenShare(renegotiate: false);
                            }
                            await v.leave();
                            if (!context.mounted) return;
                            showToast(context, '已退出共享通道');
                          },
                        ),
                      ),
                    ],
                  ),
                ],

                if (v.lastMessage.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      v.lastMessage,
                      style: t(12, w: FontWeight.w500, color: P.ink3),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],

                const SizedBox(height: 20),
                // 使用说明卡片
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: P.surface,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.tips_and_updates_rounded,
                              size: 17, color: accent),
                          const SizedBox(width: 8),
                          Text('使用小贴士',
                              style: t(13.5, w: FontWeight.w700, color: P.ink)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _tipRow('1. 点击「开始共享我的屏幕」并同意系统录屏弹窗后，切回桌面刷抖音、B站、淘宝或玩游戏，对方都能实时看到。'),
                      const SizedBox(height: 6),
                      _tipRow('2. 开启「同时共享手机音频」后，支持同步传输手机内部媒体/游戏声音（需 Android 10+；少数受版权保护禁止内录的 App 可能无声）。'),
                      const SizedBox(height: 6),
                      _tipRow('3. 观看方点「仅加入观看」即可等待画面，收到画面后支持双指缩放、全屏观看，并可独立开关手机音频或麦克风。'),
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

  Widget _buildRemoteScreenCard(VoiceService v, Color accent) {
    final sharer =
        v.remoteScreenSharerName.isEmpty ? '对方' : v.remoteScreenSharerName;
    return ValueListenableBuilder<RTCVideoValue>(
      valueListenable: v.remoteRenderer,
      builder: (context, val, _) {
        final rawRatio =
            (val.width > 0 && val.height > 0) ? (val.width / val.height) : (9 / 19.5);
        final ratio = rawRatio.clamp(9 / 21, 16 / 9).toDouble();

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: AspectRatio(
              aspectRatio: ratio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: const Color(0xFF0E0F12)),
                  InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: RTCVideoView(
                      v.remoteRenderer,
                      objectFit: _coverFit
                          ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
                          : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                    ),
                  ),
                  // 顶部渐变轻遮罩 + 悬浮磨砂信息条（无多余留白、无黑边溢出）
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 10, 18),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.58),
                            Colors.transparent,
                          ],
                        ),
                      ),
                      child: Row(
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.42),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF4ADE80),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      '$sharer 的屏幕${v.remoteSystemAudioActive ? ' · 含音频' : ''}',
                                      style: t(12,
                                          w: FontWeight.w600,
                                          color: Colors.white),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (v.remoteSystemAudioActive) ...[
                            _OverlayIconPill(
                              icon: v.remoteSystemAudioMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: v.remoteSystemAudioMuted
                                  ? const Color(0xFFFF6B6B)
                                  : Colors.white,
                              tooltip: v.remoteSystemAudioMuted
                                  ? '恢复手机音频'
                                  : '静音手机音频',
                              onTap: v.toggleRemoteSystemAudioMute,
                            ),
                            const SizedBox(width: 6),
                          ],
                          _OverlayIconPill(
                            icon: _coverFit
                                ? Icons.fit_screen_rounded
                                : Icons.crop_free_rounded,
                            tooltip: _coverFit ? '完整适应' : '铺满画面',
                            onTap: () =>
                                setState(() => _coverFit = !_coverFit),
                          ),
                          const SizedBox(width: 6),
                          _OverlayIconPill(
                            icon: Icons.fullscreen_rounded,
                            tooltip: '全屏观看',
                            onTap: _enterFullscreen,
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 右下角轻提示：支持双指缩放
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.38),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '双指缩放',
                          style: t(10.5,
                              w: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.85)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocalSharingCard(VoiceService v, Color accent) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.4), width: 1.2),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.screen_share_rounded, size: 28, color: accent),
          ),
          const SizedBox(height: 12),
          Text('正在共享你的屏幕', style: t(16.5, w: FontWeight.w800, color: P.ink)),
          const SizedBox(height: 6),
          Text(
            '现在可以切到桌面或任意 App，画面会持续同步给对方。\n顶部通知栏也会保留共享提示。',
            textAlign: TextAlign.center,
            style: t(12.5, color: P.ink2, height: 1.45),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: () =>
                setState(() => _showLocalPreview = !_showLocalPreview),
            icon: Icon(
              _showLocalPreview
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 16,
              color: accent,
            ),
            label: Text(
              _showLocalPreview ? '收起本机预览（防套娃）' : '展开本机预览',
              style: t(12.5, w: FontWeight.w600, color: accent),
            ),
          ),
          if (_showLocalPreview) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                color: Colors.black,
                height: 220,
                width: double.infinity,
                child: RTCVideoView(
                  v.localRenderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildIdleHeroCard(VoiceService v, bool inRoom, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.cast_connected_rounded, size: 32, color: accent),
          ),
          const SizedBox(height: 14),
          Text(
            v.active ? '已在共享通道中' : '实时共享手机屏幕',
            style: t(16.5, w: FontWeight.w800, color: P.ink),
          ),
          const SizedBox(height: 8),
          Text(
            v.active
                ? (v.peers.isEmpty
                    ? '等待对方加入通道，或点下方直接开始共享你的屏幕'
                    : '对方已在线，任意一方点「开始共享我的屏幕」即可同步画面')
                : (inRoom
                    ? '点对点直连传输，支持刷视频、逛网店、看攻略、边玩边聊'
                    : '请先在「一起看」页进入房间，再回来开启屏幕共享'),
            textAlign: TextAlign.center,
            style: t(12.5, color: P.ink2, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _buildFullscreenViewer(VoiceService v, Color accent) {
    final sharer =
        v.remoteScreenSharerName.isEmpty ? '对方' : v.remoteScreenSharerName;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitFullscreen();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _showFsHud = !_showFsHud),
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                child: RTCVideoView(
                  v.remoteRenderer,
                  objectFit: _coverFit
                      ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
                      : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                ),
              ),
              if (_showFsHud)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      MediaQuery.of(context).padding.top + 8,
                      12,
                      12,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.72),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: _exitFullscreen,
                          icon: const Icon(Icons.arrow_back_rounded,
                              color: Colors.white),
                        ),
                        Expanded(
                          child: Text(
                            '$sharer 的屏幕',
                            style: t(15,
                                w: FontWeight.w700, color: Colors.white),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (v.remoteSystemAudioActive)
                          IconButton(
                            tooltip:
                                v.remoteSystemAudioMuted ? '恢复手机音频' : '静音手机音频',
                            onPressed: v.toggleRemoteSystemAudioMute,
                            icon: Icon(
                              v.remoteSystemAudioMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: v.remoteSystemAudioMuted
                                  ? P.danger
                                  : Colors.white,
                            ),
                          ),
                        IconButton(
                          tooltip: _coverFit ? '完整适应' : '铺满画面',
                          onPressed: () =>
                              setState(() => _coverFit = !_coverFit),
                          icon: Icon(
                            _coverFit
                                ? Icons.fit_screen_rounded
                                : Icons.crop_free_rounded,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          tooltip: v.micMuted ? '取消静音' : '静音麦克风',
                          onPressed: v.toggleMic,
                          icon: Icon(
                            v.micMuted
                                ? Icons.mic_off_rounded
                                : Icons.mic_rounded,
                            color: v.micMuted ? P.danger : accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tipRow(String text) {
    return Text(text, style: t(12, color: P.ink2, height: 1.5));
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.v,
    required this.inRoom,
    required this.accent,
  });

  final VoiceService v;
  final bool inRoom;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    String label;
    Color bg;
    Color fg;
    if (v.localScreenSharing) {
      label = '共享中';
      bg = accent.withValues(alpha: 0.16);
      fg = accent;
    } else if (v.remoteScreenSharing) {
      label = '观看中';
      bg = const Color(0xFF4ADE80).withValues(alpha: 0.16);
      fg = const Color(0xFF4ADE80);
    } else if (v.active && v.connectedCount > 0) {
      label = '已连通';
      bg = const Color(0xFF4ADE80).withValues(alpha: 0.14);
      fg = const Color(0xFF4ADE80);
    } else if (v.active) {
      label = '等待对方';
      bg = P.surfaceHigh;
      fg = P.ink2;
    } else if (!inRoom) {
      label = '未进房';
      bg = P.surfaceHigh;
      fg = P.ink3;
    } else {
      label = '就绪';
      bg = P.surfaceHigh;
      fg = P.ink2;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: t(11, w: FontWeight.w700, color: fg)),
    );
  }
}

class _OverlayIconPill extends StatelessWidget {
  const _OverlayIconPill({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.color = Colors.white,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final child = Material(
      color: Colors.black.withValues(alpha: 0.42),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
    if (tooltip == null) return child;
    return Tooltip(message: tooltip!, child: child);
  }
}

class _QualityModeCard extends StatelessWidget {
  const _QualityModeCard({
    required this.mode,
    required this.accent,
    required this.onChanged,
  });

  final ScreenShareQualityMode mode;
  final Color accent;
  final ValueChanged<ScreenShareQualityMode> onChanged;

  String get _hint {
    switch (mode) {
      case ScreenShareQualityMode.resolution:
        return '优先保清晰度与文字锐利，适合刷视频、看页面、逛网店';
      case ScreenShareQualityMode.balanced:
        return '清晰度与帧率自动平衡，弱网时更稳';
      case ScreenShareQualityMode.framerate:
        return '优先保高帧率流畅，适合游戏与快节奏画面';
    }
  }

  @override
  Widget build(BuildContext context) {
    const items = [
      (ScreenShareQualityMode.resolution, '清晰度优先'),
      (ScreenShareQualityMode.balanced, '均衡'),
      (ScreenShareQualityMode.framerate, '流畅度优先'),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 17, color: accent),
              const SizedBox(width: 8),
              Text('画质偏好', style: t(14, w: FontWeight.w700, color: P.ink)),
              const Spacer(),
              Text('可实时切换', style: t(11, color: P.ink3)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _modeChip(
                    label: items[i].$2,
                    selected: mode == items[i].$1,
                    onTap: () => onChanged(items[i].$1),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(_hint, style: t(11.5, color: P.ink3)),
        ],
      ),
    );
  }

  Widget _modeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? accent.withValues(alpha: 0.18) : P.surfaceHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? accent : Colors.transparent,
              width: 1.2,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: t(
              12.5,
              w: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accent : P.ink2,
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;
  final bool active;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final fg = danger
        ? P.danger
        : (active ? accent : P.ink2);
    return Material(
      color: P.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t(13, w: FontWeight.w600, color: fg),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

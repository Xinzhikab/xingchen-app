import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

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

class _ScreenShareScreenState extends State<ScreenShareScreen>
    with WidgetsBindingObserver {
  bool _fullscreen = false;
  bool _showLocalPreview = false;
  bool _coverFit = false;
  bool _showFsHud = true;
  bool _screenLocked = false;
  bool _showUnlockChip = false;
  Timer? _unlockChipTimer;
  bool _danmakuVisible = true;
  bool _hasOverlayPerm = false;
  bool _remoteCtrlMode = false;
  bool _showRemoteNavBar = true;
  bool _tipsExpanded = false;
  bool _pendingEnableRemoteCtrl = false;
  final TransformationController _cardTransformCtrl =
      TransformationController();
  final TransformationController _fsTransformCtrl = TransformationController();
  final TextEditingController _danmakuCtrl = TextEditingController();
  final TextEditingController _remoteTextCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 一起看屏幕默认保持屏幕常亮，观看或共享期间不息屏
    unawaited(WakelockPlus.enable().catchError((_) {}));
    VoiceService.I.bind();
    VoiceService.I.ensureRenderers();
    _ensureSameCoupleRoom();
    _refreshOverlayPermission();
    unawaited(VoiceService.I.refreshRemoteServiceState());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshOverlayPermission();
      unawaited(_handleResumeRemoteServiceCheck());
    }
  }

  Future<void> _handleResumeRemoteServiceCheck() async {
    final ready = await VoiceService.I.refreshRemoteServiceState();
    if (!mounted) return;
    if (ready && _pendingEnableRemoteCtrl) {
      _pendingEnableRemoteCtrl = false;
      final ok = await VoiceService.I.setLocalRemoteControlEnabled(true);
      if (!mounted) return;
      if (ok) {
        showToast(context, '无障碍已就绪，已自动允许对方远程操控');
      }
    }
  }

  Future<void> _refreshOverlayPermission() async {
    final granted = await VoiceService.I.canDrawOverlays();
    if (!mounted) return;
    if (_hasOverlayPerm != granted) {
      setState(() => _hasOverlayPerm = granted);
    }
  }

  void _toggleScreenLock() {
    final next = !_screenLocked;
    _unlockChipTimer?.cancel();
    if (next && _remoteCtrlMode) {
      VoiceService.I.sendRemotePointer('c', 0, 0);
    }
    setState(() {
      _screenLocked = next;
      if (next) {
        _remoteCtrlMode = false;
        _showFsHud = false;
        _showUnlockChip = true;
      } else {
        _showUnlockChip = false;
        _showFsHud = true;
      }
    });
    if (next) {
      _scheduleHideUnlockChip();
      showToast(context, '已锁定画面防误触，轻点屏幕可解锁');
    } else {
      showToast(context, '已解锁画面');
    }
  }

  void _toggleRemoteCtrlMode(VoiceService v) {
    if (!v.remoteControlAllowed) {
      showToast(context, '请让对方在共享页开启「允许对方远程操控」');
      return;
    }
    final next = !_remoteCtrlMode;
    if (!next) {
      v.sendRemotePointer('c', 0, 0);
    } else {
      // 开启远控时还原缩放矩阵，防止缩放状态下坐标偏移或锁死无法还原
      _cardTransformCtrl.value = Matrix4.identity();
      _fsTransformCtrl.value = Matrix4.identity();
    }
    setState(() {
      _remoteCtrlMode = next;
      if (next) {
        _screenLocked = false;
        _showUnlockChip = false;
        _showRemoteNavBar = true;
      } else {
        _showFsHud = true;
      }
    });
    showToast(
      context,
      next ? '已开启远控：可直接点击、实时拖拽对方屏幕' : '已退出远控模式（恢复双指缩放）',
    );
  }

  void _showRemoteTextSheet(VoiceService v, Color accent) {
    _remoteTextCtrl.clear();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: P.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) {
        final bottomInset = MediaQuery.of(sheetCtx).viewInsets.bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, bottomInset + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.keyboard_rounded, size: 19, color: accent),
                  const SizedBox(width: 8),
                  Text('远程输入文字', style: t(15, w: FontWeight.w700, color: P.ink)),
                  const Spacer(),
                  Text('先点击对方输入框再发送', style: t(11.5, color: P.ink3)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: P.surfaceHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TextField(
                        controller: _remoteTextCtrl,
                        autofocus: true,
                        maxLength: 200,
                        textInputAction: TextInputAction.send,
                        style: t(14, color: P.ink),
                        onSubmitted: (val) {
                          if (val.isNotEmpty) {
                            v.sendRemoteText(val);
                            _remoteTextCtrl.clear();
                          }
                        },
                        decoration: InputDecoration(
                          counterText: '',
                          border: InputBorder.none,
                          hintText: '输入要发送到对方手机的文字…',
                          hintStyle: t(13, color: P.ink3),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final text = _remoteTextCtrl.text;
                      if (text.isEmpty) return;
                      v.sendRemoteText(text);
                      _remoteTextCtrl.clear();
                      showToast(context, '已发送文字到对方输入框');
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(64, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text('发送', style: t(13.5, w: FontWeight.w700, color: Colors.white)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => v.sendRemoteKey('backspace'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        side: BorderSide(color: P.surfaceHigh),
                        foregroundColor: P.ink,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.backspace_outlined, size: 16),
                      label: Text('退格删除', style: t(12.5, w: FontWeight.w600, color: P.ink)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        final text = _remoteTextCtrl.text;
                        if (text.isNotEmpty) {
                          v.sendRemoteText(text);
                          _remoteTextCtrl.clear();
                        }
                        v.sendRemoteKey('enter');
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        side: BorderSide(color: accent.withValues(alpha: 0.5)),
                        foregroundColor: accent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.keyboard_return_rounded, size: 16),
                      label: Text('回车 / 搜索', style: t(12.5, w: FontWeight.w600, color: accent)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _pokeUnlockChip() {
    setState(() => _showUnlockChip = !_showUnlockChip);
    if (_showUnlockChip) {
      _scheduleHideUnlockChip();
    } else {
      _unlockChipTimer?.cancel();
    }
  }

  void _scheduleHideUnlockChip() {
    _unlockChipTimer?.cancel();
    _unlockChipTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _screenLocked) {
        setState(() => _showUnlockChip = false);
      }
    });
  }

  void _sendDanmaku() {
    final text = _danmakuCtrl.text.trim();
    if (text.isEmpty) return;
    final sent = VoiceService.I.sendScreenDanmaku(text);
    _danmakuCtrl.clear();
    if (sent == 0 && mounted) {
      showToast(context, '对方通道未就绪，弹幕暂未送达');
    }
  }

  /// 进入或开启屏幕共享前，自动对齐到伴侣所在房间 / 情侣房，避免两人各在旧房间导致 peers=0。
  Future<bool> _ensureSameCoupleRoom() async {
    final s = AppSession.I;
    final target = (s.partnerRoomId.isNotEmpty
            ? s.partnerRoomId
            : s.coupleRoomId)
        .trim()
        .toUpperCase();
    final cur = (s.roomState['id'] ?? s.roomState['roomId'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (target.isNotEmpty && cur != target) {
      // 若之前已经在旧房间连了语音通道，先退出旧通道再切房
      if (VoiceService.I.active && !VoiceService.I.localScreenSharing) {
        await VoiceService.I.leave();
      }
      final resp = await s.switchRoom(target);
      if (resp['success'] != true && s.roomState.isEmpty) {
        return false;
      }
    }
    return s.roomState.isNotEmpty;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unlockChipTimer?.cancel();
    if (_remoteCtrlMode) {
      VoiceService.I.sendRemotePointer('c', 0, 0);
    }
    _danmakuCtrl.dispose();
    _remoteTextCtrl.dispose();
    _cardTransformCtrl.dispose();
    _fsTransformCtrl.dispose();
    unawaited(WakelockPlus.disable().catchError((_) {}));
    if (_fullscreen) {
      _restoreSystemUi();
    }
    super.dispose();
  }

  void _enterFullscreen() {
    _fsTransformCtrl.value = Matrix4.identity();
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
    _fsTransformCtrl.value = Matrix4.identity();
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
    final ready = await _ensureSameCoupleRoom();
    if (!ready) {
      if (!mounted) return;
      showToast(context, '请先去「一起看」进入房间');
      return;
    }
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
    final ready = await _ensureSameCoupleRoom();
    if (!ready) {
      if (!mounted) return;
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
        final roomId = (s.roomState['id'] ?? s.roomState['roomId'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
        final roomName =
            (s.roomState['name'] ?? s.roomState['id'] ?? '').toString();
        final roomLabel = (roomId.isNotEmpty && roomName != roomId)
            ? '$roomName ($roomId)'
            : roomName;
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
        // 若对方撤销远程操控权限或停止共享，自动退出远控模式
        if (_remoteCtrlMode &&
            (!v.remoteScreenSharing || !v.remoteControlAllowed)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _remoteCtrlMode) {
              setState(() => _remoteCtrlMode = false);
            }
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
                              ? '当前房间：$roomLabel${v.peers.isNotEmpty ? ' · 对方已在通道内' : (v.active ? ' · 等待对方进入' : '')}'
                              : '还没进房间，请先去「一起看」进入房间后再共享屏幕',
                          style: t(12.5, w: FontWeight.w500, color: P.ink2),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 主画面区域
                if (v.remoteScreenSharing) ...[
                  _buildRemoteScreenCard(v, accent),
                  if (v.remoteControlAllowed && _remoteCtrlMode) ...[
                    const SizedBox(height: 10),
                    _RemoteNavBar(
                      accent: accent,
                      darkOverlay: false,
                      onKey: v.sendRemoteKey,
                      onOpenKeyboard: () => _showRemoteTextSheet(v, accent),
                      onExit: () => _toggleRemoteCtrlMode(v),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _buildViewerQuickBar(v, accent),
                ] else if (v.localScreenSharing)
                  _buildLocalSharingCard(v, accent)
                else
                  _buildIdleHeroCard(v, inRoom, accent),

                const SizedBox(height: 12),

                // 主操作按钮区前置到首屏（单人独占互斥）
                if (v.localScreenSharing) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _stopShare,
                      style: FilledButton.styleFrom(
                        backgroundColor: P.danger,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 50),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.stop_screen_share_rounded,
                          size: 20),
                      label: Text('停止共享屏幕',
                          style: t(15,
                              w: FontWeight.w700, color: Colors.white)),
                    ),
                  ),
                ] else if (!v.remoteScreenSharing) ...[
                  SizedBox(
                    width: double.infinity,
                    child: PillButton(
                      label: v.screenShareBusy
                          ? '正在准备屏幕共享…'
                          : '开始共享我的屏幕',
                      height: 50,
                      fontSize: 15,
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
                          minimumSize: const Size(double.infinity, 46),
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

                // 实时弹幕输入框（纯 P2P 瞬时弹幕，不归档到聊天或剧集库）
                if (v.remoteScreenSharing ||
                    (v.localScreenSharing && v.peers.isNotEmpty)) ...[
                  const SizedBox(height: 10),
                  _DanmakuInputBar(
                    controller: _danmakuCtrl,
                    accent: accent,
                    onSend: _sendDanmaku,
                  ),
                ],

                // 方案 B：观看方双独立音量滑块（人声与共享视频声音互不干扰）
                if (v.remoteScreenSharing) ...[
                  const SizedBox(height: 10),
                  _AudioMixCard(
                    voiceGain: v.remoteVoiceGain,
                    sysGain: v.remoteSystemAudioMuted ? 0.0 : v.remoteSysAudioGain,
                    accent: accent,
                    onVoiceChanged: (val) =>
                        v.setRemoteMixGains(voiceGain: val),
                    onSysChanged: (val) => v.setRemoteMixGains(sysGain: val),
                  ),
                ],

                // 共享设置聚合卡片（手机音频 / 悬浮窗弹幕 / 远程操控）
                if (!v.remoteScreenSharing) ...[
                  const SizedBox(height: 12),
                  _buildSharingSettingsGroup(v, accent),
                ],

                // 画质策略选择（超清 1080p / 高清 60帧 / 极速 60帧；共享端与观看端均可实时切换）
                const SizedBox(height: 10),
                _QualityModeCard(
                  mode: v.screenQualityMode,
                  accent: accent,
                  isViewer: v.remoteScreenSharing,
                  onChanged: (m) async {
                    await v.setScreenQualityMode(m);
                    if (!context.mounted) return;
                    if (v.lastMessage.isNotEmpty) {
                      showToast(context, v.lastMessage);
                    }
                  },
                ),

                // 已连上通道时的快捷控制栏
                if (v.active) ...[
                  const SizedBox(height: 10),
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
                  const SizedBox(height: 10),
                  Center(
                    child: Text(
                      v.lastMessage,
                      style: t(12, w: FontWeight.w500, color: P.ink3),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],

                const SizedBox(height: 14),
                _buildTipsCard(accent),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildViewerQuickBar(VoiceService v, Color accent) {
    final remoteCtrlActive =
        !_screenLocked && v.remoteControlAllowed && _remoteCtrlMode;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ViewerToolButton(
              icon: Icons.touch_app_rounded,
              label: remoteCtrlActive ? '退出远控' : '远程操控',
              active: remoteCtrlActive,
              dimmed: !v.remoteControlAllowed,
              accent: accent,
              onTap: () => _toggleRemoteCtrlMode(v),
            ),
          ),
          Expanded(
            child: _ViewerToolButton(
              icon: _danmakuVisible
                  ? Icons.subtitles_rounded
                  : Icons.subtitles_off_rounded,
              label: _danmakuVisible ? '弹幕开' : '弹幕关',
              active: _danmakuVisible,
              accent: accent,
              onTap: () => setState(() => _danmakuVisible = !_danmakuVisible),
            ),
          ),
          if (v.remoteSystemAudioActive)
            Expanded(
              child: _ViewerToolButton(
                icon: v.remoteSystemAudioMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                label: v.remoteSystemAudioMuted ? '音已静' : '视频声',
                active: !v.remoteSystemAudioMuted,
                danger: v.remoteSystemAudioMuted,
                accent: accent,
                onTap: v.toggleRemoteSystemAudioMute,
              ),
            ),
          Expanded(
            child: _ViewerToolButton(
              icon: Icons.fullscreen_rounded,
              label: '全屏看',
              active: false,
              accent: accent,
              onTap: _enterFullscreen,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSharingSettingsGroup(VoiceService v, Color accent) {
    return Container(
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(18),
        border: v.localRemoteControlActive
            ? Border.all(
                color: accent.withValues(alpha: 0.42),
                width: 1.1,
              )
            : null,
      ),
      child: Column(
        children: [
          // 1. 手机内部音频共享
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            child: Row(
              children: [
                _SettingIconBox(
                  icon: v.shareSystemAudio
                      ? Icons.music_note_rounded
                      : Icons.music_off_rounded,
                  active: v.shareSystemAudio,
                  accent: accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('同时共享手机音频',
                          style: t(14, w: FontWeight.w700, color: P.ink)),
                      const SizedBox(height: 2),
                      Text(
                        v.localScreenSharing
                            ? (v.localSystemAudioActive
                                ? (v.systemAudioSignalState == 'streaming'
                                    ? '正在通过独立媒体通道传输手机声音'
                                    : (v.systemAudioSignalState == 'silenced'
                                        ? '已被系统静音（可能与通话/App 策略冲突）'
                                        : '已就绪，播放视频或游戏时自动传输'))
                                : '当前仅共享画面（可随时打开）')
                            : '同步 B站、浏览器、游戏等手机内部声音',
                        style: t(
                          11.5,
                          color: v.localScreenSharing &&
                                  v.localSystemAudioActive &&
                                  v.systemAudioSignalState == 'silenced'
                              ? P.danger
                              : P.ink3,
                        ),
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
                    if (!mounted) return;
                    if (!ok && v.lastMessage.isNotEmpty) {
                      showToast(context, v.lastMessage);
                    }
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, indent: 63, endIndent: 15, color: P.surfaceHigh),
          // 2. 共享端悬浮窗弹幕提示
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            child: Column(
              children: [
                Row(
                  children: [
                    _SettingIconBox(
                      icon: Icons.chat_bubble_outline_rounded,
                      active: v.danmakuOverlayEnabled,
                      accent: accent,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('共享时悬浮窗提示弹幕',
                              style: t(14, w: FontWeight.w700, color: P.ink)),
                          const SizedBox(height: 2),
                          Text(
                            !v.danmakuOverlayEnabled
                                ? '已关闭后台弹幕提示'
                                : (_hasOverlayPerm
                                    ? '悬浮窗已授权：切其他 App 时顶部毛玻璃气泡弹出'
                                    : '未开悬浮窗权限，当前自动用顶部横幅提示'),
                            style: t(11.5, color: P.ink3),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: v.danmakuOverlayEnabled,
                      activeTrackColor: accent,
                      onChanged: (val) async {
                        final hasOverlay =
                            await v.setDanmakuOverlayEnabled(val);
                        if (!mounted) return;
                        await _refreshOverlayPermission();
                        if (val && !hasOverlay && mounted) {
                          showToast(
                              context, '已开启（未授悬浮窗权限将自动用顶部横幅提示）');
                        }
                      },
                    ),
                  ],
                ),
                if (v.danmakuOverlayEnabled) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (!_hasOverlayPerm) ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => v.openOverlaySettings(),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              side: BorderSide(
                                  color: accent.withValues(alpha: 0.5)),
                              foregroundColor: accent,
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(Icons.layers_outlined, size: 15),
                            label: Text('开启系统悬浮窗',
                                style: t(12,
                                    w: FontWeight.w600, color: accent)),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => v.testDanmakuOverlay(),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: P.surfaceHigh),
                            foregroundColor: P.ink2,
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 16),
                          label: Text('测试弹幕弹窗',
                              style: t(12, w: FontWeight.w600, color: P.ink2)),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, indent: 63, endIndent: 15, color: P.surfaceHigh),
          // 3. 共享端远程操控授权
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _SettingIconBox(
                      icon: Icons.touch_app_rounded,
                      active: v.localRemoteControlEnabled &&
                          v.localRemoteServiceReady,
                      accent: accent,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('允许对方远程操控',
                              style: t(14, w: FontWeight.w700, color: P.ink)),
                          const SizedBox(height: 2),
                          Text(
                            !v.localRemoteServiceReady
                                ? '需先开启「星辰远程协助」无障碍服务'
                                : (v.localRemoteControlActive
                                    ? '已开启 · 对方当前可点击、拖拽、打字及操作返回键'
                                    : (v.localRemoteControlEnabled
                                        ? '已就绪 · 开始共享屏幕后自动允许对方操控'
                                        : '无障碍已就绪 · 打开开关即可允许对方协助操作')),
                            style: t(
                              11.5,
                              color:
                                  v.localRemoteControlActive ? accent : P.ink3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: v.localRemoteControlEnabled &&
                          v.localRemoteServiceReady,
                      activeTrackColor: accent,
                      onChanged: (val) async {
                        if (val && !v.localRemoteServiceReady) {
                          final ready = await v.refreshRemoteServiceState();
                          if (!mounted) return;
                          if (!ready) {
                            _pendingEnableRemoteCtrl = true;
                            showToast(
                              context,
                              '请先在系统无障碍中开启「星辰远程协助」，返回后将自动启用',
                            );
                            await v.openAccessibilitySettings();
                            return;
                          }
                        }
                        _pendingEnableRemoteCtrl = false;
                        final ok = await v.setLocalRemoteControlEnabled(val);
                        if (!mounted) return;
                        if (ok) {
                          showToast(
                            context,
                            val ? '已允许对方远程操控（随时可关闭）' : '已关闭远程操控',
                          );
                        }
                      },
                    ),
                  ],
                ),
                if (!v.localRemoteServiceReady) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            _pendingEnableRemoteCtrl = true;
                            v.openAccessibilitySettings();
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(
                                color: accent.withValues(alpha: 0.5)),
                            foregroundColor: accent,
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.accessibility_new_rounded,
                              size: 15),
                          label: Text('开启无障碍服务',
                              style:
                                  t(12, w: FontWeight.w600, color: accent)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => v.openAppDetailsSettings(),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: P.surfaceHigh),
                            foregroundColor: P.ink2,
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.security_rounded, size: 15),
                          label: Text('允许受限设置',
                              style: t(12, w: FontWeight.w600, color: P.ink2)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Android 13+ 侧载安装若提示受限：先点右侧「允许受限设置」→ 右上角 ⋮ 允许，再点左侧开启。',
                    style: t(11, color: P.ink3, height: 1.35),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTipsCard(Color accent) {
    return Container(
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _tipsExpanded = !_tipsExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Icon(Icons.tips_and_updates_rounded, size: 17, color: accent),
                  const SizedBox(width: 8),
                  Text('使用小贴士',
                      style: t(13.5, w: FontWeight.w700, color: P.ink)),
                  const Spacer(),
                  Icon(
                    _tipsExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: P.ink3,
                  ),
                ],
              ),
            ),
          ),
          if (_tipsExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _tipRow('1. 点击「开始共享我的屏幕」并同意系统录屏弹窗后，切回桌面刷抖音、B站、淘宝或玩游戏，对方都能实时看到。'),
                  const SizedBox(height: 6),
                  _tipRow('2. 开启「同时共享手机音频」后，支持同步传输手机内部媒体/游戏声音（需 Android 10+；少数受版权保护禁止内录的 App 可能无声）。'),
                  const SizedBox(height: 6),
                  _tipRow('3. 观看方点「仅加入观看」即可等待画面，收到画面后支持双指缩放、全屏观看，并可独立开关手机音频或麦克风。'),
                  const SizedBox(height: 6),
                  _tipRow('4. 共享端打开「允许对方远程操控」后，观看端点击远程操控即可实时点击、跟手拖拽进度条、远程打字与操作返回/主页键。'),
                ],
              ),
            ),
        ],
      ),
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
        final statsTag = _formatStatsTag(v, width: val.width, height: val.height);

        final remoteCtrlActive =
            !_screenLocked && v.remoteControlAllowed && _remoteCtrlMode;

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: remoteCtrlActive
                ? Border.all(color: accent, width: 1.8)
                : null,
            boxShadow: [
              BoxShadow(
                color: remoteCtrlActive
                    ? accent.withValues(alpha: 0.24)
                    : Colors.black.withValues(alpha: 0.14),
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
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _screenLocked ? _pokeUnlockChip : null,
                    child: IgnorePointer(
                      ignoring: _screenLocked,
                      child: InteractiveViewer(
                        transformationController: _cardTransformCtrl,
                        minScale: 1.0,
                        maxScale: 4.0,
                        panEnabled: !_screenLocked && !remoteCtrlActive,
                        scaleEnabled: !_screenLocked && !remoteCtrlActive,
                        child: _RemoteTouchSurface(
                          enabled: remoteCtrlActive,
                          videoWidth: val.width,
                          videoHeight: val.height,
                          coverFit: _coverFit,
                          accent: accent,
                          onPointer: v.sendRemotePointer,
                          child: RTCVideoView(
                            v.remoteRenderer,
                            objectFit: _coverFit
                                ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
                                : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 实时滚动弹幕覆盖层（不归档）
                  if (_danmakuVisible)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: _ScreenDanmakuLayer(
                          stream: v.screenDanmakuStream,
                          accent: accent,
                          topInset: 48,
                        ),
                      ),
                    ),
                  // 锁定态浮现「点此解锁」按钮
                  if (_screenLocked && _showUnlockChip)
                    Positioned(
                      left: 12,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _LockPillButton(
                          accent: accent,
                          onTap: _toggleScreenLock,
                        ),
                      ),
                    ),
                  // 顶部渐变轻遮罩 + 悬浮磨砂信息条（精简为 4 个高频图标，360dp 屏不挤压标题）
                  if (!_screenLocked)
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
                                        '$sharer 的屏幕',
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
                            _OverlayIconPill(
                              icon: Icons.touch_app_rounded,
                              color: remoteCtrlActive
                                  ? Colors.white
                                  : (v.remoteControlAllowed
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.45)),
                              bgColor: remoteCtrlActive ? accent : null,
                              tooltip: v.remoteControlAllowed
                                  ? (remoteCtrlActive ? '退出远程操控' : '开启远程操控')
                                  : '对方未开启远程操控',
                              onTap: () => _toggleRemoteCtrlMode(v),
                            ),
                            const SizedBox(width: 6),
                            _OverlayIconPill(
                              icon: Icons.lock_open_rounded,
                              tooltip: '锁定画面防误触',
                              onTap: _toggleScreenLock,
                            ),
                            const SizedBox(width: 6),
                            _OverlayIconPill(
                              icon: _coverFit
                                  ? Icons.fit_screen_rounded
                                  : Icons.crop_free_rounded,
                              tooltip: _coverFit ? '完整适应' : '铺满画面',
                              onTap: () {
                                _cardTransformCtrl.value = Matrix4.identity();
                                setState(() => _coverFit = !_coverFit);
                              },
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
                  if (!_screenLocked) ...[
                    // 左下角实时分辨率 / 帧率 / 编码 / 码率 / RTT 遥测
                    if (statsTag.isNotEmpty)
                      Positioned(
                        left: 10,
                        bottom: 10,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              statsTag,
                              style: t(10.5,
                                  w: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.9)),
                            ),
                          ),
                        ),
                      ),
                    // 右下角轻提示：支持双指缩放 / 远控中
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            remoteCtrlActive ? '远控中 · 实时拖拽' : '双指缩放',
                            style: t(10.5,
                                w: FontWeight.w600,
                                color: remoteCtrlActive
                                    ? accent
                                    : Colors.white.withValues(alpha: 0.85)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _formatStatsTag(
    VoiceService v, {
    double width = 0,
    double height = 0,
  }) {
    final parts = <String>[];
    if (width > 0 && height > 0) {
      parts.add('${width.toInt()}×${height.toInt()}');
    }
    if (v.remoteVideoFps > 0) parts.add('${v.remoteVideoFps}fps');
    if (v.remoteVideoCodec.isNotEmpty) parts.add(v.remoteVideoCodec);
    if (v.remoteVideoKbps > 0) {
      parts.add(v.remoteVideoKbps >= 1000
          ? '${(v.remoteVideoKbps / 1000).toStringAsFixed(1)}M'
          : '${v.remoteVideoKbps}k');
    }
    if (v.remoteRttMs > 0) parts.add('${v.remoteRttMs}ms');
    return parts.join(' · ');
  }

  Widget _buildLocalSharingCard(VoiceService v, Color accent) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(20),
              border:
                  Border.all(color: accent.withValues(alpha: 0.4), width: 1.2),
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
                  child: Icon(Icons.screen_share_rounded,
                      size: 28, color: accent),
                ),
                const SizedBox(height: 12),
                Text('正在共享你的屏幕',
                    style: t(16.5, w: FontWeight.w800, color: P.ink)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    _MiniStatusTag(
                      icon: v.connectedCount > 0
                          ? Icons.visibility_rounded
                          : Icons.hourglass_top_rounded,
                      label: v.connectedCount > 0 ? '对方观看中' : '等待对方',
                      color: v.connectedCount > 0
                          ? const Color(0xFF4ADE80)
                          : P.ink3,
                    ),
                    _MiniStatusTag(
                      icon: Icons.high_quality_rounded,
                      label: VoiceService.screenQualityLabel(
                          v.screenQualityMode),
                      color: accent,
                    ),
                    if (v.localSystemAudioActive)
                      _MiniStatusTag(
                        icon: Icons.music_note_rounded,
                        label: v.systemAudioSignalState == 'streaming'
                            ? '音频传输中'
                            : '手机音频就绪',
                        color: accent,
                      ),
                    if (v.localRemoteControlActive)
                      _MiniStatusTag(
                        icon: Icons.touch_app_rounded,
                        label: '允许远控',
                        color: accent,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '现在可以切到桌面或任意 App，画面会持续同步给对方。\n对方发的实时弹幕也会以悬浮气泡弹出。',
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
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 共享端停留在 App 内时也能直接看到伴侣发来的滚动弹幕
          if (_danmakuVisible)
            Positioned.fill(
              child: IgnorePointer(
                child: _ScreenDanmakuLayer(
                  stream: v.screenDanmakuStream,
                  accent: accent,
                  topInset: 10,
                ),
              ),
            ),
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
    final remoteCtrlActive =
        !_screenLocked && v.remoteControlAllowed && _remoteCtrlMode;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_screenLocked) {
          _pokeUnlockChip();
          showToast(context, '画面已锁定，请先点击解锁');
          return;
        }
        if (remoteCtrlActive) {
          _toggleRemoteCtrlMode(v);
          return;
        }
        _exitFullscreen();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ValueListenableBuilder<RTCVideoValue>(
          valueListenable: v.remoteRenderer,
          builder: (context, val, _) {
            final fsStatsTag =
                _formatStatsTag(v, width: val.width, height: val.height);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: remoteCtrlActive
                  ? null
                  : () {
                      if (_screenLocked) {
                        _pokeUnlockChip();
                      } else {
                        setState(() => _showFsHud = !_showFsHud);
                      }
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    ignoring: _screenLocked,
                    child: InteractiveViewer(
                      transformationController: _fsTransformCtrl,
                      minScale: 1.0,
                      maxScale: 4.0,
                      panEnabled: !_screenLocked && !remoteCtrlActive,
                      scaleEnabled: !_screenLocked && !remoteCtrlActive,
                      child: _RemoteTouchSurface(
                        enabled: remoteCtrlActive,
                        videoWidth: val.width,
                        videoHeight: val.height,
                        coverFit: _coverFit,
                        accent: accent,
                        onPointer: v.sendRemotePointer,
                        child: RTCVideoView(
                          v.remoteRenderer,
                          objectFit: _coverFit
                              ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
                              : RTCVideoViewObjectFit
                                  .RTCVideoViewObjectFitContain,
                        ),
                      ),
                    ),
                  ),
                  if (remoteCtrlActive)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: accent.withValues(alpha: 0.72),
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_danmakuVisible)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: _ScreenDanmakuLayer(
                          stream: v.screenDanmakuStream,
                          accent: accent,
                          topInset: MediaQuery.of(context).padding.top + 56,
                        ),
                      ),
                    ),
                  if (_screenLocked && _showUnlockChip)
                    Positioned(
                      left: 16,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _LockPillButton(
                          accent: accent,
                          onTap: _toggleScreenLock,
                        ),
                      ),
                    ),
                  // 全屏远控模式：右上角轻量悬浮胶囊（随时折叠工具条或一键退出远控）+ 底部可收起导航栏
                  if (remoteCtrlActive) ...[
                    Positioned(
                      top: MediaQuery.of(context).padding.top + 10,
                      right: 12,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.7),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '远控中',
                              style: t(12,
                                  w: FontWeight.w700, color: Colors.white),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => setState(
                                  () => _showRemoteNavBar = !_showRemoteNavBar),
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  _showRemoteNavBar
                                      ? Icons.keyboard_arrow_down_rounded
                                      : Icons.keyboard_arrow_up_rounded,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () => _toggleRemoteCtrlMode(v),
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showRemoteNavBar)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: MediaQuery.of(context).padding.bottom + 10,
                        child: _RemoteNavBar(
                          accent: accent,
                          darkOverlay: true,
                          onKey: v.sendRemoteKey,
                          onOpenKeyboard: () => _showRemoteTextSheet(v, accent),
                          onExit: () => _toggleRemoteCtrlMode(v),
                        ),
                      ),
                  ],
                  if (!_screenLocked && !remoteCtrlActive && _showFsHud) ...[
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
                              constraints: const BoxConstraints.tightFor(
                                  width: 38, height: 38),
                              padding: EdgeInsets.zero,
                              onPressed: _exitFullscreen,
                              icon: const Icon(Icons.arrow_back_rounded,
                                  color: Colors.white),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '$sharer 的屏幕',
                                    style: t(14,
                                        w: FontWeight.w700,
                                        color: Colors.white),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (fsStatsTag.isNotEmpty)
                                    Text(
                                      fsStatsTag,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t(10.5,
                                          color: Colors.white
                                              .withValues(alpha: 0.72)),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints.tightFor(
                                  width: 36, height: 36),
                              padding: EdgeInsets.zero,
                              tooltip: v.remoteControlAllowed
                                  ? '开启远程操控'
                                  : '对方未开启远程操控',
                              onPressed: () => _toggleRemoteCtrlMode(v),
                              icon: Icon(
                                Icons.touch_app_rounded,
                                size: 21,
                                color: v.remoteControlAllowed
                                    ? accent
                                    : Colors.white.withValues(alpha: 0.4),
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints.tightFor(
                                  width: 36, height: 36),
                              padding: EdgeInsets.zero,
                              tooltip: _danmakuVisible ? '隐藏弹幕' : '显示弹幕',
                              onPressed: () => setState(
                                  () => _danmakuVisible = !_danmakuVisible),
                              icon: Icon(
                                _danmakuVisible
                                    ? Icons.subtitles_rounded
                                    : Icons.subtitles_off_rounded,
                                size: 21,
                                color: _danmakuVisible
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints.tightFor(
                                  width: 36, height: 36),
                              padding: EdgeInsets.zero,
                              tooltip: '锁定屏幕防误触',
                              onPressed: _toggleScreenLock,
                              icon: const Icon(Icons.lock_open_rounded,
                                  size: 20, color: Colors.white),
                            ),
                            if (v.remoteSystemAudioActive)
                              IconButton(
                                constraints: const BoxConstraints.tightFor(
                                    width: 36, height: 36),
                                padding: EdgeInsets.zero,
                                tooltip: v.remoteSystemAudioMuted
                                    ? '恢复手机音频'
                                    : '静音手机音频',
                                onPressed: v.toggleRemoteSystemAudioMute,
                                icon: Icon(
                                  v.remoteSystemAudioMuted
                                      ? Icons.volume_off_rounded
                                      : Icons.volume_up_rounded,
                                  size: 21,
                                  color: v.remoteSystemAudioMuted
                                      ? P.danger
                                      : Colors.white,
                                ),
                              ),
                            IconButton(
                              constraints: const BoxConstraints.tightFor(
                                  width: 36, height: 36),
                              padding: EdgeInsets.zero,
                              tooltip: _coverFit ? '完整适应' : '铺满画面',
                              onPressed: () {
                                _fsTransformCtrl.value = Matrix4.identity();
                                setState(() => _coverFit = !_coverFit);
                              },
                              icon: Icon(
                                _coverFit
                                    ? Icons.fit_screen_rounded
                                    : Icons.crop_free_rounded,
                                size: 21,
                                color: Colors.white,
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints.tightFor(
                                  width: 36, height: 36),
                              padding: EdgeInsets.zero,
                              tooltip: v.micMuted ? '取消静音' : '静音麦克风',
                              onPressed: v.toggleMic,
                              icon: Icon(
                                v.micMuted
                                    ? Icons.mic_off_rounded
                                    : Icons.mic_rounded,
                                size: 21,
                                color: v.micMuted ? P.danger : accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 全屏底部实时弹幕发送栏（不归档）
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: MediaQuery.of(context).padding.bottom + 12,
                      child: _DanmakuInputBar(
                        controller: _danmakuCtrl,
                        accent: accent,
                        darkOverlay: true,
                        onSend: _sendDanmaku,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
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
    this.bgColor,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final Color color;
  final Color? bgColor;

  @override
  Widget build(BuildContext context) {
    final child = Material(
      color: bgColor ?? Colors.black.withValues(alpha: 0.42),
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

class _AudioMixCard extends StatelessWidget {
  const _AudioMixCard({
    required this.voiceGain,
    required this.sysGain,
    required this.accent,
    required this.onVoiceChanged,
    required this.onSysChanged,
  });

  final double voiceGain;
  final double sysGain;
  final Color accent;
  final ValueChanged<double> onVoiceChanged;
  final ValueChanged<double> onSysChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.equalizer_rounded, size: 17, color: accent),
              const SizedBox(width: 8),
              Text('声音独立调节', style: t(14, w: FontWeight.w700, color: P.ink)),
              const Spacer(),
              Text('通话/媒体双通道', style: t(11, color: P.ink3)),
            ],
          ),
          const SizedBox(height: 6),
          _sliderRow(
            icon: voiceGain <= 0.01
                ? Icons.mic_off_rounded
                : Icons.record_voice_over_rounded,
            label: '对方人声',
            value: voiceGain,
            onToggleMute: () => onVoiceChanged(voiceGain <= 0.01 ? 1.0 : 0.0),
            onChanged: onVoiceChanged,
          ),
          _sliderRow(
            icon: sysGain <= 0.01
                ? Icons.volume_off_rounded
                : Icons.music_note_rounded,
            label: '视频声音',
            value: sysGain,
            onToggleMute: () => onSysChanged(sysGain <= 0.01 ? 1.0 : 0.0),
            onChanged: onSysChanged,
          ),
        ],
      ),
    );
  }

  Widget _sliderRow({
    required IconData icon,
    required String label,
    required double value,
    required VoidCallback onToggleMute,
    required ValueChanged<double> onChanged,
  }) {
    final muted = value <= 0.01;
    final pct = (value * 100).round();
    return Row(
      children: [
        InkWell(
          onTap: onToggleMute,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
              icon,
              size: 18,
              color: muted ? P.danger : accent,
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: t(12.5, w: FontWeight.w600, color: P.ink2),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: muted ? P.ink3 : accent,
              inactiveTrackColor: P.surfaceHigh,
              thumbColor: muted ? P.ink3 : accent,
              overlayShape: SliderComponentShape.noOverlay,
              trackHeight: 3.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              value: value.clamp(0.0, 1.6),
              min: 0.0,
              max: 1.6,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            muted ? '静音' : '$pct%',
            textAlign: TextAlign.right,
            style: t(11.5, w: FontWeight.w600, color: muted ? P.danger : P.ink3),
          ),
        ),
      ],
    );
  }
}

class _QualityModeCard extends StatelessWidget {
  const _QualityModeCard({
    required this.mode,
    required this.accent,
    required this.onChanged,
    this.isViewer = false,
  });

  final ScreenShareQualityMode mode;
  final Color accent;
  final ValueChanged<ScreenShareQualityMode> onChanged;
  final bool isViewer;

  String get _hint {
    switch (mode) {
      case ScreenShareQualityMode.resolution:
        return '1080p 原画硬编 H.264 High · 8.0 Mbps · 30fps 锁原画质，文字纤毫毕现';
      case ScreenShareQualityMode.balanced:
        return '900p 硬编 H.264 High · 6.0 Mbps · 60fps，清晰流畅兼顾';
      case ScreenShareQualityMode.framerate:
        return '720p 硬编 H.264 High · 3.5 Mbps · 60fps，低延迟抗弱网，适合游戏';
    }
  }

  @override
  Widget build(BuildContext context) {
    const items = [
      (ScreenShareQualityMode.resolution, '超清 1080p'),
      (ScreenShareQualityMode.balanced, '高清 60帧'),
      (ScreenShareQualityMode.framerate, '极速 60帧'),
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
              Text('清晰度档位', style: t(14, w: FontWeight.w700, color: P.ink)),
              const Spacer(),
              Text(isViewer ? '点选即时切换' : '共享中即时生效',
                  style: t(11, color: P.ink3)),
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

/// 屏幕锁定状态下的悬浮解锁按钮
class _LockPillButton extends StatelessWidget {
  const _LockPillButton({required this.accent, required this.onTap});

  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: accent.withValues(alpha: 0.75),
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_rounded, size: 17, color: accent),
              const SizedBox(width: 6),
              Text(
                '点此解锁',
                style: t(12.5, w: FontWeight.w700, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 屏幕共享瞬时弹幕输入框（纯 P2P DataChannel 发送，不归档）
class _DanmakuInputBar extends StatelessWidget {
  const _DanmakuInputBar({
    required this.controller,
    required this.accent,
    required this.onSend,
    this.darkOverlay = false,
  });

  final TextEditingController controller;
  final Color accent;
  final VoidCallback onSend;
  final bool darkOverlay;

  @override
  Widget build(BuildContext context) {
    final bg = darkOverlay
        ? Colors.black.withValues(alpha: 0.58)
        : P.surface;
    final fg = darkOverlay ? Colors.white : P.ink;
    final hintColor =
        darkOverlay ? Colors.white.withValues(alpha: 0.62) : P.ink3;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 5, 6, 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: darkOverlay
            ? Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8)
            : null,
      ),
      child: Row(
        children: [
          Icon(Icons.subtitles_rounded, size: 17, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              style: t(13.5, color: fg),
              maxLength: 80,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                hintText: '发条实时弹幕（不归档）…',
                hintStyle: t(13, color: hintColor),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: accent,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onSend,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Text(
                  '发送',
                  style: t(12.5, w: FontWeight.w700, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 屏幕共享多轨道滚动弹幕层（纯内存瞬时动画，4 轨道错峰防重叠）
class _ScreenDanmakuLayer extends StatefulWidget {
  const _ScreenDanmakuLayer({
    required this.stream,
    required this.accent,
    this.topInset = 44,
  });

  final Stream<ScreenDanmakuItem> stream;
  final Color accent;
  final double topInset;

  @override
  State<_ScreenDanmakuLayer> createState() => _ScreenDanmakuLayerState();
}

class _FlyingDanmaku {
  _FlyingDanmaku({
    required this.item,
    required this.lane,
    required this.controller,
  });

  final ScreenDanmakuItem item;
  final int lane;
  final AnimationController controller;
}

class _ScreenDanmakuLayerState extends State<_ScreenDanmakuLayer>
    with TickerProviderStateMixin {
  static const int _laneCount = 4;
  static const double _laneHeight = 32;

  StreamSubscription<ScreenDanmakuItem>? _sub;
  final List<_FlyingDanmaku> _active = [];
  final List<int> _laneLastMs = List<int>.filled(_laneCount, 0);

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen(_onDanmaku);
  }

  @override
  void didUpdateWidget(covariant _ScreenDanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stream != widget.stream) {
      _sub?.cancel();
      _sub = widget.stream.listen(_onDanmaku);
    }
  }

  void _onDanmaku(ScreenDanmakuItem item) {
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    var bestLane = 0;
    var oldest = _laneLastMs[0];
    for (var i = 1; i < _laneCount; i++) {
      if (_laneLastMs[i] < oldest) {
        oldest = _laneLastMs[i];
        bestLane = i;
      }
    }
    _laneLastMs[bestLane] = now;

    final durMs = (6200 + item.text.length * 45).clamp(5800, 9200);
    final ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: durMs),
    );
    final entry = _FlyingDanmaku(item: item, lane: bestLane, controller: ctrl);
    ctrl.addStatusListener((st) {
      if (st == AnimationStatus.completed) {
        ctrl.dispose();
        if (mounted) {
          setState(() => _active.remove(entry));
        }
      }
    });
    setState(() => _active.add(entry));
    ctrl.forward();
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final e in _active) {
      e.controller.dispose();
    }
    _active.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (w <= 0 || _active.isEmpty) return const SizedBox.shrink();
        return ClipRect(
          child: Stack(
            children: [
              for (final e in _active)
                AnimatedBuilder(
                  animation: e.controller,
                  builder: (context, child) {
                    // 从右侧屏幕外滑到左侧完全滑出
                    final estTextW =
                        (e.item.text.length + e.item.sender.length + 3) * 14.0 +
                            36.0;
                    final x = w - (w + estTextW) * e.controller.value;
                    return Positioned(
                      left: x,
                      top: widget.topInset + e.lane * _laneHeight,
                      child: child!,
                    );
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.44),
                      borderRadius: BorderRadius.circular(999),
                      border: e.item.fromMe
                          ? Border.all(
                              color: widget.accent.withValues(alpha: 0.8),
                              width: 1,
                            )
                          : null,
                    ),
                    child: RichText(
                      maxLines: 1,
                      text: TextSpan(
                        children: [
                          if (e.item.sender.isNotEmpty)
                            TextSpan(
                              text: '${e.item.sender}：',
                              style: t(
                                13,
                                w: FontWeight.w700,
                                color: e.item.fromMe
                                    ? widget.accent
                                    : const Color(0xFF7DD3FC),
                              ),
                            ),
                          TextSpan(
                            text: e.item.text,
                            style: t(
                              13.5,
                              w: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 立即抢占手势竞技场的单指识别器：在远控模式下阻止外层 ListView 抢走纵向滑动手势。
class _RemoteControlGestureRecognizer extends OneSequenceGestureRecognizer {
  void Function(PointerDownEvent event)? onDown;
  void Function(PointerMoveEvent event)? onMove;
  void Function(PointerUpEvent event)? onUp;
  void Function(PointerCancelEvent event)? onCancel;

  int? _activePointer;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown?.call(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      onMove?.call(event);
    } else if (event is PointerUpEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onUp?.call(event);
    } else if (event is PointerCancelEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onCancel?.call(event);
    }
  }

  @override
  String get debugDescription => 'remote_control_pointer';

  @override
  void didStopTrackingLastPointer(int pointer) {
    _activePointer = null;
  }
}

/// 观看端远程操控触控层：
/// - 精确扣除 Contain 黑边 / 还原 Cover 裁切，零偏移映射到共享端物理屏幕；
/// - 28ms 节流实时发送 `d/m/u` 驱动共享端 Android `continueStroke` 实时跟手拖拽；
/// - 本地零延迟渲染发光触控光圈，手指按下/拖动即时可见。
class _RemoteTouchSurface extends StatefulWidget {
  const _RemoteTouchSurface({
    required this.enabled,
    required this.videoWidth,
    required this.videoHeight,
    required this.coverFit,
    required this.accent,
    required this.onPointer,
    required this.child,
  });

  final bool enabled;
  final double videoWidth;
  final double videoHeight;
  final bool coverFit;
  final Color accent;
  final void Function(String action, double nx, double ny) onPointer;
  final Widget child;

  @override
  State<_RemoteTouchSurface> createState() => _RemoteTouchSurfaceState();
}

class _RemoteTouchSurfaceState extends State<_RemoteTouchSurface> {
  static const int _moveThrottleMs = 28;

  bool _dragging = false;
  int _lastMoveSentMs = 0;
  Offset? _cursorLocal;
  bool _cursorPressed = false;
  Timer? _fadeTimer;

  @override
  void didUpdateWidget(covariant _RemoteTouchSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _dragging) {
      _dragging = false;
      _cursorPressed = false;
      widget.onPointer('c', 0, 0);
    }
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    super.dispose();
  }

  void _handleDown(PointerDownEvent e, Size boxSize) {
    final mapped = VoiceService.mapRemoteVideoPoint(
      localX: e.localPosition.dx,
      localY: e.localPosition.dy,
      boxW: boxSize.width,
      boxH: boxSize.height,
      videoW: widget.videoWidth,
      videoH: widget.videoHeight,
      coverFit: widget.coverFit,
      allowOutside: false,
    );
    if (mapped == null) return;
    _fadeTimer?.cancel();
    _dragging = true;
    _lastMoveSentMs = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      _cursorLocal = e.localPosition;
      _cursorPressed = true;
    });
    widget.onPointer('d', mapped.x, mapped.y);
  }

  void _handleMove(PointerMoveEvent e, Size boxSize) {
    if (!_dragging) return;
    final mapped = VoiceService.mapRemoteVideoPoint(
      localX: e.localPosition.dx,
      localY: e.localPosition.dy,
      boxW: boxSize.width,
      boxH: boxSize.height,
      videoW: widget.videoWidth,
      videoH: widget.videoHeight,
      coverFit: widget.coverFit,
      allowOutside: true,
    );
    if (mapped == null) return;
    setState(() {
      _cursorLocal = e.localPosition;
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastMoveSentMs >= _moveThrottleMs) {
      _lastMoveSentMs = now;
      widget.onPointer('m', mapped.x, mapped.y);
    }
  }

  void _handleUp(PointerUpEvent e, Size boxSize) {
    if (!_dragging) return;
    _dragging = false;
    final mapped = VoiceService.mapRemoteVideoPoint(
      localX: e.localPosition.dx,
      localY: e.localPosition.dy,
      boxW: boxSize.width,
      boxH: boxSize.height,
      videoW: widget.videoWidth,
      videoH: widget.videoHeight,
      coverFit: widget.coverFit,
      allowOutside: true,
    );
    if (mapped != null) {
      widget.onPointer('u', mapped.x, mapped.y);
    } else {
      widget.onPointer('c', 0, 0);
    }
    setState(() {
      _cursorLocal = e.localPosition;
      _cursorPressed = false;
    });
    _fadeTimer?.cancel();
    _fadeTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted && !_cursorPressed) {
        setState(() => _cursorLocal = null);
      }
    });
  }

  void _handleCancel(PointerCancelEvent e) {
    if (!_dragging) return;
    _dragging = false;
    widget.onPointer('c', 0, 0);
    setState(() {
      _cursorPressed = false;
      _cursorLocal = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _RemoteControlGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    _RemoteControlGestureRecognizer>(
              () => _RemoteControlGestureRecognizer(),
              (instance) {
                instance.onDown = (e) => _handleDown(e, boxSize);
                instance.onMove = (e) => _handleMove(e, boxSize);
                instance.onUp = (e) => _handleUp(e, boxSize);
                instance.onCancel = _handleCancel;
              },
            ),
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (_cursorLocal != null)
                Positioned(
                  left: _cursorLocal!.dx - 16,
                  top: _cursorLocal!.dy - 16,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 150),
                      opacity: _cursorPressed ? 1.0 : 0.0,
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.accent.withValues(alpha: 0.25),
                          border: Border.all(
                            color: widget.accent,
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: widget.accent.withValues(alpha: 0.45),
                              blurRadius: 10,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 远程操控快捷导航与远程打字条（支持普通卡片态 & 全屏半透明浮层态）
class _RemoteNavBar extends StatelessWidget {
  const _RemoteNavBar({
    required this.accent,
    required this.darkOverlay,
    required this.onKey,
    required this.onOpenKeyboard,
    required this.onExit,
  });

  final Color accent;
  final bool darkOverlay;
  final ValueChanged<String> onKey;
  final VoidCallback onOpenKeyboard;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final bg = darkOverlay ? Colors.black.withValues(alpha: 0.72) : P.surface;
    final fg = darkOverlay ? Colors.white : P.ink;
    final items = [
      (Icons.arrow_back_ios_new_rounded, '返回', () => onKey('back'), false),
      (Icons.circle_outlined, '主页', () => onKey('home'), false),
      (Icons.crop_square_rounded, '任务', () => onKey('recents'), false),
      (Icons.keyboard_rounded, '打字', onOpenKeyboard, true),
      (Icons.volume_down_rounded, '音量-', () => onKey('vol_down'), false),
      (Icons.volume_up_rounded, '音量+', () => onKey('vol_up'), false),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: darkOverlay
              ? Colors.white.withValues(alpha: 0.16)
              : accent.withValues(alpha: 0.28),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          for (final item in items)
            Expanded(
              child: InkWell(
                onTap: item.$3,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.$1,
                        size: 18,
                        color: item.$4 ? accent : fg,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.$2,
                        style: t(
                          10.5,
                          w: item.$4 ? FontWeight.w700 : FontWeight.w500,
                          color: item.$4 ? accent : fg.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (!darkOverlay)
            Expanded(
              child: InkWell(
                onTap: onExit,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.close_rounded, size: 18, color: P.danger),
                      const SizedBox(height: 2),
                      Text(
                        '退出',
                        style: t(10.5, w: FontWeight.w600, color: P.danger),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingIconBox extends StatelessWidget {
  const _SettingIconBox({
    required this.icon,
    required this.active,
    required this.accent,
  });

  final IconData icon;
  final bool active;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: active ? accent.withValues(alpha: 0.14) : P.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 19, color: active ? accent : P.ink3),
    );
  }
}

class _ViewerToolButton extends StatelessWidget {
  const _ViewerToolButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
    this.active = false,
    this.dimmed = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;
  final bool active;
  final bool dimmed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color fg;
    if (danger) {
      fg = P.danger;
    } else if (active) {
      fg = accent;
    } else if (dimmed) {
      fg = P.ink3;
    } else {
      fg = P.ink;
    }
    return Material(
      color: active ? accent.withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t(
                  11,
                  w: active ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStatusTag extends StatelessWidget {
  const _MiniStatusTag({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: t(11, w: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }
}

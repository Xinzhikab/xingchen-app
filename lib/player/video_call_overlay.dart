import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_theme_color.dart';
import '../theme.dart';
import '../voice.dart';
import '../widgets.dart';
import '../screens/screen_share.dart';

String _activeIncomingVideoPromptId = '';

/// Couple rooms keep this entry visible. Other rooms place it in their chat bar.
class VoiceCallEntry extends StatelessWidget {
  const VoiceCallEntry({
    super.key,
    required this.isCoupleRoom,
    this.inChat = false,
    this.partnerUsername = '',
  });

  final bool isCoupleRoom;
  final bool inChat;
  final String partnerUsername;

  @override
  Widget build(BuildContext context) {
    if (!isCoupleRoom && !inChat) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: VoiceService.I,
      builder: (context, _) => AppGlassButton(
        icon: Icons.call_rounded,
        label: VoiceService.I.active ? '通话中' : '音视频',
        onTap: () => showVideoCallControlSheet(context,
            partnerUsername: partnerUsername),
      ),
    );
  }
}

/// 监听到对方发起前置摄像头视频请求时弹出隐私确认弹窗（同一条请求只弹一次）。
void maybeShowIncomingVideoCallDialog(BuildContext context) {
  final v = VoiceService.I;
  final id = v.incomingVideoPromptId;
  if (id == null || id.isEmpty || id == _activeIncomingVideoPromptId) return;
  _activeIncomingVideoPromptId = id;
  final caller = v.incomingVideoPromptName.isEmpty
      ? '对方'
      : v.incomingVideoPromptName;

  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (!context.mounted || v.incomingVideoPromptId != id) {
      if (_activeIncomingVideoPromptId == id) {
        _activeIncomingVideoPromptId = '';
      }
      return;
    }
    final accent = AppThemeColor.primary;
    String? choice;
    try {
      choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: D.card2,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.videocam_rounded, size: 20, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '前置视频通话邀请',
                  style: t(16.5, w: FontWeight.w800, color: D.text),
                ),
              ),
            ],
          ),
          content: Text(
            v.localVideoEnabled
                ? '$caller 邀请你视频通话。\n\n你当前已开启摄像头，接听后双方将立刻互通画面。'
                : '$caller 想邀请你打开前置摄像头，边看片边面对面聊天。\n\n仅在你点击确认后才会开启相机。',
            style: t(13, color: D.text2, height: 1.5),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'decline'),
              child: Text('暂不开启', style: t(13, color: D.text3)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'audio'),
              child: Text('仅语音',
                  style: t(13, w: FontWeight.w600, color: D.text2)),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'video'),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: D.onAccent,
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.videocam_rounded, size: 17),
              label: Text(v.localVideoEnabled ? '接听视频' : '开启前置'),
            ),
          ],
        ),
      );
    } finally {
      if (_activeIncomingVideoPromptId == id) {
        _activeIncomingVideoPromptId = '';
      }
    }
    if (v.incomingVideoPromptId != id) return;
    if (choice == 'video') {
      await v.respondIncomingVideo(acceptVideo: true);
    } else if (choice == 'audio') {
      await v.respondIncomingVideo(acceptVideo: false, acceptAudioOnly: true);
    } else {
      await v.respondIncomingVideo(acceptVideo: false);
    }
  });
}

/// 点「视频」胶囊或管理视频通话时弹出的快捷控制抽屉
Future<void> showVideoCallControlSheet(
  BuildContext context, {
  required String partnerUsername,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => AnimatedBuilder(
      animation: VoiceService.I,
      builder: (ctx2, _) {
        final v = VoiceService.I;
        final accent = AppThemeColor.primary;
        return Container(
          decoration: BoxDecoration(
            color: D.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: D.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Icon(
                      Icons.videocam_rounded,
                      size: 20,
                      color: v.hasAnyVideo ? D.green : accent,
                    ),
                    const SizedBox(width: 8),
                    Text('语音、视频与共享',
                        style: t(16, w: FontWeight.w800, color: D.text)),
                    const Spacer(),
                    Text(
                      v.remoteVideoEnabled
                          ? '对方画面已开启'
                          : (v.localVideoEnabled
                              ? '己方前置已开启'
                              : (v.videoInviteOutgoing ? '等待对方确认…' : '未开启')),
                      style: t(12, color: D.text3),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.call_rounded, color: D.text2),
                  title: Text(v.active ? '语音已连接' : '加入房间语音',
                      style: t(14, color: D.text)),
                  onTap: v.busy || v.active ? null : () => v.join(),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.screen_share_rounded, color: D.text2),
                  title: Text('一起看屏幕', style: t(14, color: D.text)),
                  onTap: () {
                    Navigator.pop(ctx2);
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const ScreenShareScreen(),
                    ));
                  },
                ),
                Text('原始画面 · 美颜关闭', style: t(12, color: D.text3)),
                if (v.lastMessage.isNotEmpty)
                  Text(v.lastMessage, style: t(12, color: D.text3)),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    v.localVideoEnabled
                        ? Icons.videocam_rounded
                        : Icons.videocam_off_outlined,
                    color: v.localVideoEnabled ? D.green : D.text2,
                  ),
                  title: Text('我的前置摄像头',
                      style: t(14, w: FontWeight.w600, color: D.text)),
                  subtitle: Text(
                    v.localVideoEnabled ? '点击关闭画面（保留语音）' : '打开后可在小窗右下角看到自己',
                    style: t(12, color: D.text3),
                  ),
                  trailing: AppSwitch(
                    value: v.localVideoEnabled,
                    onChanged: (next) async {
                      final ok = await v.setLocalVideo(next);
                      if (next &&
                          ok &&
                          !v.active &&
                          v.peers.isEmpty &&
                          !v.videoInviteOutgoing &&
                          partnerUsername.isNotEmpty) {
                        await v.requestVideoCall(
                            partnerUsername: partnerUsername);
                      }
                      if (ctx2.mounted && v.lastMessage.isNotEmpty) {
                        showToast(
                          ctx2,
                          !next ? '已关闭己方摄像头' : v.lastMessage,
                        );
                      }
                    },
                  ),
                ),
                if (v.localVideoEnabled)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.cameraswitch_outlined, color: D.text2),
                    title: Text('切换前后摄像头',
                        style: t(14, w: FontWeight.w600, color: D.text)),
                    subtitle: Text(
                      v.cameraFront ? '当前：前置镜头' : '当前：后置镜头',
                      style: t(12, color: D.text3),
                    ),
                    onTap: () => v.switchCamera(),
                  ),
                if (!v.remoteVideoEnabled)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: FilledButton.icon(
                      onPressed: v.videoInviteOutgoing
                          ? null
                          : () async {
                              Navigator.pop(ctx2);
                              await v.requestVideoCall(
                                  partnerUsername: partnerUsername);
                              if (context.mounted && v.lastMessage.isNotEmpty) {
                                showToast(context, v.lastMessage);
                              }
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: D.onAccent,
                        minimumSize: const Size.fromHeight(44),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.video_call_rounded, size: 19),
                      label: Text(
                        v.videoInviteOutgoing
                            ? '等待对方同意开启前置…'
                            : '再次邀请对方开启前置视频',
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          Navigator.pop(ctx2);
                          await v.stopVideoCall(alsoLeaveVoice: false);
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: D.text2,
                          side: BorderSide(color: D.line),
                          minimumSize: const Size.fromHeight(42),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('仅关视频'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          Navigator.pop(ctx2);
                          await v.stopVideoCall(alsoLeaveVoice: true);
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: P.danger,
                          side: BorderSide(
                              color: P.danger.withValues(alpha: 0.45)),
                          minimumSize: const Size.fromHeight(42),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('挂断通话'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// 竖屏播放页的可拖拽双人前置视频悬浮小窗：
/// - 2:3 竖屏比例（92×138dp / 点击放大为 126×189dp）
/// - 主画面显示对方前置镜头，右下角叠小缩略预览自己，点小窗角标可互换主辅
/// - 松手自动带阻尼弹簧吸附左/右安全边距
class VideoCallOverlay extends StatefulWidget {
  const VideoCallOverlay({
    super.key,
    required this.initialTop,
    required this.partnerLabel,
    this.landscape = false,
  });

  final double initialTop;
  final String partnerLabel;
  final bool landscape;

  @override
  State<VideoCallOverlay> createState() => _VideoCallOverlayState();
}

class _VideoCallOverlayState extends State<VideoCallOverlay> {
  static const double _margin = 12.0;

  double? _left;
  double? _top;
  bool _dockRight = true;
  bool _dragging = false;
  bool _expanded = false;
  bool _swapSelfMain = false;
  bool _controlsShown = false;
  Timer? _hideTimer;

  double get _w => widget.landscape
      ? (_expanded ? 192.0 : 144.0)
      : (_expanded ? 124.0 : 88.0);
  double get _h => widget.landscape
      ? (_expanded ? 120.0 : 90.0)
      : (_expanded ? 186.0 : 132.0);

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _toggleControls() {
    setState(() => _controlsShown = !_controlsShown);
    _hideTimer?.cancel();
    if (_controlsShown) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _controlsShown = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: VoiceService.I,
      builder: (context, _) {
        final v = VoiceService.I;
        if (!v.hasAnyVideo && !v.videoInviteOutgoing) {
          return const SizedBox.shrink();
        }
        final screen = MediaQuery.sizeOf(context);
        final pad = MediaQuery.paddingOf(context);
        final minTop = pad.top + 8.0;
        final bottomReserve = widget.landscape ? 52.0 : 76.0;
        final maxTop =
            math.max(minTop, screen.height - pad.bottom - _h - bottomReserve);
        final minLeft = _margin;
        final maxLeft = math.max(minLeft, screen.width - _w - _margin);

        final curLeft =
            (_left ?? (_dockRight ? maxLeft : minLeft)).clamp(minLeft, maxLeft);
        final curTop =
            (_top ?? widget.initialTop).clamp(minTop, maxTop);
        final isRightSide =
            _left != null ? (curLeft + _w / 2 >= screen.width / 2) : _dockRight;
        final showBarAbove = curTop + _h + 46 > screen.height - pad.bottom;

        final showSelfMain = _swapSelfMain || !v.remoteVideoEnabled;
        final mainRenderer = showSelfMain ? v.localRenderer : v.remoteRenderer;
        final miniRenderer = showSelfMain ? v.remoteRenderer : v.localRenderer;
        final mainActive =
            showSelfMain ? v.localVideoEnabled : v.remoteVideoEnabled;
        final miniActive =
            showSelfMain ? v.remoteVideoEnabled : v.localVideoEnabled;

        final accent = AppThemeColor.primary;
        return SizedBox.expand(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedPositioned(
                duration: _dragging
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
                curve: Curves.easeOutBack,
                left: curLeft,
                top: curTop,
                child: GestureDetector(
                  onTap: _toggleControls,
                  onPanStart: (_) {
                    _hideTimer?.cancel();
                    setState(() {
                      _dragging = true;
                      _controlsShown = false;
                      _left = curLeft;
                      _top = curTop;
                    });
                  },
                  onPanUpdate: (d) {
                    setState(() {
                      _left = ((_left ?? curLeft) + d.delta.dx)
                          .clamp(minLeft, maxLeft);
                      _top = ((_top ?? curTop) + d.delta.dy)
                          .clamp(minTop, maxTop);
                    });
                  },
                  onPanEnd: (_) {
                    final center = (_left ?? curLeft) + _w / 2;
                    setState(() {
                      _dragging = false;
                      _dockRight = center >= screen.width / 2;
                      _left = null;
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    width: _w,
                    height: _h,
                    decoration: ShapeDecoration(
                      color: const Color(0xEE141418),
                      shape: P.squircle(P.rCard, side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.18), width: 0.9)),
                      shadows: P.cardShadowsE1,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (mainActive)
                          RTCVideoView(
                            mainRenderer,
                            mirror: showSelfMain && v.cameraFront,
                            objectFit:
                                RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                          )
                        else
                          Container(
                            color: const Color(0xFF1A1922),
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                LoadingDot(color: accent, size: 18),
                                const SizedBox(height: 8),
                                Text(
                                  v.videoInviteOutgoing
                                      ? '等待确认…'
                                      : '等待对方开镜',
                                  textAlign: TextAlign.center,
                                  style:
                                      t(10.5, w: FontWeight.w600, color: D.text2),
                                ),
                              ],
                            ),
                          ),
                        // 顶部轻角标
                        Positioned(
                          left: 6,
                          top: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.56),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                                width: 0.5,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: v.remoteVideoEnabled
                                        ? D.green
                                        : (v.videoInviteOutgoing
                                            ? accent
                                            : D.text3),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  showSelfMain ? '我' : widget.partnerLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t(9.5,
                                      w: FontWeight.w700, color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (v.localVideoEnabled && !v.remoteVideoEnabled)
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.58),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                v.videoInviteOutgoing
                                    ? '等待确认'
                                    : (v.active ? '对方未开镜' : '未在通话'),
                                style: t(8.5,
                                    w: FontWeight.w600, color: Colors.white70),
                              ),
                            ),
                          ),
                        // 右下角辅助画中画（可点按互换主副画面）
                        if (miniActive)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: GestureDetector(
                              onTap: () =>
                                  setState(() => _swapSelfMain = !_swapSelfMain),
                              child: Container(
                                width: widget.landscape
                                    ? (_expanded ? 52 : 38)
                                    : (_expanded ? 38 : 26),
                                height: widget.landscape
                                    ? (_expanded ? 34 : 26)
                                    : (_expanded ? 54 : 38),
                                decoration: ShapeDecoration(
                                  color: Colors.black,
                                  shape: P.squircle(P.rBlock, side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.5))),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: RTCVideoView(
                                  miniRenderer,
                                  mirror: !showSelfMain && v.cameraFront,
                                  objectFit: RTCVideoViewObjectFit
                                      .RTCVideoViewObjectFitCover,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_controlsShown && !_dragging)
                Positioned(
                  top: showBarAbove
                      ? math.max(minTop, curTop - 42)
                      : curTop + _h + 6,
                  left: isRightSide ? null : _margin,
                  right: isRightSide ? _margin : null,
                  child: AppGlassPill(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    tintColor: Colors.black87,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _miniAction(
                          icon: v.micMuted
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          color: v.micMuted ? P.danger : Colors.white,
                          onTap: () => v.toggleMic(),
                        ),
                        _miniAction(
                          icon: v.localVideoEnabled
                              ? Icons.videocam_rounded
                              : Icons.videocam_off_rounded,
                          color:
                              v.localVideoEnabled ? D.green : Colors.white60,
                          onTap: () => v.setLocalVideo(!v.localVideoEnabled),
                        ),
                        if (v.localVideoEnabled)
                          _miniAction(
                            icon: Icons.cameraswitch_rounded,
                            color: Colors.white,
                            onTap: () => v.switchCamera(),
                          ),
                        _miniAction(
                          icon: _expanded
                              ? Icons.close_fullscreen_rounded
                              : Icons.open_in_full_rounded,
                          color: Colors.white,
                          onTap: () => setState(() => _expanded = !_expanded),
                        ),
                        _miniAction(
                          icon: Icons.call_end_rounded,
                          color: P.danger,
                          onTap: () => v.stopVideoCall(alsoLeaveVoice: true),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _miniAction({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return AppGlassButton(
      icon: icon, iconSize: 16, size: 30,
      foregroundColor: color, tintColor: Colors.black54, onTap: onTap,
    );
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'session.dart';
import 'log.dart';
import 'voice_session_scope.dart';

/// 屏幕共享画质偏好（WebRTC degradationPreference）
enum ScreenShareQualityMode {
  /// 优先保清晰度（适合看文字、逛网店、刷页面）
  resolution,

  /// 清晰度与流畅度均衡
  balanced,

  /// 优先保帧率流畅（适合游戏、快节奏视频）
  framerate,
}

/// 屏幕共享瞬时弹幕（纯 WebRTC DataChannel P2P 实时收发，绝不落盘、绝不归档到聊天或剧集弹幕库）
class ScreenDanmakuItem {
  const ScreenDanmakuItem({
    required this.id,
    required this.sender,
    required this.text,
    required this.fromMe,
    required this.sentAtMs,
  });

  final int id;
  final String sender;
  final String text;
  final bool fromMe;
  final int sentAtMs;
}

/// 单个对端的连接状态
class VoicePeer {
  VoicePeer({
    required this.socketId,
    required this.username,
    required this.name,
    this.connected = false,
    this.muted = false,
  });

  final String socketId;
  final String username;
  final String name;

  /// DTLS 已连通、能听到声音
  bool connected;

  /// 本端是否把他静音
  bool muted;
}

/// 实时语音（只有全麦，两个人用，不做私聊）。
///
/// 服务端协议（server/index.js）：
///   发送  voice-room-join { }        → ack { mode:'room', peers[] }
///   发送  voice-signal { targetSocketId, description|candidate }
///   发送  voice-leave { }            → ack
///   接收  voice-peer-joined { peer }
///   接收  voice-peer-left { socketId, reason }
///   接收  voice-signal { fromSocketId, description|candidate }
///
/// 拓扑：两人之间一条 PeerConnection，音频点对点直连，
/// 服务端只转发信令、不中转音频。
class VoiceService extends ChangeNotifier with WidgetsBindingObserver {
  VoiceService._();
  static final VoiceService I = VoiceService._();

  static final mixedAudioConfiguration = AndroidAudioConfiguration(
    manageAudioFocus: false,
    androidAudioMode: AndroidAudioMode.normal,
    androidAudioStreamType: AndroidAudioStreamType.music,
    androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
    androidAudioAttributesContentType: AndroidAudioAttributesContentType.speech,
    forceHandleAudioRouting: false,
  );

  static ({int edge, int fps, int bitrate}) videoLimits(ScreenShareQualityMode? mode) =>
      switch (mode) {
        null => (edge: 360, fps: 15, bitrate: 480000),
        ScreenShareQualityMode.resolution => (edge: 720, fps: 18, bitrate: 2400000),
        ScreenShareQualityMode.balanced => (edge: 640, fps: 24, bitrate: 1800000),
        ScreenShareQualityMode.framerate => (edge: 480, fps: 30, bitrate: 1400000),
      };

  final VoiceSessionScope _scope = VoiceSessionScope();
  Future<void>? _cleanup;
  Future<bool>? _shareTask;
  Future<dynamic>? _audioStart;
  final Map<String, Timer> _connectTimers = {};

  VoiceSessionIdentity get _identity {
    final session = AppSession.I;
    return (
      server: session.baseUrl,
      account: _str(session.me['username']),
      room: _str(session.roomState['id'] ?? session.roomState['roomId']),
      socketGeneration: session.socketGeneration,
      connected: session.connected,
      generation: session.roomGeneration,
      connectionId: session.socket?.id,
    );
  }

  bool _current(int epoch) =>
      _cleanup == null && _scope.isCurrent(epoch, _identity);

  Future<bool> _prepareMedia() async {
    bind();
    await _cleanup;
    if (!_current(_scope.epoch)) {
      lastMessage = '请先连接并进入房间，再使用音视频';
      notifyListeners();
      return false;
    }
    return true;
  }

  bool _background = false;
  bool _nativeCaptureLimited = false;
  int _cameraGeneration = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _background = true;
      _cameraGeneration++;
      _stopFpsStatsMonitor();
      if (localVideoEnabled) unawaited(setLocalVideo(false));
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      if (remoteScreenSharing) _startFpsStatsMonitor();
    }
  }

  /// 公网 STUN 打洞。没有 TURN，对称 NAT 下会连不上，
  /// 这种情况 UI 如实显示「连接中」而不是假装通了。
  static const _iceServers = <Map<String, dynamic>>[
    {'urls': 'stun:stun.miwifi.com:3478'},
    {'urls': 'stun:stun.qq.com:3478'},
    {'urls': 'stun:stun.cloudflare.com:3478'},
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
  ];

  /// 是否已加入全麦
  bool active = false;

  /// 对端（两个人用，正常最多一个）
  final Map<String, VoicePeer> peers = {};

  /// 本端麦克风是否静音
  bool micMuted = false;

  /// 正在建立连接
  bool busy = false;

  /// 最近一次操作结果
  String lastMessage = '';

  /// 视频通话状态与渲染器（默认前置摄像头，需经对方弹窗同意才开启）
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;
  bool localVideoEnabled = false;
  bool remoteVideoEnabled = false;

  /// 屏幕共享状态（复用同一 WebRTC 连接，通过 DataChannel 区分摄像头与屏幕流）
  static const _screenShareCh = MethodChannel('top.syncwe.sw_app/screen_share');
  static const _sysAudioEventCh =
      EventChannel('top.syncwe.sw_app/screen_audio_stream');
  static const _sysAudioPlayCh = BasicMessageChannel<ByteData?>(
    'top.syncwe.sw_app/screen_audio_play',
    BinaryCodec(),
  );
  bool localScreenSharing = false;
  bool remoteScreenSharing = false;
  bool screenShareBusy = false;
  String remoteScreenSharerName = '';
  bool shareSystemAudio = true;
  bool localSystemAudioActive = false;
  bool remoteSystemAudioActive = false;
  bool remoteSystemAudioMuted = false;
  /// 本端手机内录实时信号状态：'idle' | 'streaming' | 'silent' | 'silenced'
  String systemAudioSignalState = 'idle';
  /// 默认使用兼顾帧率与分辨率的均衡档。
  ScreenShareQualityMode screenQualityMode = ScreenShareQualityMode.balanced;
  /// 方案 A 双独立音量控制：观看方独立调节对方人声与共享视频声音（均走媒体通道，不降蓝牙音质）
  double remoteVoiceGain = 1.0;
  double remoteSysAudioGain = 1.0;
  /// 观看端实时可观测统计（借鉴 Piik Observable Truth：帧率 / 编码器 / 码率 / RTT）
  int remoteVideoFps = 0;
  String remoteVideoCodec = '';
  int remoteVideoKbps = 0;
  int remoteRttMs = 0;
  int _lastRxVideoBytes = 0;
  int _lastRxVideoStatsMs = 0;
  double _lastJbDelaySec = 0.0;
  int _lastJbEmitted = 0;
  int _lastAudioTargetDelayMs = 120;
  int _lastRemoteQualityReqMs = 0;
  Timer? _fpsStatsTimer;
  /// 共享端悬浮窗弹幕提示开关（默认开启，切到其他 App 时浮窗实时显示伴侣弹幕，不归档）
  bool danmakuOverlayEnabled = true;
  /// 远控授权开关（共享端需主动开启且已启无障碍服务，停止共享或断连即自动撤防）
  bool localRemoteControlEnabled = false;
  bool localRemoteServiceReady = false;
  /// 观看端：共享方当前是否已允许远程操控
  bool remoteControlAllowed = false;
  bool _screenShareMethodHandlerBound = false;
  int _screenDanmakuSeq = 0;
  final StreamController<ScreenDanmakuItem> _screenDanmakuCtrl =
      StreamController<ScreenDanmakuItem>.broadcast();
  Stream<ScreenDanmakuItem> get screenDanmakuStream => _screenDanmakuCtrl.stream;
  String _screenTrackId = '';
  int _localShareStartedAt = 0;
  StreamSubscription<dynamic>? _sysAudioSub;
  final Map<String, RTCDataChannel> _audioDcs = {};
  final Map<String, bool> _pendingOffer = {};
  int _remoteSysAudioPkts = 0;
  bool cameraFront = true;
  bool videoInviteOutgoing = false;
  String? incomingVideoPromptId;
  String incomingVideoPromptName = '';
  bool _incomingFromPrivateCall = false;
  String _incomingPrivateCallId = '';
  String _incomingDcPeerSid = '';
  bool _outgoingVideoOnCall = false;
  bool _autoStartVideoWhenConnected = false;
  bool _pendingDcVideoRequest = false;
  bool _replyAudioOnlyOnDcOpen = false;
  String _outgoingCallId = '';
  final Set<String> _cancelledCallIds = {};
  Future<bool>? _videoOpLock;
  int _promptSeq = 0;

  final Map<String, RTCPeerConnection> _pcs = {};
  final Map<String, Future<RTCPeerConnection>> _pcCreating = {};
  final Map<String, Future<void>> _signalQueues = {};
  final Map<String, RTCPeerConnectionState> _pcStates = {};
  final Map<String, Timer> _disconnectTimers = {};
  final Map<String, RTCDataChannel> _dcs = {};
  final Map<String, MediaStream> _remoteStreams = {};
  final Map<String, bool> _makingOffer = {};
  final Map<String, bool> _hasRemoteDesc = {};
  final Map<String, List<RTCIceCandidate>> _pendingCandidates = {};
  Timer? _inviteTimeout;
  MediaStream? _localStream;
  MediaStream? _localVideoStream;
  MediaStream? _remoteVideoStream;
  Object? _boundSocket;
  int _boundSocketGen = -1;
  bool _listeningSession = false;

  bool get hasPeers => peers.isNotEmpty;
  int get connectedCount => peers.values.where((p) => p.connected).length;
  bool get hasAnyVideo => localVideoEnabled || remoteVideoEnabled;
  bool get hasAnyScreenShare => localScreenSharing || remoteScreenSharing;
  bool get localRemoteControlActive =>
      localScreenSharing && localRemoteControlEnabled && localRemoteServiceReady;

  void _setVideoInviteOutgoing(bool value) {
    _inviteTimeout?.cancel();
    _inviteTimeout = null;
    videoInviteOutgoing = value;
    if (value) {
      _inviteTimeout = Timer(const Duration(seconds: 35), () {
        if (!videoInviteOutgoing) return;
        videoInviteOutgoing = false;
        _pendingDcVideoRequest = false;
        _outgoingVideoOnCall = false;
        _autoStartVideoWhenConnected = false;
        lastMessage = '对方暂无响应，请稍后再试';
        if (!active) unawaited(_teardown());
        Log.i('voice', 'outgoing video invite timeout');
        notifyListeners();
      });
    }
  }

  /// 对方重新连上 socket 后会换新 socketId，清理同一用户的旧连接避免僵尸 PeerConnection 残留。
  void _dropPeersByUsername(String username, {String? exceptSid}) {
    if (username.isEmpty) return;
    final stale = peers.entries
        .where((e) => e.key != exceptSid && e.value.username == username)
        .map((e) => e.key)
        .toList();
    for (final sid in stale) {
      Log.i('voice', 'drop stale peer $sid for $username');
      _dropPeer(sid);
    }
  }

  /// 清理已经 Failed / Closed 的僵尸连接，防止后续视频邀请继续往死链发 offer。
  void _pruneDeadPeers() {
    final dead = <String>[];
    for (final sid in peers.keys) {
      final st = _pcStates[sid];
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        dead.add(sid);
      }
    }
    for (final sid in dead) {
      Log.i('voice', 'prune dead peer $sid (${_pcStates[sid]})');
      _dropPeer(sid);
    }
  }

  /// 顶部胶囊文案
  String get statusText {
    if (!active) return '语音';
    if (peers.isEmpty) return '全麦·等待';
    if (connectedCount == 0) return '全麦·连接中';
    return '全麦·已通';
  }

  /// 初始化本端/远端视频渲染器（幂等）
  Future<void> ensureRenderers() async {
    if (_renderersInitialized) return;
    _renderersInitialized = true;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
  }

  // ============================================================
  //  绑定 socket（登录后 / 每次重建 socket 时自动重新绑定）
  // ============================================================
  void bind() {
    _bindScreenShareNativeCallbacks();
    if (!_listeningSession) {
      _listeningSession = true;
      WidgetsBinding.instance.addObserver(this);
      AppSession.I.addListener(bind);
    }
    if (_scope.update(_identity)) unawaited(_teardown());
    final s = AppSession.I.socket;
    final gen = AppSession.I.socketGeneration;
    if (s == null) return;

    if (identical(s, _boundSocket) && _boundSocketGen == gen) {
      return;
    }
    _boundSocket = s;
    _boundSocketGen = gen;

    // 先清旧监听再重挂，防止同实例复用或重复 bind 造成监听丢失/重复触发
    s.off('voice-peer-joined');
    s.off('voice-peer-left');
    s.off('voice-signal');
    s.off('voice-call-incoming');
    s.off('voice-call-resolved');

    s.on('voice-peer-joined', (d) {
      if (!identical(s, AppSession.I.socket) || !_current(_scope.epoch)) return;
      final message = AppSession.I.decodeRoomEvent(s, d);
      if (message == null) return;
      if (!active) return;
      final peer = _map(_map(message)['peer']);
      final sid = _str(peer['socketId']);
      if (sid.isEmpty) return;
      final uname = _str(peer['username']);
      Log.i('voice', 'peer-joined $uname ($sid)');
      _dropPeersByUsername(uname, exceptSid: sid);
      peers[sid] = VoicePeer(
        socketId: sid,
        username: uname,
        name: _displayName(peer),
      );
      notifyListeners();
    });

    s.on('voice-peer-left', (d) {
      if (!identical(s, AppSession.I.socket) || !_current(_scope.epoch)) return;
      final message = AppSession.I.decodeRoomEvent(s, d);
      if (message == null) return;
      final sid = _str(_map(message)['socketId']);
      if (sid.isEmpty) return;
      Log.i('voice', 'peer-left $sid');
      _dropPeer(sid);
    });

    s.on('voice-signal', (d) {
      if (!identical(s, AppSession.I.socket) || !_current(_scope.epoch)) return;
      final message = AppSession.I.decodeRoomEvent(s, d);
      if (message == null) return;
      final m = _map(message);
      final from = _str(m['fromSocketId']);
      if (from.isEmpty || !active || !peers.containsKey(from)) return;
      _onSignal(from, m);
    });

    s.on('voice-call-incoming', (d) {
      if (!identical(s, AppSession.I.socket) || !_current(_scope.epoch)) return;
      final message = AppSession.I.decodeRoomEvent(s, d);
      if (message == null) return;
      final m = message;
      final callId = _str(m['id']);
      if (callId.isEmpty) return;
      final caller = _str(m['callerName']).ifEmpty(_str(m['callerUsername']));
      Log.i('voice', 'incoming call $callId from=$caller');
      _incomingFromPrivateCall = true;
      _incomingPrivateCallId = callId;
      _incomingDcPeerSid = '';
      incomingVideoPromptName = caller.isEmpty ? '对方' : caller;
      incomingVideoPromptId = 'call_$callId';
      notifyListeners();
    });

    s.on('voice-call-resolved', (d) {
      if (!identical(s, AppSession.I.socket) || !_current(_scope.epoch)) return;
      final message = AppSession.I.decodeRoomEvent(s, d);
      if (message == null) return;
      final m = message;
      final callId = _str(m['callId']);
      final epoch = _scope.epoch;
      final accepted = m['accepted'] == true;
      if (_outgoingCallId == callId) _outgoingCallId = '';
      final wantVideo = _outgoingVideoOnCall || _autoStartVideoWhenConnected;
      _outgoingVideoOnCall = false;
      if (!accepted) {
        _cancelledCallIds.remove(callId);
        _setVideoInviteOutgoing(false);
        _pendingDcVideoRequest = false;
        _autoStartVideoWhenConnected = false;
        lastMessage = _str(m['message']).ifEmpty('对方暂未接听视频通话');
        if (!active) unawaited(_teardown());
        Log.i('voice', 'call-resolved rejected: $lastMessage');
        notifyListeners();
        return;
      }
      if (callId.isNotEmpty && _cancelledCallIds.remove(callId)) {
        Log.i('voice', 'ignore resolved cancelled call $callId');
        unawaited(leave());
        return;
      }
      final peer = _map(m['peer']);
      final sid = _str(peer['socketId']);
      final uname = _str(peer['username']);
      final initiator = m['initiator'] == true;
      if (sid.isEmpty) return;
      _dropPeersByUsername(uname, exceptSid: sid);
      active = true;
      peers[sid] = VoicePeer(
        socketId: sid,
        username: uname,
        name: _displayName(peer),
      );
      lastMessage = _str(m['message']).ifEmpty('已接通');
      Log.i(
        'voice',
        'call-resolved accepted sid=$sid initiator=$initiator wantVideo=$wantVideo localVideo=$localVideoEnabled',
      );
      if (initiator) {
        unawaited(() async {
          if (!await _ensureLocalStream() || !_current(epoch)) return;
          if (wantVideo && !localVideoEnabled) {
            _autoStartVideoWhenConnected = false;
            await setLocalVideo(true, renegotiate: false);
          }
          _setVideoInviteOutgoing(false);
          if (!peers.containsKey(sid)) {
            Log.i('voice', 'skip offer to $sid (peer already left)');
            return;
          }
          await _callPeer(sid, withDataChannel: true);
        }());
      } else {
        unawaited(() async {
          if (!await _ensureLocalStream() || !_current(epoch)) return;
          if (_autoStartVideoWhenConnected && !localVideoEnabled) {
            _autoStartVideoWhenConnected = false;
            await setLocalVideo(true, renegotiate: _pcs.containsKey(sid));
          } else {
            _autoStartVideoWhenConnected = false;
          }
        }());
      }
      notifyListeners();
    });

    Log.i('voice', 'bound gen=$gen');
  }

  // ============================================================
  //  加入 / 退出
  // ============================================================
  Future<void> join() async {
    if (!await _prepareMedia() || busy || active) return;
    final epoch = _scope.epoch;
    busy = true;
    lastMessage = '';
    notifyListeners();
    try {
      final ok = await _ensureLocalStream();
      if (!_current(epoch)) return;
      if (!ok) {
        lastMessage = '没有麦克风权限，无法加入语音';
        return;
      }
      try {
        await _routeCallAudio();
      } catch (e) {
        Log.i('voice', 'speakerphone failed: $e');
      }
      final resp = await _ack('voice-room-join', {});
      if (!_current(epoch)) return;
      if (resp['success'] != true) {
        lastMessage = _str(resp['error']).ifEmpty(
            _str(resp['message']).ifEmpty('加入语音失败'));
        await _teardown();
        return;
      }
      active = true;
      peers.clear();
      for (final p in _list(resp['peers'])) {
        final sid = _str(p['socketId']);
        if (sid.isEmpty) continue;
        peers[sid] = VoicePeer(
          socketId: sid,
          username: _str(p['username']),
          name: _displayName(p),
        );
      }
      lastMessage = peers.isEmpty ? '已加入语音，等对方加入' : '已加入语音';
      Log.i('voice', 'joined, peers=${peers.length}');
      // 我是新加入者 → 由我主动给已在麦上的人发 offer。
      // 统一由后加入方发起，避免双方同时 offer 打架。
      for (final sid in peers.keys.toList()) {
        unawaited(_callPeer(sid, withDataChannel: true));
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> leave() async {
    if (_outgoingCallId.isNotEmpty) {
      _cancelledCallIds.add(_outgoingCallId);
      _outgoingCallId = '';
    }
    final leaving = _ack('voice-leave', {});
    await _teardown();
    unawaited(leaving);
    lastMessage = '已退出语音';
    notifyListeners();
  }

  /// 发起前置摄像头视频通话请求：必须由对方同意弹窗后才开启对方的摄像头。
  Future<bool> requestVideoCall({String partnerUsername = ''}) async {
    if (!await _prepareMedia()) return false;
    final epoch = _scope.epoch;
    _pruneDeadPeers();
    if (videoInviteOutgoing) {
      lastMessage = '已向对方发出视频请求，等待确认中…';
      notifyListeners();
      return true;
    }

    // 情况 1：双方已在同一个语音房间内，直接走 WebRTC DataChannel 发请求
    if (active && peers.isNotEmpty) {
      _setVideoInviteOutgoing(true);
      _pendingDcVideoRequest = true;
      notifyListeners();
      var sent = false;
      for (final sid in peers.keys.toList()) {
        final dc = _dcs[sid];
        if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
          _sendDcVideoRequest(sid);
          sent = true;
        }
      }
      if (!sent) {
        // 若连接还没创建或 DataChannel 尚未打开，则补建并重协商一次
        for (final sid in peers.keys.toList()) {
          unawaited(_callPeer(sid, withDataChannel: true));
        }
      }
      lastMessage = '已向对方发起视频通话请求，等待对方确认';
      notifyListeners();
      return true;
    }

    // 情况 2：还没建起 P2P，先确保麦克风并借助服务端 voice-call 发起接听邀请
    final micOk = await _ensureLocalStream();
    if (!_current(epoch)) return false;
    if (!micOk) {
      lastMessage = '需要麦克风权限才能发起通话';
      notifyListeners();
      return false;
    }
    try {
      await _routeCallAudio();
    } catch (_) {}

    if (!_current(epoch)) return false;
    final target = partnerUsername.trim();
    Log.i(
      'voice',
      'requestVideoCall target="$target" active=$active peers=${peers.length} localVideo=$localVideoEnabled',
    );
    if (target.isNotEmpty) {
      _outgoingVideoOnCall = true;
      final resp = await _ack('voice-call', {'username': target});
      if (!_current(epoch)) return false;
      Log.i(
        'voice',
        'voice-call resp=${resp['success']} callId=${resp['callId']} err=${resp['error'] ?? resp['message']}',
      );
      if (resp['success'] == true) {
        _outgoingCallId = _str(resp['callId']);
        _setVideoInviteOutgoing(true);
        lastMessage = '已呼叫对方开启前置视频，等待接听…';
        notifyListeners();
        return true;
      }
      _outgoingVideoOnCall = false;
      final err = _str(resp['error']).ifEmpty(_str(resp['message']));
      if (!active) await _teardown();
      lastMessage = err.ifEmpty('发起视频邀请失败');
      notifyListeners();
      return false;
    }

    // 兜底：加入全麦并挂上等待请求的标志
    _setVideoInviteOutgoing(true);
    _pendingDcVideoRequest = true;
    notifyListeners();
    await join();
    if (!active) {
      _setVideoInviteOutgoing(false);
      _pendingDcVideoRequest = false;
      notifyListeners();
    }
    return active;
  }

  /// 对方同意或拒绝视频通话请求
  Future<void> respondIncomingVideo({
    required bool acceptVideo,
    bool acceptAudioOnly = false,
  }) async {
    final epoch = _scope.epoch;
    final promptId = incomingVideoPromptId;
    if (promptId == null) return;
    final fromPrivateCall = _incomingFromPrivateCall;
    final callId = _incomingPrivateCallId;
    final dcSid = _incomingDcPeerSid;

    incomingVideoPromptId = null;
    incomingVideoPromptName = '';
    _incomingFromPrivateCall = false;
    _incomingPrivateCallId = '';
    _incomingDcPeerSid = '';
    notifyListeners();

    if (fromPrivateCall) {
      final acceptCall = acceptVideo || acceptAudioOnly;
      _replyAudioOnlyOnDcOpen = false;
      if (acceptCall) {
        final micOk = await _ensureLocalStream();
        if (!_current(epoch)) return;
        if (!micOk) {
          await _ack('voice-call-response', {'callId': callId, 'accepted': false});
          lastMessage = '没有麦克风权限，无法接听';
          notifyListeners();
          return;
        }
        try {
          await _routeCallAudio();
        } catch (_) {}
        if (acceptVideo) {
          // 必须在回传 accepted=true 之前打开前置摄像头，否则对端 offer 先到、
          // 本端 answer 先发出时还没有视频轨，导致双方黑屏/单向无画面。
          final camOk = await setLocalVideo(true, renegotiate: false);
          if (!_current(epoch)) return;
          _autoStartVideoWhenConnected = false;
          if (!camOk) {
            _replyAudioOnlyOnDcOpen = true;
            lastMessage = '打开摄像头失败，将仅语音接听';
          }
        } else {
          _autoStartVideoWhenConnected = false;
          _replyAudioOnlyOnDcOpen = acceptAudioOnly;
        }
      }
      if (!_current(epoch)) return;
      final resp = await _ack('voice-call-response', {
        'callId': callId,
        'accepted': acceptCall,
      });
      if (!_current(epoch)) return;
      if (acceptCall && resp['success'] != true) {
        if (!active) await _teardown();
        _autoStartVideoWhenConnected = false;
        _replyAudioOnlyOnDcOpen = false;
        lastMessage =
            _str(resp['error']).ifEmpty(_str(resp['message']).ifEmpty('接听失败'));
        if (localVideoEnabled && !active) {
          await setLocalVideo(false, renegotiate: false);
        }
        notifyListeners();
      }
      return;
    }

    if (dcSid.isNotEmpty) {
      if (acceptVideo) {
        final ok = await setLocalVideo(true);
        if (!_current(epoch)) return;
        _sendDcJson(dcSid, {
          'type': 'video-response',
          'accepted': ok,
          'reason': ok ? '' : '没有摄像头权限',
        });
      } else {
        _sendDcJson(dcSid, {
          'type': 'video-response',
          'accepted': false,
          'audioOnly': acceptAudioOnly,
        });
      }
    }
  }

  /// 开启 / 关闭本端前置摄像头，并通知对端/重协商视频轨（串行加锁防止并发开关冲突）
  Future<bool> setLocalVideo(bool enabled, {bool renegotiate = true}) async {
    if (enabled && !await _prepareMedia()) return false;
    final epoch = _scope.epoch;
    final prev = _videoOpLock;
    final completer = Completer<bool>();
    _videoOpLock = completer.future;
    try {
      if (prev != null) {
        await prev.catchError((_) => false);
      }
      if (!_current(epoch)) {
        completer.complete(false);
        return false;
      }
      final ok = await _setLocalVideoImpl(enabled, renegotiate: renegotiate);
      if (!completer.isCompleted) completer.complete(ok);
      return ok;
    } catch (e) {
      if (!completer.isCompleted) completer.complete(false);
      rethrow;
    } finally {
      if (identical(_videoOpLock, completer.future)) {
        _videoOpLock = null;
      }
    }
  }

  Future<bool> _setLocalVideoImpl(bool enabled, {bool renegotiate = true}) async {
    final epoch = _scope.epoch;
    final generation = _cameraGeneration;
    if (enabled && _background) return false;
    await ensureRenderers();
    if (!_current(epoch)) return false;
    if (!enabled) {
      for (final entry in _pcs.entries) {
        try {
          final senders = await entry.value.getSenders();
          for (final sender in senders) {
            if (sender.track?.kind == 'video') {
              await entry.value.removeTrack(sender);
            }
          }
        } catch (e) {
          Log.i('voice', 'remove video sender err: $e');
        }
        _sendDcJson(entry.key, {'type': 'video-state', 'enabled': false});
      }
      await _disposeLocalVideoStream();
      localVideoEnabled = false;
      notifyListeners();
      if (renegotiate && _pcs.isNotEmpty) {
        for (final sid in _pcs.keys.toList()) {
          unawaited(_callPeer(sid));
        }
      }
      return true;
    }

    // 若本端摄像头已经打开且轨道完好，直接同步到尚未挂载视频轨的对端即可，避免重复开关相机闪屏
    final curTracks = _localVideoStream?.getVideoTracks() ?? const [];
    if (localVideoEnabled && curTracks.isNotEmpty) {
      final track = curTracks.first;
      for (final entry in _pcs.entries) {
        final pc = entry.value;
        final senders = await pc.getSenders();
        final hasActiveVideo = senders.any((s) => s.track?.kind == 'video');
        if (!hasActiveVideo) {
          await pc.addTrack(track, _localVideoStream!);
          if (renegotiate) unawaited(_callPeer(entry.key));
        }
        await _applyVideoSenderParams(pc);
        _sendDcJson(entry.key, {'type': 'video-state', 'enabled': true});
      }
      notifyListeners();
      return true;
    }

    // 开启前置摄像头（若正在共享屏幕则先停掉屏幕共享）
    if (localScreenSharing) {
      await stopScreenShare(renegotiate: false);
    }
    // 若尚未加入语音，至少先拿麦克风
    if (!await _ensureLocalStream() || !_current(epoch)) return false;
    try {
      await _disposeLocalVideoStream();
      if (!_current(epoch)) return false;
      final stream = await _scope.acquire<MediaStream>(
        live: () => _identity,
        release: _releaseStream,
        create: () => navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': cameraFront ? 'user' : 'environment',
          'width': 640,
          'height': videoLimits(null).edge,
          'frameRate': videoLimits(null).fps,
        },
        }),
      );
      if (stream == null || !_current(epoch)) return false;
      _localVideoStream = stream;
      localRenderer.srcObject = stream;
      final vTracks = stream.getVideoTracks();
      if (vTracks.isEmpty || generation != _cameraGeneration || _background || !_current(epoch)) {
        await _disposeLocalVideoStream(expected: stream);
        return false;
      }
      final track = vTracks.first;
      for (final entry in _pcs.entries) {
        final pc = entry.value;
        final senders = await pc.getSenders();
        RTCRtpSender? existingVideoSender;
        for (final s in senders) {
          if (s.track?.kind == 'video') {
            existingVideoSender = s;
            break;
          }
        }
        if (existingVideoSender != null) {
          await existingVideoSender.replaceTrack(track);
        } else {
          await pc.addTrack(track, stream);
        }
        await _applyVideoSenderParams(pc);
        _sendDcJson(entry.key, {'type': 'video-state', 'enabled': true});
      }
      if (generation != _cameraGeneration || _background || !_current(epoch)) {
        await _disposeLocalVideoStream(expected: stream);
        return false;
      }
      localVideoEnabled = true;
      notifyListeners();
      if (renegotiate && _pcs.isNotEmpty) {
        for (final sid in _pcs.keys.toList()) {
          unawaited(_callPeer(sid));
        }
      }
      Log.i('voice', 'local video enabled (front=$cameraFront)');
      return true;
    } catch (e) {
      if (!_current(epoch)) return false;
      await _disposeLocalVideoStream();
      Log.i('voice', 'open camera failed: $e');
      lastMessage = '打开摄像头失败，请检查相机权限';
      localVideoEnabled = false;
      notifyListeners();
      return false;
    }
  }

  /// 切换前置 / 后置摄像头
  Future<void> switchCamera() async {
    final vTracks = _localVideoStream?.getVideoTracks() ?? const [];
    if (vTracks.isEmpty) return;
    try {
      await Helper.switchCamera(vTracks.first);
      cameraFront = !cameraFront;
      notifyListeners();
    } catch (e) {
      Log.i('voice', 'switchCamera failed: $e');
    }
  }

  /// 关闭视频画面（可选是否一并退出语音）
  Future<void> stopVideoCall({bool alsoLeaveVoice = false}) async {
    _setVideoInviteOutgoing(false);
    _pendingDcVideoRequest = false;
    _outgoingVideoOnCall = false;
    _autoStartVideoWhenConnected = false;
    if (alsoLeaveVoice && _outgoingCallId.isNotEmpty) {
      _cancelledCallIds.add(_outgoingCallId);
      _outgoingCallId = '';
    }
    await setLocalVideo(false, renegotiate: !alsoLeaveVoice);
    remoteVideoEnabled = false;
    remoteRenderer.srcObject = null;
    _remoteVideoStream = null;
    if (alsoLeaveVoice) {
      await leave();
    } else {
      notifyListeners();
    }
  }

  /// 开始屏幕共享（单人独占互斥；Android 14+ 严格遵循「先授权→启前台服务→采集」顺序）
  Future<bool> startScreenShare() async {
    if (!await _prepareMedia() || _shareTask != null) return false;
    final task = _startScreenShareImpl();
    _shareTask = task;
    try { return await task; }
    finally { if (identical(_shareTask, task)) _shareTask = null; }
  }

  Future<bool> _startScreenShareImpl() async {
    if (screenShareBusy) return false;
    final epoch = _scope.epoch;
    if (localScreenSharing) return true;
    if (remoteScreenSharing) {
      final who = remoteScreenSharerName.isEmpty ? '对方' : remoteScreenSharerName;
      lastMessage = '$who 正在共享屏幕，同一时间仅支持一人共享';
      notifyListeners();
      return false;
    }
    if (AppSession.I.roomState.isEmpty) {
      lastMessage = '请先进入房间，再开启屏幕共享';
      notifyListeners();
      return false;
    }

    screenShareBusy = true;
    lastMessage = '正在请求屏幕共享权限…';
    notifyListeners();

    var nativeServiceStarted = false;
    try {
      // 1. 确保已加入房间 P2P 语音/数据通道
      if (!active) {
        await join();
        if (!active) {
          return false;
        }
      }

      // 2. 若摄像头开着，先关摄像头释放视频轨
      if (localVideoEnabled) {
        await setLocalVideo(false, renegotiate: false);
      }

      // 3. Android 14+ 必须先申请 MediaProjection 授权，再启动 mediaProjection 前台服务
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final granted = await Helper.requestCapturePermission();
        if (!_current(epoch)) return false;
        if (!granted) {
          lastMessage = '已取消屏幕共享授权';
          return false;
        }
        try {
          await _screenShareCh.invokeMethod<bool>('startService', {
            'title': '正在向对方共享你的手机屏幕',
          });
          nativeServiceStarted = true;
        } catch (e) {
          Log.i('voice', 'startScreenShareService failed: $e');
        }
        // 留短暂窗口确保系统完成前台服务挂载
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }

      if (!_current(epoch)) {
        if (nativeServiceStarted) await _stopScreenShareNativeService();
        return false;
      }
      await ensureRenderers();
      if (!_current(epoch)) return false;
      await _disposeLocalVideoStream();

      final stream = await navigator.mediaDevices.getDisplayMedia({
        'audio': false,
        'video': true,
      });
      final vTracks = stream.getVideoTracks();
      if (vTracks.isEmpty || !_current(epoch)) {
        for (final t in stream.getTracks()) {
          try {
            await t.stop();
          } catch (_) {}
        }
        try {
          await stream.dispose();
        } catch (_) {}
        if (nativeServiceStarted) await _stopScreenShareNativeService();
        lastMessage = '未能获取屏幕画面';
        return false;
      }

      _localVideoStream = stream;
      localRenderer.srcObject = stream;
      localScreenSharing = true;
      _localShareStartedAt = DateTime.now().millisecondsSinceEpoch;
      final track = vTracks.first;
      _screenTrackId = track.id ?? '';
      // 先锁定物理采集分辨率与帧率，确保首帧即以目标分辨率编码
      await _applyNativeCaptureQuality();
      if (!_current(epoch)) return false;
      track.onEnded = () {
        if (_current(epoch) && localScreenSharing) {
          Log.i('voice', 'screen share track ended by system');
          unawaited(stopScreenShare());
        }
      };

      await refreshRemoteServiceState();
      final myName = _str(AppSession.I.me['displayName'])
          .ifEmpty(_str(AppSession.I.me['username']));

      for (final entry in _pcs.entries) {
        final pc = entry.value;
        var attached = false;
        try {
          final transceivers = await pc.getTransceivers();
          for (final t in transceivers) {
            final isVideo = t.sender.track?.kind == 'video' ||
                t.receiver.track?.kind == 'video';
            if (isVideo) {
              await t.sender.replaceTrack(track);
              await t.setDirection(TransceiverDirection.SendRecv);
              attached = true;
              break;
            }
          }
        } catch (_) {}
        if (!attached) {
          final senders = await pc.getSenders();
          RTCRtpSender? existingVideoSender;
          for (final s in senders) {
            if (s.track?.kind == 'video') {
              existingVideoSender = s;
              break;
            }
          }
          if (existingVideoSender != null) {
            await existingVideoSender.replaceTrack(track);
          } else {
            await pc.addTrack(track, stream);
          }
        }
        await _applyVideoSenderParams(pc);
        _sendDcJson(entry.key, {
          'type': 'screen-state',
          'enabled': true,
          'fromName': myName,
          'startedAt': _localShareStartedAt,
          'remoteCtrl': localRemoteControlActive,
        });
        _sendDcJson(entry.key, {
          'type': 'screen-quality-state',
          'mode': screenQualityMode.name,
        });
      }

      if (_pcs.isNotEmpty) {
        for (final sid in _pcs.keys.toList()) {
          unawaited(_callPeer(sid));
        }
      }

      if (!_current(epoch)) return false;
      if (shareSystemAudio) {
        await setLocalSystemAudio(true);
      }
      await _applyNativeCaptureQuality();
      if (!_current(epoch)) return false;
      await refreshRemoteServiceState();
      if (!_current(epoch)) return false;
      await _syncRemoteControlState();
      if (!_current(epoch)) return false;

      lastMessage = peers.isEmpty
          ? (localSystemAudioActive
              ? '屏幕共享已开启（含手机音频），等待对方进入观看'
              : '屏幕共享已开启，等待对方进入观看')
          : (localSystemAudioActive
              ? '正在向对方共享屏幕（含手机音频）'
              : '正在向对方共享屏幕');
      Log.i(
        'voice',
        'local screen share started (peers=${peers.length}, sysAudio=$localSystemAudioActive)',
      );
      return true;
    } catch (e) {
      if (!_current(epoch)) return false;
      Log.i('voice', 'startScreenShare failed: $e');
      await _disposeLocalVideoStream();
      localScreenSharing = false;
      if (nativeServiceStarted) {
        await _stopScreenShareNativeService();
      }
      lastMessage = '开启屏幕共享失败：$e';
      return false;
    } finally {
      screenShareBusy = false;
      notifyListeners();
    }
  }

  /// 停止本端屏幕共享（保留语音通道，方便继续聊；不触碰远端接收轨防止黑屏）
  Future<void> stopScreenShare({
    bool renegotiate = true,
    bool notifyPeer = true,
  }) async {
    await _stopLocalSystemAudioCapture(notifyPeer: notifyPeer);
    _screenTrackId = '';
    _localShareStartedAt = 0;
    if (!localScreenSharing && !screenShareBusy) {
      await _stopScreenShareNativeService();
      return;
    }
    localScreenSharing = false;
    unawaited(_syncRemoteControlState(notifyPeer: notifyPeer));
    unawaited(_clearDanmakuOverlay());
    for (final entry in _pcs.entries) {
      try {
        final senders = await entry.value.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            await entry.value.removeTrack(sender);
          }
        }
      } catch (e) {
        Log.i('voice', 'remove screen sender err: $e');
      }
      if (notifyPeer) {
        _sendDcJson(entry.key, {'type': 'screen-state', 'enabled': false});
      }
    }
    await _disposeLocalVideoStream();
    await _stopScreenShareNativeService();
    if (renegotiate && _pcs.isNotEmpty) {
      for (final sid in _pcs.keys.toList()) {
        unawaited(_callPeer(sid));
      }
    }
    lastMessage = '已停止屏幕共享';
    Log.i('voice', 'local screen share stopped');
    notifyListeners();
  }

  /// 开关本端「同时共享手机音频」（Android 10+ AudioPlaybackCapture，支持共享中实时切换）
  Future<bool> setLocalSystemAudio(bool enabled) async {
    final epoch = _scope.epoch;
    if (!_current(epoch)) return false;
    shareSystemAudio = enabled;
    if (!localScreenSharing) {
      notifyListeners();
      return true;
    }
    if (!enabled) {
      await _stopLocalSystemAudioCapture(notifyPeer: true);
      lastMessage = '已关闭手机内部音频共享';
      notifyListeners();
      return true;
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      localSystemAudioActive = false;
      notifyListeners();
      return false;
    }
    try {
      await _sysAudioSub?.cancel();
      _sysAudioSub = _sysAudioEventCh.receiveBroadcastStream().listen(
        (event) {
          if (!_current(epoch)) return;
          if (event is String && event.startsWith('state:')) {
            final st = event.substring(6);
            if (systemAudioSignalState != st) {
              systemAudioSignalState = st;
              notifyListeners();
            }
            return;
          }
          if (!localSystemAudioActive || event is! Uint8List || event.isEmpty) {
            return;
          }
          for (final dc in _audioDcs.values) {
            if (dc.state == RTCDataChannelState.RTCDataChannelOpen) {
              if ((dc.bufferedAmount ?? 0) > 24576) continue;
              try {
                dc.send(RTCDataChannelMessage.fromBinary(event));
              } catch (_) {}
            }
          }
        },
        onError: (Object err) {
          Log.i('voice', 'sysAudio stream err: $err');
        },
      );

      final starting = _screenShareCh.invokeMethod<dynamic>(
        'startSystemAudio',
        {'trackId': _screenTrackId},
      );
      _audioStart = starting;
      final raw = await starting;
      if (identical(_audioStart, starting)) _audioStart = null;
      if (!_current(epoch)) return false;
      final resp = _map(raw);
      if (resp['ok'] == true) {
        localSystemAudioActive = true;
        for (final sid in _pcs.keys) {
          _sendDcJson(sid, {'type': 'screen-audio-state', 'enabled': true});
        }
        Log.i('voice', 'local system audio capture active (Plan B: Call voice + Media sys-audio)');
        notifyListeners();
        return true;
      }
      await _sysAudioSub?.cancel();
      _sysAudioSub = null;
      localSystemAudioActive = false;
      final err = _str(resp['error']);
      if (err.isNotEmpty) {
        lastMessage = '手机音频未开启：$err';
      }
      notifyListeners();
      return false;
    } catch (e) {
      await _sysAudioSub?.cancel();
      _sysAudioSub = null;
      localSystemAudioActive = false;
      Log.i('voice', 'setLocalSystemAudio failed: $e');
      lastMessage = '手机音频开启失败：$e';
      notifyListeners();
      return false;
    }
  }

  static String screenQualityLabel(ScreenShareQualityMode mode) {
    switch (mode) {
      case ScreenShareQualityMode.resolution:
        return '高清 720p';
      case ScreenShareQualityMode.balanced:
        return '高清流畅';
      case ScreenShareQualityMode.framerate:
        return '极速高帧';
    }
  }

  static ScreenShareQualityMode? parseScreenQualityMode(String name) {
    for (final m in ScreenShareQualityMode.values) {
      if (m.name == name) return m;
    }
    return null;
  }

  /// 切换屏幕共享画质偏好（超清原画 / 高清均衡 / 极速流畅）：
  /// - 共享端点击：立即调整 scaleResolutionDownBy + maxBitrate + maxFramerate + degradationPreference 并通知对方；
  /// - 观看端点击：通过 DataChannel 请求共享端即时切换清晰度，双方实时生效！
  Future<void> setScreenQualityMode(
    ScreenShareQualityMode mode, {
    bool fromRemoteRequest = false,
  }) async {
    screenQualityMode = mode;
    if (localScreenSharing) {
      await _applyNativeCaptureQuality();
      for (final entry in _pcs.entries) {
        await _applyVideoSenderParams(entry.value);
        _sendDcJson(entry.key, {
          'type': 'screen-quality-state',
          'mode': mode.name,
        });
      }
      lastMessage = '清晰度已切换：${screenQualityLabel(mode)}';
      Log.i('voice', 'screen quality mode applied → ${mode.name} (remoteReq=$fromRemoteRequest)');
    } else if (remoteScreenSharing && !fromRemoteRequest) {
      for (final sid in _pcs.keys) {
        _sendDcJson(sid, {
          'type': 'screen-quality-request',
          'mode': mode.name,
        });
      }
      lastMessage = '清晰度已切换：${screenQualityLabel(mode)}';
      Log.i('voice', 'requested remote screen quality → ${mode.name}');
    }
    notifyListeners();
  }

  /// 物理调整 Android 屏幕采集分辨率（锁定 OrientationAwareScreenCapturer.width/height，防止回弹 2K 掉帧）
  Future<void> _applyNativeCaptureQuality() async {
    _nativeCaptureLimited = false;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final limits = videoLimits(screenQualityMode);
    try {
      _nativeCaptureLimited = await _screenShareCh.invokeMethod<bool>('setCaptureQuality', {
        'trackId': _screenTrackId,
        'maxShortEdge': limits.edge,
        'fps': limits.fps,
      }) == true;
    } catch (_) {}
  }

  /// 方案 B：本地零延迟独立调节「对方人声（通话通道）」与「共享视频声（媒体通道）」
  void setRemoteMixGains({double? voiceGain, double? sysGain}) {
    if (voiceGain != null) {
      remoteVoiceGain = voiceGain.clamp(0.0, 1.6);
      _applyLocalRemoteVoiceGain();
    }
    if (sysGain != null) {
      remoteSysAudioGain = sysGain.clamp(0.0, 1.6);
      remoteSystemAudioMuted = remoteSysAudioGain <= 0.01;
      _applyLocalRemoteSysAudioVolume();
    }
    notifyListeners();
  }

  void _applyLocalRemoteVoiceGain() {
    for (final stream in _remoteStreams.values) {
      for (final track in stream.getAudioTracks()) {
        try {
          unawaited(Helper.setVolume(remoteVoiceGain.clamp(0.0, 2.0), track));
        } catch (_) {}
      }
    }
  }

  void _applyLocalRemoteSysAudioVolume() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final effVol = remoteSystemAudioMuted ? 0.0 : remoteSysAudioGain;
    unawaited(_screenShareCh.invokeMethod<bool>(
      'setAudioPlaybackMuted',
      {'muted': remoteSystemAudioMuted},
    ).catchError((_) => false));
    unawaited(_screenShareCh.invokeMethod<bool>(
      'setAudioPlaybackVolume',
      {'volume': effVol},
    ).catchError((_) => false));
  }

  void _pushRemoteMixGains() {
    _applyLocalRemoteVoiceGain();
    _applyLocalRemoteSysAudioVolume();
  }

  void _startFpsStatsMonitor() {
    final epoch = _scope.epoch;
    _fpsStatsTimer?.cancel();
    _lastRxVideoBytes = 0;
    _lastRxVideoStatsMs = 0;
    _lastJbDelaySec = 0.0;
    _lastJbEmitted = 0;
    _lastAudioTargetDelayMs = 120;
    if (_background) return;
    _fpsStatsTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      if (!remoteScreenSharing || _pcs.isEmpty) {
        _stopFpsStatsMonitor();
        return;
      }
      for (final pc in _pcs.values.toList()) {
        try {
          final stats = await pc.getStats();
          if (!_current(epoch)) return;
          final codecById = <String, String>{};
          int? nextFps;
          String? nextCodec;
          int? nextKbps;
          int? nextRtt;
          int? nextVideoJbMs;

          for (final report in stats) {
            if (report.type == 'codec') {
              final mime = report.values['mimeType']?.toString() ?? '';
              if (mime.contains('/')) {
                codecById[report.id] = mime.split('/').last.toUpperCase();
              }
            }
          }
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          for (final report in stats) {
            if (report.type == 'inbound-rtp') {
              final v = report.values;
              if (v['kind'] == 'video' || v['mediaType'] == 'video') {
                final fpsRaw = v['framesPerSecond'];
                if (fpsRaw is num) nextFps = fpsRaw.round();
                final cid = v['codecId']?.toString() ?? '';
                if (cid.isNotEmpty && codecById.containsKey(cid)) {
                  nextCodec = codecById[cid];
                }
                final bytesRaw = v['bytesReceived'];
                if (bytesRaw is num) {
                  final bytes = bytesRaw.toInt();
                  if (_lastRxVideoStatsMs > 0 &&
                      bytes >= _lastRxVideoBytes &&
                      nowMs > _lastRxVideoStatsMs) {
                    final dtSec = (nowMs - _lastRxVideoStatsMs) / 1000.0;
                    nextKbps = (((bytes - _lastRxVideoBytes) * 8) / dtSec / 1000.0).round();
                  }
                  _lastRxVideoBytes = bytes;
                  _lastRxVideoStatsMs = nowMs;
                }
                final jbDelayRaw = v['jitterBufferDelay'];
                final jbEmitRaw = v['jitterBufferEmittedCount'];
                if (jbDelayRaw is num && jbEmitRaw is num) {
                  final jbSec = jbDelayRaw.toDouble();
                  final jbCnt = jbEmitRaw.toInt();
                  if (_lastJbEmitted > 0 &&
                      jbCnt > _lastJbEmitted &&
                      jbSec >= _lastJbDelaySec) {
                    final avgMs =
                        ((jbSec - _lastJbDelaySec) / (jbCnt - _lastJbEmitted) * 1000.0)
                            .round();
                    nextVideoJbMs = avgMs.clamp(0, 220);
                  }
                  _lastJbDelaySec = jbSec;
                  _lastJbEmitted = jbCnt;
                }
              }
            } else if (report.type == 'candidate-pair') {
              final v = report.values;
              if (v['state'] == 'succeeded' || v['nominated'] == true) {
                final rttRaw = v['currentRoundTripTime'];
                if (rttRaw is num && rttRaw > 0) {
                  nextRtt = (rttRaw * 1000).round();
                }
              }
            }
          }

          if (nextVideoJbMs != null &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) {
            // 结合视频 jitterBufferDelay + 40ms 编解码基线，动态补偿系统音频播放目标缓冲，缓解音画不同步
            final targetDelay = (nextVideoJbMs + 40).clamp(80, 240);
            if ((targetDelay - _lastAudioTargetDelayMs).abs() >= 20) {
              _lastAudioTargetDelayMs = targetDelay;
              unawaited(_screenShareCh.invokeMethod<bool>(
                'setAudioTargetDelay',
                {'delayMs': targetDelay},
              ).catchError((_) => false));
            }
          }

          var changed = false;
          if (nextFps != null && nextFps != remoteVideoFps) {
            remoteVideoFps = nextFps;
            changed = true;
          }
          if (nextCodec != null && nextCodec != remoteVideoCodec) {
            remoteVideoCodec = nextCodec;
            changed = true;
          }
          if (nextKbps != null && (nextKbps - remoteVideoKbps).abs() >= 30) {
            remoteVideoKbps = nextKbps;
            changed = true;
          }
          if (nextRtt != null && nextRtt != remoteRttMs) {
            remoteRttMs = nextRtt;
            changed = true;
          }
          if (changed) notifyListeners();
          return;
        } catch (_) {}
      }
    });
  }

  void _stopFpsStatsMonitor() {
    _fpsStatsTimer?.cancel();
    _fpsStatsTimer = null;
    _lastRxVideoBytes = 0;
    _lastRxVideoStatsMs = 0;
    _lastJbDelaySec = 0.0;
    _lastJbEmitted = 0;
    _lastAudioTargetDelayMs = 120;
    remoteVideoFps = 0;
    remoteVideoCodec = '';
    remoteVideoKbps = 0;
    remoteRttMs = 0;
  }

  /// 查询系统悬浮窗权限是否已开启（共享端悬浮显示伴侣弹幕用）
  Future<bool> canDrawOverlays() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _screenShareCh.invokeMethod<bool>('canDrawOverlays') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 一键跳转系统悬浮窗权限设置页
  Future<void> openOverlaySettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('openOverlaySettings');
    } catch (_) {}
  }

  /// 开关共享端悬浮窗弹幕提示（已授权走悬浮窗气泡，未授权自动降级顶部横幅通知）
  Future<bool> setDanmakuOverlayEnabled(bool enabled) async {
    danmakuOverlayEnabled = enabled;
    if (!enabled) {
      unawaited(_clearDanmakuOverlay());
      notifyListeners();
      return true;
    }
    notifyListeners();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return await canDrawOverlays();
    }
    return true;
  }

  /// 一键预览测试悬浮窗/横幅弹幕效果
  Future<void> testDanmakuOverlay() async {
    const sample = '这是一条测试弹幕，切去刷视频也能实时看到～';
    _screenDanmakuCtrl.add(ScreenDanmakuItem(
      id: ++_screenDanmakuSeq,
      sender: '弹幕测试',
      text: sample,
      fromMe: false,
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    ));
    await _showDanmakuOverlay('弹幕测试', sample);
  }

  /// 发送屏幕共享实时弹幕（纯 P2P DataChannel 瞬时发送，绝不入库、绝不归档），返回成功送达对端数量
  int sendScreenDanmaku(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return 0;
    final clean = text.length > 80 ? text.substring(0, 80) : text;
    final myName = _str(AppSession.I.me['displayName'])
        .ifEmpty(_str(AppSession.I.me['username']))
        .ifEmpty('我');
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var sentPeers = 0;
    for (final sid in _pcs.keys) {
      final dc = _dcs[sid];
      if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
        _sendDcJson(sid, {
          'type': 'screen-danmaku',
          'sender': myName,
          'text': clean,
          'ts': nowMs,
        });
        sentPeers++;
      }
    }
    Log.i('voice', 'send screen-danmaku peers=$sentPeers text="$clean"');
    _screenDanmakuCtrl.add(ScreenDanmakuItem(
      id: ++_screenDanmakuSeq,
      sender: myName,
      text: clean,
      fromMe: true,
      sentAtMs: nowMs,
    ));
    return sentPeers;
  }

  Future<void> _showDanmakuOverlay(String sender, String text) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('showDanmakuOverlay', {
        'sender': sender,
        'text': text,
      });
    } catch (_) {}
  }

  Future<void> _clearDanmakuOverlay() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('clearDanmakuOverlay');
    } catch (_) {}
  }

  // ============================================================
  //  RustDesk 级无障碍远程控制（实时续笔拖拽 / 远程打字 / 系统导航键）
  // ============================================================

  static const Set<String> _allowedRemoteKeys = {
    'back',
    'home',
    'recents',
    'notifications',
    'power',
    'lock_screen',
    'vol_up',
    'vol_down',
    'backspace',
    'enter',
  };

  /// 将观看端 RTCVideoView 盒内局部坐标精确映射为共享端归一化坐标 `[0.0, 1.0]`，
  /// 自动扣除 Contain 黑边（或还原 Cover 裁切偏移）。
  /// `allowOutside = false` 时（如按下瞬间），点在黑边内返回 `null` 予以忽略；
  /// `allowOutside = true` 时（如拖动/抬起），钳位到 `[0.0, 1.0]` 保持拖拽连贯。
  static ({double x, double y})? mapRemoteVideoPoint({
    required double localX,
    required double localY,
    required double boxW,
    required double boxH,
    required double videoW,
    required double videoH,
    required bool coverFit,
    bool allowOutside = false,
  }) {
    if (boxW <= 0 || boxH <= 0) return null;
    final double drawW;
    final double drawH;
    final double offsetX;
    final double offsetY;
    if (videoW > 0 && videoH > 0) {
      final videoAspect = videoW / videoH;
      final boxAspect = boxW / boxH;
      if (coverFit) {
        if (boxAspect > videoAspect) {
          drawW = boxW;
          drawH = boxW / videoAspect;
          offsetX = 0;
          offsetY = (boxH - drawH) / 2;
        } else {
          drawH = boxH;
          drawW = boxH * videoAspect;
          offsetX = (boxW - drawW) / 2;
          offsetY = 0;
        }
      } else {
        if (boxAspect > videoAspect) {
          drawH = boxH;
          drawW = boxH * videoAspect;
          offsetX = (boxW - drawW) / 2;
          offsetY = 0;
        } else {
          drawW = boxW;
          drawH = boxW / videoAspect;
          offsetX = 0;
          offsetY = (boxH - drawH) / 2;
        }
      }
    } else {
      drawW = boxW;
      drawH = boxH;
      offsetX = 0;
      offsetY = 0;
    }
    if (drawW <= 0 || drawH <= 0) return null;
    final nx = (localX - offsetX) / drawW;
    final ny = (localY - offsetY) / drawH;
    if (!allowOutside && (nx < 0.0 || nx > 1.0 || ny < 0.0 || ny > 1.0)) {
      return null;
    }
    return (x: nx.clamp(0.0, 1.0), y: ny.clamp(0.0, 1.0));
  }

  void _bindScreenShareNativeCallbacks() {
    if (_screenShareMethodHandlerBound) return;
    _screenShareMethodHandlerBound = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _screenShareCh.setMethodCallHandler((call) async {
      if (call.method == 'remoteServiceState') {
        final ready = call.arguments == true;
        if (localRemoteServiceReady != ready) {
          localRemoteServiceReady = ready;
          await _syncRemoteControlState();
          notifyListeners();
        }
      }
    });
  }

  /// 查询安卓无障碍远程控制服务实时运行状态
  Future<bool> refreshRemoteServiceState() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      localRemoteServiceReady = false;
      return false;
    }
    try {
      final ready =
          await _screenShareCh.invokeMethod<bool>('isRemoteServiceConnected') ??
              false;
      if (localRemoteServiceReady != ready) {
        localRemoteServiceReady = ready;
        await _syncRemoteControlState();
        notifyListeners();
      }
      return ready;
    } catch (_) {
      return localRemoteServiceReady;
    }
  }

  /// 共享端开关「允许对方远程操控」（需要无障碍服务已开启）
  Future<bool> setLocalRemoteControlEnabled(bool enabled) async {
    if (enabled) {
      final ready = await refreshRemoteServiceState();
      if (!ready) {
        localRemoteControlEnabled = false;
        await _syncRemoteControlState();
        notifyListeners();
        return false;
      }
    }
    localRemoteControlEnabled = enabled;
    await _syncRemoteControlState();
    notifyListeners();
    return true;
  }

  /// 跳转系统无障碍设置页开启「星辰远程协助」
  Future<void> openAccessibilitySettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('openAccessibilitySettings');
    } catch (_) {}
  }

  /// 跳转系统应用信息页（Android 13+ 侧载 APK 需在右上角点击「允许受限设置」）
  Future<void> openAppDetailsSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('openAppDetailsSettings');
    } catch (_) {}
  }

  Future<void> _syncRemoteControlState({bool notifyPeer = true}) async {
    final armed = localRemoteControlActive;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _screenShareCh.invokeMethod<bool>(
          'setRemoteControlArmed',
          {'armed': armed},
        );
      } catch (_) {}
    }
    var sent = 0;
    if (notifyPeer) {
      for (final sid in _pcs.keys) {
        final dc = _dcs[sid];
        if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
          _sendDcJson(sid, {'type': 'remote-ctrl-state', 'enabled': armed});
          sent++;
        }
      }
    }
    Log.i(
      'voice',
      'sync remote-ctrl → armed=$armed (enabled=$localRemoteControlEnabled ready=$localRemoteServiceReady sharing=$localScreenSharing sent=$sent)',
    );
  }

  /// 观看端发送实时指针事件（`d` 按下 / `m` 连续续笔拖动 / `u` 抬起 / `c` 取消）
  void sendRemotePointer(String action, double nx, double ny) {
    if (!remoteScreenSharing || !remoteControlAllowed) return;
    final rx = (nx.clamp(0.0, 1.0) * 10000).round() / 10000.0;
    final ry = (ny.clamp(0.0, 1.0) * 10000).round() / 10000.0;
    for (final sid in _pcs.keys) {
      _sendDcJson(sid, {'type': 'rc-ptr', 'a': action, 'x': rx, 'y': ry});
    }
  }

  /// 观看端发送系统按键/媒体音量/退格回车指令
  void sendRemoteKey(String key) {
    if (!remoteScreenSharing || !remoteControlAllowed) return;
    if (!_allowedRemoteKeys.contains(key)) return;
    for (final sid in _pcs.keys) {
      _sendDcJson(sid, {'type': 'rc-key', 'k': key});
    }
  }

  /// 观看端发送远程文字输入（共享端 Android 13+ 走原生输入法通道，低版本走节点注入）
  void sendRemoteText(String rawText) {
    if (!remoteScreenSharing || !remoteControlAllowed) return;
    if (rawText.isEmpty) return;
    final clean = rawText.length > 200 ? rawText.substring(0, 200) : rawText;
    for (final sid in _pcs.keys) {
      _sendDcJson(sid, {'type': 'rc-text', 't': clean});
    }
  }

  Future<void> _applyVideoSenderParams(RTCPeerConnection pc) async {
    try {
      final senders = await pc.getSenders();
      for (final sender in senders) {
        if (sender.track?.kind != 'video') continue;
        final params = sender.parameters;
        final limits = videoLimits(localScreenSharing ? screenQualityMode : null);
        // Some plugin versions cannot resize the projection through the native bridge.
        final scaleDown = localScreenSharing && !_nativeCaptureLimited ? 2.0 : 1.0;
        final targetMaxBitrate = limits.bitrate;
        final targetMaxFps = limits.fps;
        params.degradationPreference = localScreenSharing &&
                screenQualityMode == ScreenShareQualityMode.resolution
            ? RTCDegradationPreference.MAINTAIN_RESOLUTION
            : RTCDegradationPreference.BALANCED;
        final encodings = params.encodings;
        if (encodings != null && encodings.isNotEmpty) {
          for (final enc in encodings) {
            enc.scaleResolutionDownBy = scaleDown;
            enc.maxBitrate = targetMaxBitrate;
            enc.maxFramerate = targetMaxFps;
          }
        } else {
          params.encodings = [
            RTCRtpEncoding(
              scaleResolutionDownBy: scaleDown,
              maxBitrate: targetMaxBitrate,
              maxFramerate: targetMaxFps,
            ),
          ];
        }
        await sender.setParameters(params);
        Log.i(
          'voice',
          'sender params applied: mode=${screenQualityMode.name} scale=$scaleDown bitrate=$targetMaxBitrate fps=$targetMaxFps',
        );
      }
      if (!localScreenSharing) return;
      // 借鉴 Piik configureAudioSender：显式拉升 Opus 音频发送码率至 128kbps，避免停留在 32kbps 电话上限
      for (final sender in senders) {
        if (sender.track?.kind != 'audio') continue;
        try {
          final aParams = sender.parameters;
          final aEncs = aParams.encodings;
          if (aEncs != null && aEncs.isNotEmpty) {
            for (final enc in aEncs) {
              enc.maxBitrate = 128000;
            }
          } else {
            aParams.encodings = [RTCRtpEncoding(maxBitrate: 128000)];
          }
          await sender.setParameters(aParams);
        } catch (_) {}
      }
    } catch (e) {
      Log.i('voice', 'applyScreenSenderParams failed: $e');
    }
  }

  /// 为视频段注入更高起步码率，避免刚连上时默认 300kbps 试探导致前几秒发糊。
  /// 同时兼容带 a=fmtp 的编码器（H264/VP9）和默认无 a=fmtp 的编码器（VP8）。
  @visibleForTesting
  static String boostScreenShareSdp(
    String sdp, {
    int startBitrate = 1500,
    int minBitrate = 800,
    int maxBitrate = 3500,
  }) {
    if (!sdp.contains('m=video')) return sdp;
    final bitrateParams =
        'x-google-start-bitrate=$startBitrate;x-google-min-bitrate=$minBitrate;x-google-max-bitrate=$maxBitrate';
    final sep = sdp.contains('\r\n') ? '\r\n' : '\n';
    final lines = sdp.split(sep);

    // 1. 收集 m=video 段里已有 fmtp 的 payload type，以及主要视频编码器（VP8/VP9/H264/AV1）的 rtpmap 行
    final existingFmtpPts = <String>{};
    var inVideo = false;
    for (final line in lines) {
      if (line.startsWith('m=')) {
        inVideo = line.startsWith('m=video');
        continue;
      }
      if (!inVideo) continue;
      if (line.startsWith('a=fmtp:')) {
        final spaceIdx = line.indexOf(' ');
        if (spaceIdx > 7) {
          existingFmtpPts.add(line.substring(7, spaceIdx));
        }
      }
    }

    final out = <String>[];
    inVideo = false;
    var modified = false;
    for (final line in lines) {
      if (line.startsWith('m=')) {
        inVideo = line.startsWith('m=video');
        out.add(line);
        continue;
      }
      if (!inVideo) {
        out.add(line);
        continue;
      }
      if (line.startsWith('a=fmtp:') &&
          !line.contains('apt=') &&
          !line.contains('x-google-start-bitrate')) {
        out.add('$line;$bitrateParams');
        modified = true;
        continue;
      }
      out.add(line);
      // 若 VP8 / VP9 / H264 / AV1 原本没有 a=fmtp 行，在 a=rtpmap 后紧跟插入一行
      if (line.startsWith('a=rtpmap:')) {
        final spaceIdx = line.indexOf(' ');
        if (spaceIdx > 9) {
          final pt = line.substring(9, spaceIdx);
          final codec = line.substring(spaceIdx + 1).toUpperCase();
          final isMainVideo = codec.startsWith('VP8/') ||
              codec.startsWith('VP9/') ||
              codec.startsWith('H264/') ||
              codec.startsWith('AV1/');
          if (isMainVideo && !existingFmtpPts.contains(pt)) {
            out.add('a=fmtp:$pt $bitrateParams');
            existingFmtpPts.add(pt);
            modified = true;
          }
        }
      }
    }
    return modified ? out.join(sep) : sdp;
  }

  /// 借鉴 Piik (`opus-receive-sdp.ts` + `media-fidelity.md`)：提升 Opus 音频码率至 128kbps、
  /// 关闭 DTX（防止轻音乐/ASMR 尾音被误切）并开启抗丢包 FEC。
  static String boostOpusAudioSdp(String sdp, {int maxAvgBitrate = 128000}) {
    if (sdp.isEmpty) return sdp;
    final sep = sdp.contains('\r\n') ? '\r\n' : '\n';
    final lines = sdp.split(sep);
    var inAudio = false;
    String? opusPt;
    for (final line in lines) {
      if (line.startsWith('m=')) {
        inAudio = line.startsWith('m=audio ');
        continue;
      }
      if (!inAudio) continue;
      final m = RegExp(r'^a=rtpmap:(\d+)\s+opus/', caseSensitive: false)
          .firstMatch(line);
      if (m != null) {
        opusPt = m.group(1);
        break;
      }
    }
    if (opusPt == null) return sdp;

    final out = <String>[];
    inAudio = false;
    var updated = false;
    for (final line in lines) {
      if (line.startsWith('m=')) {
        inAudio = line.startsWith('m=audio ');
      }
      if (inAudio && line.startsWith('a=fmtp:$opusPt ')) {
        var next = line;
        if (!next.contains('useinbandfec=')) {
          next = '$next;useinbandfec=1';
        }
        if (!next.contains('usedtx=')) {
          next = '$next;usedtx=0';
        }
        if (!next.contains('maxaveragebitrate=')) {
          next = '$next;maxaveragebitrate=$maxAvgBitrate';
        }
        out.add(next);
        updated = true;
      } else {
        out.add(line);
      }
    }
    return updated ? out.join(sep) : sdp;
  }

  /// 优先使用硬件 H.264 视频编码，且在 H.264 中优先选择 High Profile（CABAC + 8x8 变换，
  /// 同码率下文字与画面清晰度比 Constrained Baseline 提升约 35%）。
  static String preferH264VideoSdp(String sdp) {
    if (sdp.isEmpty) return sdp;
    final sep = sdp.contains('\r\n') ? '\r\n' : '\n';
    final lines = sdp.split(sep);

    var inVideo = false;
    final h264Pts = <String>[];
    final highProfilePts = <String>{};
    final rtxAptMap = <String, String>{};
    for (final line in lines) {
      if (line.startsWith('m=')) {
        inVideo = line.startsWith('m=video ');
        continue;
      }
      if (!inVideo) continue;
      final rm = RegExp(r'^a=rtpmap:(\d+)\s+H264/', caseSensitive: false)
          .firstMatch(line);
      if (rm != null) {
        h264Pts.add(rm.group(1)!);
        continue;
      }
      final fm = RegExp(r'^a=fmtp:(\d+)\s+apt=(\d+)').firstMatch(line);
      if (fm != null) {
        rtxAptMap[fm.group(2)!] = fm.group(1)!;
        continue;
      }
      final hp = RegExp(
        r'^a=fmtp:(\d+)\s+.*profile-level-id=64',
        caseSensitive: false,
      ).firstMatch(line);
      if (hp != null) {
        highProfilePts.add(hp.group(1)!);
      }
    }
    if (h264Pts.isEmpty) return sdp;

    // High Profile (64xxxx) 排在最前，其次 Baseline/Main
    final orderedH264 = [
      ...h264Pts.where(highProfilePts.contains),
      ...h264Pts.where((pt) => !highProfilePts.contains(pt)),
    ];

    final preferred = <String>[];
    for (final pt in orderedH264) {
      preferred.add(pt);
      final rtx = rtxAptMap[pt];
      if (rtx != null) preferred.add(rtx);
    }

    var modified = false;
    final out = <String>[];
    for (final line in lines) {
      if (line.startsWith('m=video ')) {
        final parts = line.split(' ');
        if (parts.length > 3) {
          final header = parts.sublist(0, 3);
          final payloads = parts.sublist(3);
          final front = preferred.where(payloads.contains).toList();
          final rest = payloads.where((p) => !front.contains(p)).toList();
          if (front.isNotEmpty) {
            out.add([...header, ...front, ...rest].join(' '));
            modified = true;
            continue;
          }
        }
      }
      out.add(line);
    }
    return modified ? out.join(sep) : sdp;
  }

  /// 观看端静音 / 取消静音对方传来的手机音频（不影响对方麦克风人声）
  Future<void> toggleRemoteSystemAudioMute() async {
    remoteSystemAudioMuted = !remoteSystemAudioMuted;
    if (!remoteSystemAudioMuted && remoteSysAudioGain <= 0.01) {
      remoteSysAudioGain = 1.0;
    }
    _pushRemoteMixGains();
    notifyListeners();
  }

  Future<void> _stopLocalSystemAudioCapture({bool notifyPeer = false}) async {
    await _sysAudioSub?.cancel();
    _sysAudioSub = null;
    final wasActive = localSystemAudioActive;
    localSystemAudioActive = false;
    systemAudioSignalState = 'idle';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _screenShareCh.invokeMethod<bool>('stopSystemAudio');
        await _screenShareCh.invokeMethod<bool>('setMicMuted', {'muted': false});
        await _screenShareCh.invokeMethod<bool>(
          'setMixGains',
          {'micGain': 1.0, 'sysGain': 1.0},
        );
      } catch (_) {}
    }
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = !micMuted;
      }
    }
    if (notifyPeer && wasActive) {
      for (final sid in _pcs.keys) {
        _sendDcJson(sid, {'type': 'screen-audio-state', 'enabled': false});
      }
    }
  }

  Future<void> _stopRemoteAudioPlayback() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('stopAudioPlayback');
    } catch (_) {}
  }

  Future<void> _stopScreenShareNativeService() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _screenShareCh.invokeMethod<bool>('stopService');
    } catch (_) {}
  }

  /// 本端麦克风静音（方案 B 下人声与共享视频音频物理分轨，互不影响）
  Future<void> toggleMic() async {
    micMuted = !micMuted;
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = !micMuted;
      }
    }
    notifyListeners();
  }

  /// 静音对端（只影响本地播放）
  void togglePeerMute(String socketId) {
    final p = peers[socketId];
    if (p == null) return;
    p.muted = !p.muted;
    notifyListeners();
  }

  MediaStream? remoteStream(String socketId) => _remoteStreams[socketId];

  // ============================================================
  //  WebRTC 内部
  // ============================================================
  Future<void> _routeCallAudio() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      await Helper.setSpeakerphoneOn(true);
    }
  }

  static Future<void> _releaseStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      try { await track.stop(); } catch (_) {}
    }
    await stream.dispose();
  }

  Future<bool> _ensureLocalStream() async {
    final epoch = _scope.epoch;
    if (!_current(epoch)) return false;
    if (_localStream != null) return true;
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await Helper.setAndroidAudioConfiguration(mixedAudioConfiguration);
      }
      if (!_current(epoch)) return false;
      final stream = await _scope.acquire<MediaStream>(
        live: () => _identity,
        create: () => navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
        }),
        release: _releaseStream,
      );
      if (stream == null) return false;
      if (!_current(epoch) || _localStream != null) {
        for (final track in stream.getTracks()) { await track.stop(); }
        await stream.dispose();
        return _current(epoch) && _localStream != null;
      }
      _localStream = stream;
      Log.i('voice', 'local stream ready');
      return true;
    } catch (e) {
      Log.i('voice', 'getUserMedia failed: $e');
      return false;
    }
  }

  Future<RTCPeerConnection> _pcFor(
    String socketId, {
    bool preAddVideo = true,
  }) async {
    if (!_current(_scope.epoch)) throw StateError('音视频会话已结束');
    final existing = _pcs[socketId];
    final st = _pcStates[socketId];
    if (existing != null &&
        st != RTCPeerConnectionState.RTCPeerConnectionStateFailed &&
        st != RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
      return existing;
    }
    // 单飞并发锁：防止 offer 与多条 ICE candidate 并发触发时创建多条重复 PeerConnection
    // 导致控制通道丢失（peers=0）与僵尸 PC 泄漏。
    final inflight = _pcCreating[socketId];
    if (inflight != null) {
      return inflight;
    }
    final fut = _createPcFor(socketId, preAddVideo: preAddVideo);
    _pcCreating[socketId] = fut;
    try {
      return await fut;
    } finally {
      if (identical(_pcCreating[socketId], fut)) {
        _pcCreating.remove(socketId);
      }
    }
  }

  Future<RTCPeerConnection> _createPcFor(
    String socketId, {
    bool preAddVideo = true,
  }) async {
    final epoch = _scope.epoch;
    final existing = _pcs[socketId];
    final st = _pcStates[socketId];
    if (existing != null &&
        st != RTCPeerConnectionState.RTCPeerConnectionStateFailed &&
        st != RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
      return existing;
    }
    if (existing != null) {
      _pcs.remove(socketId);
      try {
        await existing.close();
      } catch (_) {}
    }

    if (!_current(epoch) || !peers.containsKey(socketId)) {
      throw StateError('音视频会话已结束');
    }
    final pc = await createPeerConnection({
      'iceServers': _iceServers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    });
    if (!_current(epoch)) {
      await pc.close();
      throw StateError('音视频会话已结束');
    }
    bool valid() => _current(epoch) && identical(_pcs[socketId], pc);
    _pcs[socketId] = pc;
    _connectTimers.remove(socketId)?.cancel();
    _connectTimers[socketId] = Timer(const Duration(seconds: 20), () {
      if (!valid() || _pcStates[socketId] == RTCPeerConnectionState.RTCPeerConnectionStateConnected) return;
      unawaited(_directFailed());
    });
    _pcStates[socketId] = RTCPeerConnectionState.RTCPeerConnectionStateNew;
    _hasRemoteDesc[socketId] = false;

    final local = _localStream;
    if (local != null) {
      for (final track in local.getTracks()) {
        await pc.addTrack(track, local);
      }
    }
    final localVideo = _localVideoStream;
    if (localVideo != null) {
      for (final track in localVideo.getVideoTracks()) {
        await pc.addTrack(track, localVideo);
        await _applyVideoSenderParams(pc);
      }
    } else if (preAddVideo) {
      // 预先占位 video transceiver，锁定统一 m-line 顺序 [audio, video, application]，
      // 彻底杜绝后续任意一方开启屏幕共享/摄像头时触发 "order of m-lines doesn't match" 导致黑屏。
      try {
        await pc.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.RecvOnly,
          ),
        );
      } catch (e) {
        Log.i('voice', 'pre-add video transceiver err: $e');
      }
    }

    pc.onDataChannel = (dc) {
      if (!valid()) return;
      if (dc.label == 'sw-sys-audio') {
        _attachAudioDataChannel(socketId, dc);
      } else {
        _attachDataChannel(socketId, dc);
      }
    };

    // 方案 B：双方在建连时使用固定预协商流 ID=7 建立独立媒体音频通道 sw-sys-audio，
    // 采用无序不可靠模式（ordered=false, maxRetransmits=0）彻底消除丢包重传队头阻塞导致的音画漂移！
    try {
      final audioDc = await pc.createDataChannel(
        'sw-sys-audio',
        RTCDataChannelInit()
          ..ordered = false
          ..maxRetransmits = 0
          ..negotiated = true
          ..id = 7,
      );
      if (!valid()) { await audioDc.close(); return pc; }
      _attachAudioDataChannel(socketId, audioDc);
    } catch (e) {
      Log.i('voice', 'pre-negotiated sw-sys-audio err: $e');
    }

    pc.onIceCandidate = (candidate) {
      if (!valid()) return;
      if (candidate.candidate == null) return;
      _sendSignal(epoch, socketId, {
        'candidate': {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        }
      });
    };

    pc.onTrack = (event) async {
      if (!valid()) return;
      final stream = event.streams.isNotEmpty ? event.streams.first : null;
      if (event.track.kind == 'video') {
        await ensureRenderers();
        if (!valid()) return;
        // 每次收到新视频轨都先置空再重绑，彻底避免切换共享者时纹理停留在旧已结束轨导致黑屏
        remoteRenderer.srcObject = null;
        if (stream != null) {
          _remoteVideoStream = stream;
          remoteRenderer.srcObject = stream;
        } else {
          final ms = await createLocalMediaStream(
            'remote_video_${socketId}_${DateTime.now().millisecondsSinceEpoch}',
          );
          await ms.addTrack(event.track);
          if (!valid()) { await ms.dispose(); return; }
          _remoteVideoStream = ms;
          remoteRenderer.srcObject = ms;
        }
        if (!remoteScreenSharing) {
          remoteVideoEnabled = true;
        }
        _setVideoInviteOutgoing(false);
        Log.i('voice', 'remote video track from $socketId (screen=$remoteScreenSharing)');
        notifyListeners();
        return;
      }
      if (stream == null) return;
      _remoteStreams[socketId] = stream;
      _applyLocalRemoteVoiceGain();
      final p = peers[socketId];
      if (p != null) p.connected = true;
      Log.i('voice', 'remote track from $socketId');
      notifyListeners();
    };

    pc.onRemoveTrack = (stream, track) {
      if (!valid()) return;
      if (track.kind == 'video') {
        remoteVideoEnabled = false;
        remoteScreenSharing = false;
        remoteScreenSharerName = '';
        remoteSystemAudioActive = false;
        remoteControlAllowed = false;
        unawaited(_stopRemoteAudioPlayback());
        _remoteVideoStream = null;
        remoteRenderer.srcObject = null;
        notifyListeners();
      }
    };

    pc.onConnectionState = (state) {
      if (!valid()) return;
      if (_pcs[socketId] != pc) return;
      Log.i('voice', 'pc $socketId → $state');
      _pcStates[socketId] = state;
      final p = peers[socketId];
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _connectTimers.remove(socketId)?.cancel();
        _disconnectTimers.remove(socketId)?.cancel();
        if (p != null) p.connected = true;
        if (localVideoEnabled || localScreenSharing) {
          unawaited(_applyVideoSenderParams(pc));
        }
        if (localScreenSharing) {
          unawaited(_syncRemoteControlState());
        }
        notifyListeners();
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        if (p != null) p.connected = false;
        _connectTimers[socketId] ??= Timer(const Duration(seconds: 20), () {
          if (valid() && _pcStates[socketId] != RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
            unawaited(_directFailed());
          }
        });
        _disconnectTimers[socketId]?.cancel();
        _disconnectTimers[socketId] = Timer(const Duration(seconds: 4), () {
          if (_pcs[socketId] == pc &&
              _pcStates[socketId] ==
                  RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
            Log.i('voice', 'ICE restart → $socketId');
            unawaited(_callPeer(socketId, iceRestart: true));
          }
        });
        notifyListeners();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _disconnectTimers.remove(socketId)?.cancel();
        unawaited(_directFailed());
      }
    };

    if (!valid()) {
      await pc.close();
      throw StateError('音视频会话已结束');
    }
    return pc;
  }

  Future<void> _directFailed() async {
    await _teardown();
    lastMessage = '音视频直连不可用（未配置 TURN），请更换网络后重试；聊天和播放同步可继续使用';
    notifyListeners();
  }

  Future<void> _ensureDataChannel(String socketId, RTCPeerConnection pc) async {
    final existing = _dcs[socketId];
    if (existing == null ||
        existing.state == RTCDataChannelState.RTCDataChannelClosed ||
        existing.state == RTCDataChannelState.RTCDataChannelClosing) {
      try {
        final dc = await pc.createDataChannel(
          'sw-video-ctrl',
          RTCDataChannelInit()..ordered = true,
        );
        if (!identical(_pcs[socketId], pc) || !_current(_scope.epoch)) {
          await dc.close(); return;
        }
        _attachDataChannel(socketId, dc);
      } catch (e) {
        Log.i('voice', 'createDataChannel failed: $e');
      }
    }
  }

  void _attachAudioDataChannel(String socketId, RTCDataChannel dc) {
    if (!_current(_scope.epoch) || !_pcs.containsKey(socketId)) {
      unawaited(dc.close()); return;
    }
    final epoch = _scope.epoch;
    _audioDcs[socketId] = dc;
    dc.onDataChannelState = (state) {
      if (!_current(epoch) || _audioDcs[socketId] != dc) return;
      Log.i('voice', 'audio dc $socketId → $state');
    };
    dc.onMessage = (msg) {
      if (!_current(epoch) || _audioDcs[socketId] != dc) return;
      if (!msg.isBinary || msg.binary.isEmpty || remoteSystemAudioMuted) return;
      _remoteSysAudioPkts++;
      if (_remoteSysAudioPkts == 1 || _remoteSysAudioPkts % 200 == 0) {
        Log.i(
          'voice',
          'recv sys-audio pkt #$_remoteSysAudioPkts (${msg.binary.length}B)',
        );
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        unawaited(_sysAudioPlayCh.send(ByteData.sublistView(msg.binary)));
      }
    };
    Log.i('voice', 'attached audio dc $socketId state=${dc.state}');
  }

  void _onControlDcOpen(String socketId) {
    if (_replyAudioOnlyOnDcOpen) {
      _replyAudioOnlyOnDcOpen = false;
      _sendDcJson(socketId, {
        'type': 'video-response',
        'accepted': false,
        'audioOnly': true,
      });
    }
    if (_pendingDcVideoRequest) {
      _pendingDcVideoRequest = false;
      _sendDcVideoRequest(socketId);
    }
    if (localVideoEnabled) {
      _sendDcJson(socketId, {'type': 'video-state', 'enabled': true});
    }
    if (localScreenSharing) {
      final myName = _str(AppSession.I.me['displayName'])
          .ifEmpty(_str(AppSession.I.me['username']));
      _sendDcJson(socketId, {
        'type': 'screen-state',
        'enabled': true,
        'fromName': myName,
        'startedAt': _localShareStartedAt,
      });
      _sendDcJson(socketId, {
        'type': 'screen-quality-state',
        'mode': screenQualityMode.name,
      });
      _sendDcJson(socketId, {
        'type': 'remote-ctrl-state',
        'enabled': localRemoteControlActive,
      });
    }
    if (localSystemAudioActive) {
      _sendDcJson(socketId, {'type': 'screen-audio-state', 'enabled': true});
    }
  }

  void _attachDataChannel(String socketId, RTCDataChannel dc) {
    if (!_current(_scope.epoch) || !_pcs.containsKey(socketId)) {
      unawaited(dc.close()); return;
    }
    final epoch = _scope.epoch;
    _dcs[socketId] = dc;
    var openedOnce = false;
    void handleOpen() {
      if (!_current(epoch) || _dcs[socketId] != dc || openedOnce) return;
      openedOnce = true;
      _onControlDcOpen(socketId);
    }

    dc.onDataChannelState = (state) {
      if (!_current(epoch) || _dcs[socketId] != dc) return;
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        handleOpen();
      }
    };
    // flutter_webrtc 收到远端 didOpenDataChannel 时，dc 初始态就已经是 Open，
    // onDataChannelState 不会再重复触发，必须立即同步一次状态给后加入的观看方！
    if (dc.state == RTCDataChannelState.RTCDataChannelOpen) {
      handleOpen();
    }
    dc.onMessage = (msg) {
      if (!_current(epoch) || _dcs[socketId] != dc) return;
      if (msg.isBinary) return;
      try {
        final data = jsonDecode(msg.text);
        if (data is! Map) return;
        final m = data.map((k, v) => MapEntry(k.toString(), v));
        final type = _str(m['type']);
        if (type == 'video-request') {
          if (localVideoEnabled) {
            Log.i(
              'voice',
              'dc video-request from $socketId → auto-accept (localVideo already ON)',
            );
            _sendDcJson(socketId, {'type': 'video-response', 'accepted': true});
            _sendDcJson(socketId, {'type': 'video-state', 'enabled': true});
            unawaited(setLocalVideo(true));
            return;
          }
          final peerName = peers[socketId]?.name ?? _str(m['fromName']);
          Log.i('voice', 'dc video-request from $socketId ($peerName)');
          _incomingFromPrivateCall = false;
          _incomingPrivateCallId = '';
          _incomingDcPeerSid = socketId;
          incomingVideoPromptName = peerName.isEmpty ? '对方' : peerName;
          incomingVideoPromptId = 'dc_${++_promptSeq}';
          notifyListeners();
        } else if (type == 'video-response') {
          _setVideoInviteOutgoing(false);
          if (m['accepted'] == true) {
            lastMessage = '对方已开启前置视频';
            if (!localVideoEnabled) {
              unawaited(setLocalVideo(true));
            }
          } else {
            final audioOnly = m['audioOnly'] == true;
            lastMessage = audioOnly
                ? '对方选择仅语音聊天，暂不开摄像头'
                : _str(m['reason']).ifEmpty('对方暂未开启视频');
          }
          notifyListeners();
        } else if (type == 'video-state') {
          final enabled = m['enabled'] == true;
          if (enabled) {
            final hasLiveTrack = _remoteVideoStream != null &&
                _remoteVideoStream!.getVideoTracks().isNotEmpty;
            if (hasLiveTrack) {
              remoteRenderer.srcObject = _remoteVideoStream;
              remoteVideoEnabled = true;
              remoteScreenSharing = false;
            }
            _setVideoInviteOutgoing(false);
          } else {
            remoteVideoEnabled = false;
            if (!remoteScreenSharing) {
              remoteRenderer.srcObject = null;
            }
          }
          notifyListeners();
        } else if (type == 'screen-state') {
          final enabled = m['enabled'] == true;
          if (enabled) {
            // 单人独占互斥裁决：若双方毫秒级并发开启，先开者胜（同毫秒按 socketId 字典序）
            if (localScreenSharing) {
              final remoteTs = (m['startedAt'] as num?)?.toInt() ?? 0;
              final mySid = AppSession.I.socket?.id ?? '';
              final remoteWins = (remoteTs > 0 &&
                      _localShareStartedAt > 0 &&
                      remoteTs < _localShareStartedAt) ||
                  (remoteTs == _localShareStartedAt &&
                      socketId.compareTo(mySid) < 0);
              if (!remoteWins) {
                Log.i('voice', 'concurrent screen-share tie-break: local wins');
                final myName = _str(AppSession.I.me['displayName'])
                    .ifEmpty(_str(AppSession.I.me['username']));
                _sendDcJson(socketId, {
                  'type': 'screen-state',
                  'enabled': true,
                  'fromName': myName,
                  'startedAt': _localShareStartedAt,
                });
                return;
              }
              Log.i('voice', 'concurrent screen-share tie-break: remote wins, yielding');
              unawaited(stopScreenShare(notifyPeer: false));
              lastMessage = '对方已抢先开启共享，已切换为观看模式';
            }
            final alreadyWatching = remoteScreenSharing;
            final nextSharer = _str(m['fromName'])
                .ifEmpty(peers[socketId]?.name ?? '对方');
            remoteScreenSharing = true;
            remoteVideoEnabled = false;
            remoteScreenSharerName = nextSharer;
            if (m['remoteCtrl'] is bool) {
              remoteControlAllowed = m['remoteCtrl'] == true;
            }
            final hasLiveTrack = _remoteVideoStream != null &&
                _remoteVideoStream!.getVideoTracks().isNotEmpty;
            if (hasLiveTrack &&
                (!alreadyWatching ||
                    remoteRenderer.srcObject != _remoteVideoStream)) {
              remoteRenderer.srcObject = null;
              remoteRenderer.srcObject = _remoteVideoStream;
            }
            if (_fpsStatsTimer == null) {
              _startFpsStatsMonitor();
            }
            if (!alreadyWatching) {
              _pushRemoteMixGains();
              Log.i('voice', 'remote screen share ON from $remoteScreenSharerName');
            }
          } else {
            remoteScreenSharing = false;
            remoteScreenSharerName = '';
            remoteSystemAudioActive = false;
            remoteControlAllowed = false;
            _stopFpsStatsMonitor();
            unawaited(_stopRemoteAudioPlayback());
            if (!remoteVideoEnabled) {
              _remoteVideoStream = null;
              remoteRenderer.srcObject = null;
            }
            Log.i('voice', 'remote screen share OFF');
          }
          notifyListeners();
        } else if (type == 'screen-audio-state') {
          final enabled = m['enabled'] == true;
          remoteSystemAudioActive = enabled;
          if (!enabled) {
            unawaited(_stopRemoteAudioPlayback());
          }
          notifyListeners();
        } else if (type == 'screen-quality-state') {
          final parsed = parseScreenQualityMode(_str(m['mode']));
          if (parsed != null && screenQualityMode != parsed) {
            screenQualityMode = parsed;
            notifyListeners();
          }
        } else if (type == 'screen-quality-request') {
          final parsed = parseScreenQualityMode(_str(m['mode']));
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (parsed != null &&
              localScreenSharing &&
              (parsed != screenQualityMode) &&
              (nowMs - _lastRemoteQualityReqMs >= 600)) {
            _lastRemoteQualityReqMs = nowMs;
            unawaited(setScreenQualityMode(parsed, fromRemoteRequest: true));
          }
        } else if (type == 'screen-danmaku') {
          final text = _str(m['text']).trim();
          if (text.isNotEmpty) {
            final sender = _str(m['sender'])
                .ifEmpty(peers[socketId]?.name ?? '对方');
            final ts = (m['ts'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch;
            Log.i(
              'voice',
              'recv screen-danmaku from "$sender": "$text" (sharing=$localScreenSharing overlay=$danmakuOverlayEnabled)',
            );
            _screenDanmakuCtrl.add(ScreenDanmakuItem(
              id: ++_screenDanmakuSeq,
              sender: sender,
              text: text,
              fromMe: false,
              sentAtMs: ts,
            ));
            // 共享端收到伴侣弹幕时，通过悬浮窗（未授权则自动降级顶部横幅）实时弹出提示，不归档
            if (localScreenSharing && danmakuOverlayEnabled) {
              unawaited(_showDanmakuOverlay(sender, text));
            }
          }
        } else if (type == 'audio-mix-gain') {
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
            final mg = (m['micGain'] as num?)?.toDouble() ?? 1.0;
            final sg = (m['sysGain'] as num?)?.toDouble() ?? 1.0;
            unawaited(_screenShareCh.invokeMethod<bool>('setMixGains', {
              'micGain': mg.clamp(0.0, 1.6),
              'sysGain': sg.clamp(0.0, 1.6),
            }));
          }
        } else if (type == 'remote-ctrl-state') {
          final allowed = m['enabled'] == true;
          if (remoteControlAllowed != allowed) {
            remoteControlAllowed = allowed;
            Log.i('voice', 'remote-ctrl-state from $socketId → $allowed');
            notifyListeners();
          }
        } else if (type == 'rc-ptr') {
          if (localRemoteControlActive &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) {
            final act = _str(m['a']);
            if (act == 'd' || act == 'm' || act == 'u' || act == 'c') {
              final nx = ((m['x'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
              final ny = ((m['y'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
              unawaited(_screenShareCh.invokeMethod<bool>('remotePointer', {
                'a': act,
                'x': nx,
                'y': ny,
              }));
            }
          }
        } else if (type == 'rc-key') {
          if (localRemoteControlActive &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) {
            final k = _str(m['k']);
            if (_allowedRemoteKeys.contains(k)) {
              unawaited(_screenShareCh.invokeMethod<bool>('remoteKey', {
                'k': k,
              }));
            }
          }
        } else if (type == 'rc-text') {
          if (localRemoteControlActive &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) {
            final text = _str(m['t']);
            if (text.isNotEmpty) {
              final clean =
                  text.length > 200 ? text.substring(0, 200) : text;
              unawaited(_screenShareCh.invokeMethod<bool>('remoteText', {
                't': clean,
              }));
            }
          }
        }
      } catch (_) {}
    };
  }

  void _sendDcVideoRequest(String socketId) {
    final myName = _str(AppSession.I.me['displayName'])
        .ifEmpty(_str(AppSession.I.me['username']));
    _sendDcJson(socketId, {
      'type': 'video-request',
      'fromName': myName,
    });
  }

  void _sendDcJson(String socketId, Map<String, dynamic> payload) {
    if (!_current(_scope.epoch)) return;
    final dc = _dcs[socketId];
    if (dc == null || dc.state != RTCDataChannelState.RTCDataChannelOpen) return;
    try {
      dc.send(RTCDataChannelMessage(jsonEncode(payload)));
    } catch (_) {}
  }

  Future<void> _callPeer(
    String socketId, {
    bool withDataChannel = false,
    bool iceRestart = false,
  }) async {
    final epoch = _scope.epoch;
    if (!_current(epoch) || !peers.containsKey(socketId)) return;
    if (_makingOffer[socketId] == true) {
      _pendingOffer[socketId] = true;
      return;
    }
    _makingOffer[socketId] = true;
    try {
      final pc = await _pcFor(socketId);
      if (!_current(epoch)) return;
      final curDc = _dcs[socketId];
      if (withDataChannel ||
          curDc == null ||
          curDc.state == RTCDataChannelState.RTCDataChannelClosed ||
          curDc.state == RTCDataChannelState.RTCDataChannelClosing) {
        await _ensureDataChannel(socketId, pc);
      }
      final rawOffer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
        if (iceRestart) 'iceRestart': true,
      });
      if (!_current(epoch)) return;
      final offer = RTCSessionDescription(
        boostOpusAudioSdp(
          preferH264VideoSdp(
            rawOffer.sdp ?? '',
          ),
        ),
        rawOffer.type,
      );
      await pc.setLocalDescription(offer);
      final hasMVideo = (offer.sdp ?? '').contains('m=video');
      _sendSignal(epoch, socketId, {
        'description': {'type': offer.type, 'sdp': offer.sdp}
      });
      Log.i(
        'voice',
        'offer → $socketId (video=$localVideoEnabled screen=$localScreenSharing hasMVideo=$hasMVideo iceRestart=$iceRestart)',
      );
    } catch (e) {
      Log.i('voice', 'callPeer failed $socketId: $e');
    } finally {
      if (_current(epoch)) _makingOffer[socketId] = false;
      if (_current(epoch) && _pendingOffer.remove(socketId) == true && peers.containsKey(socketId)) {
        unawaited(_callPeer(socketId));
      }
    }
  }

  Future<void> _onSignal(String from, Map<String, dynamic> m) {
    // 按对端串行化信令处理，防止 offer 与紧随其后的多条 ICE candidate 并发竞争
    final epoch = _scope.epoch;
    final prev = _signalQueues[from] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      if (_current(epoch) && peers.containsKey(from)) await _onSignalImpl(from, m);
    });
    _signalQueues[from] = next;
    next.whenComplete(() {
      if (identical(_signalQueues[from], next)) {
        _signalQueues.remove(from);
      }
    });
    return next;
  }

  Future<void> _onSignalImpl(String from, Map<String, dynamic> m) async {
    try {
      final epoch = _scope.epoch;
      var pc = await _pcFor(from);
      if (!_current(epoch)) return;
      final desc = _map(m['description']);
      if (desc.isNotEmpty) {
        final type = _str(desc['type']);
        final sdp = _str(desc['sdp']);
        if (type.isEmpty || sdp.isEmpty) return;
        final hasMVideo = sdp.contains('m=video');
        if (type == 'offer') {
          final sigState = pc.signalingState;
          final collision = _makingOffer[from] == true ||
              (sigState != null &&
                  sigState != RTCSignalingState.RTCSignalingStateStable);
          if (collision) {
            final mySid = AppSession.I.socket?.id ?? '';
            final polite = mySid.compareTo(from) < 0;
            Log.i(
              'voice',
              'offer glare from $from state=$sigState polite=$polite',
            );
            if (!polite) return;
            try {
              await pc.setLocalDescription(
                RTCSessionDescription('', 'rollback'),
              );
            } catch (e) {
              Log.i('voice', 'rollback failed $from: $e');
              return;
            }
          }
        }
        final remoteSdp = boostOpusAudioSdp(
          preferH264VideoSdp(
            sdp,
          ),
        );
        try {
          await pc.setRemoteDescription(RTCSessionDescription(remoteSdp, type));
        } catch (e) {
          final errText = e.toString();
          if (type == 'offer' && errText.contains('m-lines')) {
            // 跨版本自愈：对端旧版本发来 m-line 顺序冲突的 offer 时，重建干净的 PC 立即接管，绝不黑屏
            Log.i('voice', 'm-line mismatch from $from, rebuilding PC to self-heal');
            final oldPc = _pcs.remove(from);
            _pcCreating.remove(from);
            _pcStates.remove(from);
            _hasRemoteDesc.remove(from);
            _dcs.remove(from);
            _audioDcs.remove(from);
            if (oldPc != null) {
              try {
                await oldPc.close();
              } catch (_) {}
            }
            if (!_current(epoch)) return;
            pc = await _pcFor(from, preAddVideo: false);
            await pc.setRemoteDescription(RTCSessionDescription(remoteSdp, type));
          } else {
            rethrow;
          }
        }
        if (!_current(epoch)) return;
        _hasRemoteDesc[from] = true;
        final queued = _pendingCandidates.remove(from);
        if (queued != null && queued.isNotEmpty) {
          for (final c in queued) {
            try {
              await pc.addCandidate(c);
            } catch (_) {}
          }
        }
        Log.i('voice', 'remote $type ← $from (hasMVideo=$hasMVideo)');
        if (type == 'offer') {
          final rawAnswer = await pc.createAnswer({
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': true,
          });
          final answer = RTCSessionDescription(
            boostOpusAudioSdp(
              preferH264VideoSdp(
                rawAnswer.sdp ?? '',
              ),
            ),
            rawAnswer.type,
          );
          await pc.setLocalDescription(answer);
          final ansMVideo = (answer.sdp ?? '').contains('m=video');
          _sendSignal(epoch, from, {
            'description': {'type': answer.type, 'sdp': answer.sdp}
          });
          Log.i('voice', 'answer → $from (hasMVideo=$ansMVideo)');
        }
        return;
      }
      final cand = _map(m['candidate']);
      if (cand.isNotEmpty) {
        final c = _str(cand['candidate']);
        if (c.isEmpty) return;
        final mid = _str(cand['sdpMid']);
        final iceCand = RTCIceCandidate(
          c,
          mid.isEmpty ? null : mid,
          (cand['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (_hasRemoteDesc[from] != true) {
          _pendingCandidates.putIfAbsent(from, () => []).add(iceCand);
          return;
        }
        if (!_current(epoch)) return;
        await pc.addCandidate(iceCand);
      }
    } catch (e) {
      Log.i('voice', 'onSignal from $from failed: $e');
    }
  }

  void _sendSignal(int epoch, String targetSocketId, Map<String, dynamic> payload) {
    final s = AppSession.I.socket;
    if (s == null || !_current(epoch) || !peers.containsKey(targetSocketId)) return;
    s.emit('voice-signal', {..._scope.envelope, 'targetSocketId': targetSocketId, ...payload});
  }

  Future<void> _disposeLocalVideoStream({MediaStream? expected}) async {
    if (expected != null && !identical(expected, _localVideoStream)) return;
    localRenderer.srcObject = null;
    final stream = _localVideoStream;
    _localVideoStream = null;
    if (stream != null) {
      for (final t in stream.getTracks()) {
        try {
          await t.stop();
        } catch (_) {}
      }
      try {
        await stream.dispose();
      } catch (_) {}
    }
  }

  void _dropPeer(String socketId) {
    _connectTimers.remove(socketId)?.cancel();
    _disconnectTimers.remove(socketId)?.cancel();
    _pcCreating.remove(socketId);
    _signalQueues.remove(socketId);
    _pcStates.remove(socketId);
    _hasRemoteDesc.remove(socketId);
    _pendingCandidates.remove(socketId);
    _dcs.remove(socketId)?.close();
    _audioDcs.remove(socketId)?.close();
    _makingOffer.remove(socketId);
    _pendingOffer.remove(socketId);
    _pcs.remove(socketId)?.close();
    _remoteStreams.remove(socketId);
    peers.remove(socketId);
    if (peers.isEmpty) {
      _cameraGeneration++;
      _stopFpsStatsMonitor();
      if (localVideoEnabled) unawaited(setLocalVideo(false, renegotiate: false));
      remoteVideoEnabled = false;
      remoteScreenSharing = false;
      remoteScreenSharerName = '';
      remoteSystemAudioActive = false;
      remoteControlAllowed = false;
      unawaited(_stopRemoteAudioPlayback());
      remoteRenderer.srcObject = null;
      _remoteVideoStream = null;
      _setVideoInviteOutgoing(false);
      _pendingDcVideoRequest = false;
    }
    notifyListeners();
  }

  Future<void> _teardown() {
    final pending = _cleanup;
    if (pending != null) return pending;
    _scope.invalidate();
    incomingVideoPromptId = null;
    incomingVideoPromptName = '';
    _incomingFromPrivateCall = false;
    _incomingPrivateCallId = '';
    _incomingDcPeerSid = '';
    for (final timer in _connectTimers.values) { timer.cancel(); }
    _connectTimers.clear();
    late final Future<void> work;
    work = _teardownImpl().whenComplete(() {
      if (identical(_cleanup, work)) _cleanup = null;
      notifyListeners();
    });
    _cleanup = work;
    return work;
  }

  Future<void> _teardownImpl() async {
    _cameraGeneration++;
    _stopFpsStatsMonitor();
    _setVideoInviteOutgoing(false);
    try { await _audioStart; } catch (_) {}
    _audioStart = null;
    await _stopLocalSystemAudioCapture();
    await _stopRemoteAudioPlayback();
    await _stopScreenShareNativeService();
    for (final t in _disconnectTimers.values) {
      t.cancel();
    }
    _disconnectTimers.clear();
    _pcCreating.clear();
    _signalQueues.clear();
    _pcStates.clear();
    _hasRemoteDesc.clear();
    _pendingCandidates.clear();
    for (final dc in _dcs.values) {
      try {
        await dc.close();
      } catch (_) {}
    }
    _dcs.clear();
    for (final dc in _audioDcs.values) {
      try {
        await dc.close();
      } catch (_) {}
    }
    _audioDcs.clear();
    _makingOffer.clear();
    _pendingOffer.clear();
    _remoteSysAudioPkts = 0;
    for (final pc in _pcs.values) {
      try {
        await pc.close();
      } catch (_) {}
    }
    _pcs.clear();
    _remoteStreams.clear();
    peers.clear();
    await _disposeLocalVideoStream();
    remoteRenderer.srcObject = null;
    _remoteVideoStream = null;
    final stream = _localStream;
    _localStream = null;
    if (stream != null) {
      for (final t in stream.getTracks()) {
        try {
          await t.stop();
        } catch (_) {}
      }
      try {
        await stream.dispose();
      } catch (_) {}
    }
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await Helper.clearAndroidCommunicationDevice();
      } catch (_) {}
      try {
        await _screenShareCh.invokeMethod<bool>('setMicMuted', {'muted': false});
        await _screenShareCh.invokeMethod<bool>(
          'setMixGains',
          {'micGain': 1.0, 'sysGain': 1.0},
        );
        await _screenShareCh.invokeMethod<bool>('resetAudioMode');
      } catch (_) {}
    }
    _stopFpsStatsMonitor();
    active = false;
    micMuted = false;
    localVideoEnabled = false;
    remoteVideoEnabled = false;
    localScreenSharing = false;
    remoteScreenSharing = false;
    screenShareBusy = false;
    remoteScreenSharerName = '';
    localSystemAudioActive = false;
    remoteSystemAudioActive = false;
    remoteSystemAudioMuted = false;
    remoteControlAllowed = false;
    unawaited(_syncRemoteControlState(notifyPeer: false));
    unawaited(_clearDanmakuOverlay());
    _screenTrackId = '';
    _localShareStartedAt = 0;
    _pendingDcVideoRequest = false;
    _outgoingVideoOnCall = false;
    _autoStartVideoWhenConnected = false;
    _replyAudioOnlyOnDcOpen = false;
    _outgoingCallId = '';
  }

  // ============================================================
  //  工具
  // ============================================================
  Future<Map<String, dynamic>> _ack(
      String event, Map<String, dynamic> payload) async {
    final s = AppSession.I.socket;
    if (s == null || !_current(_scope.epoch)) {
      return {'success': false, 'message': '未连接到服务器'};
    }
    final epoch = _scope.epoch;
    final done = Completer<Map<String, dynamic>>();
    s.emitWithAck(event, {...payload, ..._scope.envelope}, ack: (resp) {
      if (!_current(epoch)) {
        if (!done.isCompleted) done.complete({'success': false, 'message': '音视频会话已结束'});
        return;
      }
      if (!done.isCompleted) done.complete(_map(resp));
    });
    return done.future.timeout(const Duration(seconds: 20),
        onTimeout: () => {'success': false, 'message': '服务器无响应'});
  }

  static Map<String, dynamic> _map(dynamic d) {
    if (d is Map) return d.map((k, v) => MapEntry(k.toString(), v));
    if (d is String && d.isNotEmpty) {
      try {
        final v = jsonDecode(d);
        if (v is Map) return v.map((k, v2) => MapEntry(k.toString(), v2));
      } catch (_) {}
    }
    return {};
  }

  static List<Map<String, dynamic>> _list(dynamic d) {
    if (d is! List) return const [];
    return d.map(_map).where((e) => e.isNotEmpty).toList();
  }

  static String _str(dynamic d) => d == null ? '' : d.toString();

  static String _displayName(Map<String, dynamic> u) {
    final n = _str(u['displayName']);
    if (n.isNotEmpty) return n;
    final nick = _str(u['nickname']);
    if (nick.isNotEmpty) return nick;
    return _str(u['username']);
  }
}

extension _EmptyStr on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

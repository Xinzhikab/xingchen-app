import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'session.dart';
import 'log.dart';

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
class VoiceService extends ChangeNotifier {
  VoiceService._();
  static final VoiceService I = VoiceService._();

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
    if (!_listeningSession) {
      _listeningSession = true;
      AppSession.I.addListener(bind);
    }
    final s = AppSession.I.socket;
    final gen = AppSession.I.socketGeneration;
    if (s == null || (identical(s, _boundSocket) && _boundSocketGen == gen)) {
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
      final peer = _map(_map(d)['peer']);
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
      final sid = _str(_map(d)['socketId']);
      if (sid.isEmpty) return;
      Log.i('voice', 'peer-left $sid');
      _dropPeer(sid);
    });

    s.on('voice-signal', (d) {
      final m = _map(d);
      final from = _str(m['fromSocketId']);
      if (from.isEmpty) return;
      _onSignal(from, m);
    });

    s.on('voice-call-incoming', (d) {
      final m = _map(d);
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
      final m = _map(d);
      final callId = _str(m['callId']);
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
        Log.i('voice', 'call-resolved rejected: $lastMessage');
        notifyListeners();
        return;
      }
      if (callId.isNotEmpty && _cancelledCallIds.remove(callId)) {
        Log.i('voice', 'ignore resolved cancelled call $callId');
        unawaited(_ack('voice-leave', {}).then((_) => _teardown()));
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
          await _ensureLocalStream();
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
          await _ensureLocalStream();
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
    if (busy || active) return;
    busy = true;
    lastMessage = '';
    notifyListeners();
    try {
      final ok = await _ensureLocalStream();
      if (!ok) {
        lastMessage = '没有麦克风权限，无法加入语音';
        return;
      }
      // 边看片边聊：必须外放，否则听不到影片声音
      try {
        await Helper.setSpeakerphoneOn(true);
      } catch (e) {
        Log.i('voice', 'speakerphone failed: $e');
      }
      final resp = await _ack('voice-room-join', {});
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
    await _ack('voice-leave', {});
    await _teardown();
    lastMessage = '已退出语音';
    notifyListeners();
  }

  /// 发起前置摄像头视频通话请求：必须由对方同意弹窗后才开启对方的摄像头。
  Future<bool> requestVideoCall({String partnerUsername = ''}) async {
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
    if (!micOk) {
      lastMessage = '需要麦克风权限才能发起通话';
      notifyListeners();
      return false;
    }
    try {
      await Helper.setSpeakerphoneOn(true);
    } catch (_) {}

    final target = partnerUsername.trim();
    Log.i(
      'voice',
      'requestVideoCall target="$target" active=$active peers=${peers.length} localVideo=$localVideoEnabled',
    );
    if (target.isNotEmpty) {
      _outgoingVideoOnCall = true;
      final resp = await _ack('voice-call', {'username': target});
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
      // 对方已经在全麦里等我们 → 自动加入全麦并通过 DataChannel 发请求；
      // 若进全麦后发现 peers 仍为空（对方其实卡在旧私聊/已离开），立刻退出空全麦并取消等待，
      // 避免界面空转 35 秒「等待确认…」。
      if (err.contains('正在其他语音')) {
        _setVideoInviteOutgoing(true);
        _pendingDcVideoRequest = true;
        notifyListeners();
        await join();
        if (!active || peers.isEmpty) {
          _setVideoInviteOutgoing(false);
          _pendingDcVideoRequest = false;
          if (active) {
            await leave();
          }
          lastMessage = '对方语音状态未就绪，请稍后再试';
          notifyListeners();
          return false;
        }
        return true;
      }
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
        if (!micOk) {
          await _ack('voice-call-response', {'callId': callId, 'accepted': false});
          lastMessage = '没有麦克风权限，无法接听';
          notifyListeners();
          return;
        }
        try {
          await Helper.setSpeakerphoneOn(true);
        } catch (_) {}
        if (acceptVideo) {
          // 必须在回传 accepted=true 之前打开前置摄像头，否则对端 offer 先到、
          // 本端 answer 先发出时还没有视频轨，导致双方黑屏/单向无画面。
          final camOk = await setLocalVideo(true, renegotiate: false);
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
      final resp = await _ack('voice-call-response', {
        'callId': callId,
        'accepted': acceptCall,
      });
      if (acceptCall && resp['success'] != true) {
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
    final prev = _videoOpLock;
    final completer = Completer<bool>();
    _videoOpLock = completer.future;
    try {
      if (prev != null) {
        await prev.catchError((_) => false);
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
    await ensureRenderers();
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
        _sendDcJson(entry.key, {'type': 'video-state', 'enabled': true});
      }
      notifyListeners();
      return true;
    }

    // 开启前置摄像头（若尚未加入语音，至少先拿麦克风）
    await _ensureLocalStream();
    try {
      await _disposeLocalVideoStream();
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': cameraFront ? 'user' : 'environment',
          'width': {'ideal': 480},
          'height': {'ideal': 640},
          'frameRate': {'ideal': 15},
        },
      });
      _localVideoStream = stream;
      localRenderer.srcObject = stream;
      final vTracks = stream.getVideoTracks();
      if (vTracks.isEmpty) {
        await _disposeLocalVideoStream();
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
        _sendDcJson(entry.key, {'type': 'video-state', 'enabled': true});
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

  /// 本端麦克风静音（不影响听到对方）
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
  Future<bool> _ensureLocalStream() async {
    if (_localStream != null) return true;
    try {
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      Log.i('voice', 'local stream ready');
      return true;
    } catch (e) {
      Log.i('voice', 'getUserMedia failed: $e');
      return false;
    }
  }

  Future<RTCPeerConnection> _pcFor(String socketId) async {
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

    final pc = await createPeerConnection({
      'iceServers': _iceServers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    });
    _pcs[socketId] = pc;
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
      }
    }

    pc.onDataChannel = (dc) => _attachDataChannel(socketId, dc);

    pc.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      _sendSignal(socketId, {
        'candidate': {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        }
      });
    };

    pc.onTrack = (event) async {
      final stream = event.streams.isNotEmpty ? event.streams.first : null;
      if (event.track.kind == 'video') {
        await ensureRenderers();
        if (stream != null) {
          _remoteVideoStream = stream;
          remoteRenderer.srcObject = stream;
        } else {
          final ms = _remoteVideoStream ??
              await createLocalMediaStream('remote_video_$socketId');
          await ms.addTrack(event.track);
          _remoteVideoStream = ms;
          remoteRenderer.srcObject = ms;
        }
        remoteVideoEnabled = true;
        _setVideoInviteOutgoing(false);
        Log.i('voice', 'remote video track from $socketId');
        notifyListeners();
        return;
      }
      if (stream == null) return;
      _remoteStreams[socketId] = stream;
      final p = peers[socketId];
      if (p != null) p.connected = true;
      Log.i('voice', 'remote track from $socketId');
      notifyListeners();
    };

    pc.onRemoveTrack = (stream, track) {
      if (track.kind == 'video') {
        remoteVideoEnabled = false;
        remoteRenderer.srcObject = null;
        notifyListeners();
      }
    };

    pc.onConnectionState = (state) {
      Log.i('voice', 'pc $socketId → $state');
      if (_pcs[socketId] != pc) return;
      _pcStates[socketId] = state;
      final p = peers[socketId];
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _disconnectTimers.remove(socketId)?.cancel();
        if (p != null) p.connected = true;
        notifyListeners();
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        if (p != null) p.connected = false;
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
        _dropPeer(socketId);
      }
    };

    return pc;
  }

  Future<void> _ensureDataChannel(String socketId, RTCPeerConnection pc) async {
    if (_dcs[socketId] != null) return;
    try {
      final dc = await pc.createDataChannel(
        'sw-video-ctrl',
        RTCDataChannelInit()..ordered = true,
      );
      _attachDataChannel(socketId, dc);
    } catch (e) {
      Log.i('voice', 'createDataChannel failed: $e');
    }
  }

  void _attachDataChannel(String socketId, RTCDataChannel dc) {
    _dcs[socketId] = dc;
    dc.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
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
      }
    };
    dc.onMessage = (msg) {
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
            }
            _setVideoInviteOutgoing(false);
          } else {
            remoteVideoEnabled = false;
            remoteRenderer.srcObject = null;
          }
          notifyListeners();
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
    if (_makingOffer[socketId] == true) return;
    _makingOffer[socketId] = true;
    try {
      final pc = await _pcFor(socketId);
      if (withDataChannel) {
        await _ensureDataChannel(socketId, pc);
      }
      final offer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
        if (iceRestart) 'iceRestart': true,
      });
      await pc.setLocalDescription(offer);
      final hasMVideo = (offer.sdp ?? '').contains('m=video');
      _sendSignal(socketId, {
        'description': {'type': offer.type, 'sdp': offer.sdp}
      });
      Log.i(
        'voice',
        'offer → $socketId (video=$localVideoEnabled hasMVideo=$hasMVideo iceRestart=$iceRestart)',
      );
    } catch (e) {
      Log.i('voice', 'callPeer failed $socketId: $e');
    } finally {
      _makingOffer[socketId] = false;
    }
  }

  Future<void> _onSignal(String from, Map<String, dynamic> m) async {
    try {
      final pc = await _pcFor(from);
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
        await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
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
          final answer = await pc.createAnswer({
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': true,
          });
          await pc.setLocalDescription(answer);
          final ansMVideo = (answer.sdp ?? '').contains('m=video');
          _sendSignal(from, {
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
        await pc.addCandidate(iceCand);
      }
    } catch (e) {
      Log.i('voice', 'onSignal from $from failed: $e');
    }
  }

  void _sendSignal(String targetSocketId, Map<String, dynamic> payload) {
    final s = AppSession.I.socket;
    if (s == null || !s.connected) return;
    s.emit('voice-signal', {'targetSocketId': targetSocketId, ...payload});
  }

  Future<void> _disposeLocalVideoStream() async {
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
    _disconnectTimers.remove(socketId)?.cancel();
    _pcStates.remove(socketId);
    _hasRemoteDesc.remove(socketId);
    _pendingCandidates.remove(socketId);
    _dcs.remove(socketId)?.close();
    _makingOffer.remove(socketId);
    _pcs.remove(socketId)?.close();
    _remoteStreams.remove(socketId);
    peers.remove(socketId);
    if (peers.isEmpty) {
      remoteVideoEnabled = false;
      remoteRenderer.srcObject = null;
      _remoteVideoStream = null;
      _setVideoInviteOutgoing(false);
      _pendingDcVideoRequest = false;
    }
    notifyListeners();
  }

  Future<void> _teardown() async {
    _setVideoInviteOutgoing(false);
    for (final t in _disconnectTimers.values) {
      t.cancel();
    }
    _disconnectTimers.clear();
    _pcStates.clear();
    _hasRemoteDesc.clear();
    _pendingCandidates.clear();
    for (final dc in _dcs.values) {
      try {
        await dc.close();
      } catch (_) {}
    }
    _dcs.clear();
    _makingOffer.clear();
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
    active = false;
    micMuted = false;
    localVideoEnabled = false;
    remoteVideoEnabled = false;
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
    if (s == null || !s.connected) {
      return {'success': false, 'message': '未连接到服务器'};
    }
    final done = Completer<Map<String, dynamic>>();
    s.emitWithAck(event, payload, ack: (resp) {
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

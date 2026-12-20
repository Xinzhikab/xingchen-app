import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:gal/gal.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../log.dart';
import '../library_sources_session.dart';
import '../player/source_versions.dart';
import '../voice.dart';
import '../player/danmaku_sticker_store.dart';
import '../player/live_danmaku_client.dart';
import '../player/live_shield_sheet.dart';
import 'player/player_page.dart';
import '../player/player_settings_panel.dart';
import '../player/sleep_timer_picker.dart';
import '../player/screenshot_watermark.dart';
import '../player/player_subtitle_sheets.dart';
import '../player/video_call_overlay.dart';
import '../player/video_scale_mode.dart';
import '../player/player_tuning.dart';
import '../player/player_interaction_surface.dart';
import '../player/player_gesture_preferences.dart';
import '../player/player_room_danmaku_preferences.dart';
import '../player/player_room_layout.dart';
import '../player/player_chat_display.dart';
import '../player/player_platform_stream.dart';
import '../player/player_resume_intent.dart';
import '../player/player_change_vote_panel.dart';
import '../player/player_room_policy.dart';
import '../player/player_source_playback.dart';
import '../player/playable_source.dart';
import '../player/player_direct_ranges.dart';
import '../player/player_local_measurements.dart';
import '../player/player_playback_target.dart';
import '../player/player_audio_selection.dart';
import '../player/player_official_content.dart';
import '../platform_content_open.dart';
import '../source_v2.dart';
import '../platform_stream.dart';
import '../app_theme_color.dart';
import '../home_tab.dart';
import '../hongguo_api.dart';
import '../hongguo_prefetch.dart';
import '../library_meta.dart';
import '../live_service.dart';
import '../pip_service.dart';
import '../quark_cache.dart';
import '../session.dart';
import '../voice_note_service.dart';
import '../subtitle_service.dart';
import '../theme.dart';
import '../widgets.dart';
import 'admin.dart';
import 'live.dart';
import 'media_archive.dart';
import '../ui_tuning.dart';

class RoomScreen extends StatefulWidget {
  const RoomScreen({
    super.key,
    this.entry = 'unknown',
    this.resumeSeconds = 0,
    this.resumeKey = '',
    this.streamResolver,
    this.localMeasurements,
    this.measurementRoomRun,
    this.measurementReceiver = false,
    this.officialContentOpener,
  });

  final String entry;
  final double resumeSeconds;
  final String resumeKey;
  final PlatformStreamResolver? streamResolver;
  final PlayerLocalMeasurements? localMeasurements;
  final Object? measurementRoomRun;
  final bool measurementReceiver;
  final OfficialContentOpener? officialContentOpener;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> with WidgetsBindingObserver {
  static int _nextInstId = 0;
  static int _aliveCount = 0;
  late final int _instId;

  final _input = TextEditingController();
  _Mp? _vc;
  _Mp? _retainedSourcePlayer;
  DirectRanges? _ranges;
  bool _lowMemory = false;
  Object? _rangeRetryScope;
  Object? _softwareScope;
  Object get _decoderScope => (_currentPlatformIdentity(),
      AppSession.I.selectionVersion, _versions.current);
  Future<void> _playerOpenQueue = Future<void>.value();
  final _versions = SourceVersions();
  int _choiceEpoch = 0;
  late final _sourcePlayback = PlayerSourcePlayback(
    resolve: (id) async {
      final session = _currentPlatformIdentity();
      final timer = Stopwatch()..start();
      final r = await AppSession.I.sourceV2Post('resolve', body: {'resourceId': id});
      if (mounted && session == _currentPlatformIdentity() && id == _versions.current && r['success'] == true) {
        _versions.latency[id] = timer.elapsedMilliseconds;
      }
      return r;
    },
    roomFileTicket: _roomFileTicket,
    invalidate: () {
      _loadSeq++;
      _stallDeadline?.cancel();
      _ranges?.close();
      _ranges = null;
    },
    suspend: () {
      _retainedSourcePlayer = _vc;
      _vc = null;
      unawaited(_retainedSourcePlayer?.pause());
      if (mounted) setState(() {});
    },
    stop: () {
      final old = _vc;
      final retained = _retainedSourcePlayer;
      _vc = null;
      _retainedSourcePlayer = null;
      _loadingKey = null;
      _loadedSourceKey = '';
      if (old != null) {
        if (mounted) setState(() {});
        unawaited(Future<void>.delayed(const Duration(milliseconds: 32),
            () => _safeDisposePlayer(old.player, old)));
      }
      if (retained != null && !identical(retained, old)) {
        unawaited(_safeDisposePlayer(retained.player, retained));
      }
    },
    open: (authorization, live, position, current) async {
      if (!current()) return false;
      final s = AppSession.I;
      final source = PlayableSource.authorized(authorization, live: live);
      final seq = _loadSeq;
      final scope = _decoderScope;
      final provider = source.canUseRanges && Platform.isAndroid;
      final key = 'source-v2:${_versions.current}:${s.selectionVersion}';
      bool valid() => mounted && current() && seq == _loadSeq && scope == _decoderScope;
      Future<bool> play(PlayableSource input) => _openPlayer(input, key,
          seq, recoveryPosition: position,
          decoder: provider ? (_softwareScope == scope ? 'no' : 'mediacodec-copy') : null);
      if (provider && scope == _rangeRetryScope) {
        _rangeRetryScope = null;
        final reader = _ranges = DirectRanges();
        if (_lowMemory) reader.reduceMemory();
        final local = await reader.prepare(Uri.parse(source.url));
        if (local != null && valid()) {
          Log.event(Diag.playerRangeStart, id: seq);
          if (await play(source.relay(local)) && valid() && !reader.failed) return true;
        }
        reader.close();
        if (identical(_ranges, reader)) _ranges = null;
        if (!valid()) return false;
        Log.event(Diag.playerRangeFallback, id: seq);
      }
      return valid() && await play(source);
    },
  );
  String _platformIdentity = '';

  Future<SourceRoomFileAuthorization?> _roomFileTicket(String fileId) async {
    final s = AppSession.I;
    final identity = _currentPlatformIdentity();
    final ticket = await s.mediaTicket(fileId);
    if (!mounted || identity != _currentPlatformIdentity() || ticket['success'] != true) return null;
    final url = Uri.tryParse((ticket['url'] ?? '').toString());
    final expiry = ticket['expiresAt'];
    if (url == null || expiry is! int) return null;
    return SourceRoomFileAuthorization(url, DateTime.fromMillisecondsSinceEpoch(expiry));
  }
  Map<String, dynamic>? _receivedPlayback;
  final _playbackReceiptClock = Stopwatch();
  final _playbackSeekTracker = PlayerPlaybackSeekTracker();
  int? _reportedPastEndLoad;
  final _stallWatch = PlaybackStallWatch();
  final _stallClock = Stopwatch()..start();
  Timer? _stallDeadline;
  bool _showBufferRetry = false;

  void _checkStall(_Mp vc, bool waiting) {
    _stallDeadline?.cancel();
    final session = AppSession.I;
    final key = (_loadSeq, _playbackOperation(session));
    _showBufferRetry = _stallWatch.update(
      key, _stallClock.elapsed, vc.position, waiting,
      active: session.localChatHistory && _sourcePlayback.ready && !_seeking &&
          !_isLivePlaying && session.playback['isPlaying'] == true,
    );
    final delay = _stallWatch.retryAfter;
    final recoverable = vc.decoder != null || vc.hlsVod;
    if (delay != null && recoverable) {
      _stallDeadline = Timer(delay, () {
        if (!mounted || !identical(vc, _vc) ||
            key != (_loadSeq, _playbackOperation(AppSession.I))) {
          return;
        }
        _checkStall(vc, vc.value.isBuffering);
      });
    }
    if (_ranges?.failed == true && _sourcePlayback.ready && session.connected) {
      Log.event(Diag.playerRangeFallback, id: _loadSeq);
      unawaited(_syncNewServerMedia(recover: true, retry: true));
    } else if (_showBufferRetry && recoverable && session.connected &&
        !_audioOnly && _stallWatch.takeAutomaticRetry(_decoderScope)) {
      _showBufferRetry = false;
      Log.event(Diag.playerStallRetry, id: _loadSeq);
      if (vc.hlsVod) {
        unawaited(_syncNewServerMedia(recover: true, retry: true,
            failed: _sourcePlayback.recovery() == PlaybackRecovery.fallback));
      } else {
        unawaited(_recoverStarvedSource());
      }
    }
  }

  Object _playbackOperation(AppSession s) => (_currentPlatformIdentity(),
      s.selectionVersion, s.playback['revision'], s.playback['operationId']);

  void _markPlaybackReceipt() {
    final snapshot = AppSession.I.playback;
    if (!identical(_receivedPlayback, snapshot)) {
      _receivedPlayback = snapshot;
      _playbackReceiptClock..reset()..start();
    }
  }
  final _fallbackOfficialOpener = OfficialContentOpener.forDevice();
  OfficialContentOpener get _officialOpener => widget.officialContentOpener ?? _fallbackOfficialOpener;

  void _beginLocalMeasurement(String operation) {
    final scope = widget.measurementRoomRun;
    if (scope != null) widget.localMeasurements?.begin(operation, scope);
  }

  int? _peerMeasurement() {
    final scope = widget.measurementRoomRun;
    final operation = AppSession.I.playback['operationId'];
    if (!widget.measurementReceiver || scope == null || operation is! String) {
      return null;
    }
    return widget.localMeasurements?.peerState(operation, scope);
  }

  String _currentPlatformIdentity() {
    final s = AppSession.I;
    return '${s.baseUrl}|${s.me['id'] ?? s.me['username']}|'
        '${s.roomState['id'] ?? s.roomState['roomId']}|${s.roomGeneration}|${s.connected}|${s.socket?.id}';
  }
  /// libmpv 日志订阅，切换源时需要释放
  final List<StreamSubscription> _mpvSubs = [];
  /// 正在加载的 sourceKey，防止并发加载产生多个 Player 实例（双声根源）
  String? _loadingKey;
  /// 加载代次：每次发起加载自增，异步结果回来时代次不符即丢弃
  int _loadSeq = 0;
  /// 已加载的「文件 + 清晰度」组合，清晰度变化时触发重新选源
  String _loadedSourceKey = '';
  /// 首页/历史续播带过来的待恢复进度（秒）
  double? _pendingResumeSec;
  String _pendingResumeKey = '';
  DateTime? _pendingResumeAt;
  bool _resumeInFlight = false;
  /// 当前正在播放的媒体历史 fileId、最近有效进度与续播 seek 保护窗口：
  /// 防止刚执行完 resume seek 时 mpv position 异步流仍停在 0s 把原进度洗白，
  /// 也确保退出房间/切集释放旧播放器前能准确补报旧集的最终进度。
  String _activeReportFileId = '';
  double _lastKnownPositionSec = 0.0;
  double? _activeResumeTargetSec;
  DateTime? _activeResumeAt;
  String _archivedFileId = '';
  String _watchSessionId = '';
  String _skippedIntroKey = '';
  String _skippedOutroKey = '';
  List<Map<String, dynamic>> _archiveReplayDanmaku = const [];
  final Set<String> _replayedArchiveIds = {};
  double _lastReplayPosSec = 0;
  bool _recordingVoice = false;
  bool _sendingVoice = false;
  int _recordSec = 0;
  Timer? _recordTimer;

  /// 上一次已初始化视频的有效宽高比与竖屏标记：
  /// 红果短剧切集期间 _vc 会短暂置空约 0.3s，若直接退回 16:9，
  /// 播放器高度会从 421.9 塌陷到 241.9 再弹回，把下方聊天栏顶跳 180px。
  double? _lastVideoAspectRatio;
  bool _lastVideoVertical = false;

  /// 当前视频是否为竖屏画面（如红果 9:16 短剧）；切集加载期间沿用上一次有效方向占位
  bool get _isVerticalVideo {
    final vc = _vc;
    final initialized = vc != null && vc.value.isInitialized;
    final currentAr = initialized ? vc.value.aspectRatio : 0.0;
    final switching =
        _busyMedia || _loadingKey != null || _loadedSourceKey.isNotEmpty;
    final pendingKey =
        _loadingKey ?? _loadedSourceKey;
    return resolveEffectiveVideoVertical(
      initialized: initialized,
      currentAspectRatio: currentAr,
      lastValidAspectRatio: _lastVideoAspectRatio,
      lastValidVertical: _lastVideoVertical,
      isSwitchingOrLoading: switching,
      pendingSourceKey: pendingKey,
    );
  }

  /// 当前生效的视频宽高比（加载占位期间沿用上一次有效宽高比）
  double get _effectiveAspectRatio {
    final vc = _vc;
    final initialized = vc != null && vc.value.isInitialized;
    final currentAr = initialized ? vc.value.aspectRatio : 0.0;
    final switching =
        _busyMedia || _loadingKey != null || _loadedSourceKey.isNotEmpty;
    final pendingKey =
        _loadingKey ?? _loadedSourceKey;
    return resolveEffectiveAspectRatio(
      initialized: initialized,
      currentAspectRatio: currentAr,
      lastValidAspectRatio: _lastVideoAspectRatio,
      isSwitchingOrLoading: switching,
      pendingSourceKey: pendingKey,
    );
  }
  /// 每个 fileId 上次主动补直链的时间，防止重复换链。
  /// 夸克直链约 3 小时过期，所以超过 10 分钟允许再换。
  final Map<String, DateTime> _relinkAt = {};
  int _tab = 0; // 0 聊天 / 1 片库 / 2 设置
  Timer? _ticker;
  bool _seeking = false;
  double _seekPreview = 0;
  bool _busyMedia = false;

  // ---- 一起看直播（独立通道状态）----
  LiveRoomInfo? _liveRoom;
  LivePlayResult? _livePlay;
  String _liveQualityKey = '';
  LiveDanmakuClient? _liveDanmakuClient;
  final List<LiveDanmakuMessage> _liveDanmakuFeed = [];
  final ScrollController _liveDanmakuScroll = ScrollController();
  bool _liveDanmakuTab = false;
  String _liveDanmakuStatus = '';
  bool get _isLivePlaying =>
      AppSession.I.localChatHistory ? AppSession.I.playback['isLive'] == true :
      _loadedSourceKey.startsWith('live:') || AppSession.I.isLivePlayback;

  // ---- 弹幕（把聊天消息飘过画面，双向实时可见）----
  final _roomDanmakuPreferences = RoomDanmakuPreferences();
  bool get _danmakuOn => _roomDanmakuPreferences.enabled;
  void _onRoomDanmakuChanged() {
    _flying.clear();
    _chatSeen = AppSession.I.chat.length;
    _danmakuSeen = AppSession.I.danmaku.length;
    if (mounted) setState(() {});
  }
  Future<void> _setRoomDanmaku(bool enabled) async {
    try { await _roomDanmakuPreferences.setEnabled(enabled); }
    catch (_) { if (mounted) _toast('聊天飘屏设置未保存，请重试'); }
  }
  int _chatSeen = 0;
  int _danmakuSeen = 0;
  /// 上次发送弹幕选的颜色，下次打开输入框默认沿用
  Color _lastDanmakuColor = Colors.white;

  // ---- 聊天栏自动滚到底 ----
  final ScrollController _chatScroll = ScrollController();
  /// 是否处于贴底状态（true 时新消息、表情包异步解码撑开、视口尺寸变化都会自动贴底）
  bool _chatPinnedToBottom = true;
  /// 用户是否正在手动拖拽聊天列表（拖拽中绝不强抢滚动位置）
  bool _userDraggingChat = false;
  bool _chatPinScheduled = false;
  int _chatSettleGen = 0;
  int _chatScrollSeen = 0;

  /// 全屏/弹幕面板发送成功后服务端 ack 返回的弹幕消息缓存：
  /// 防止仅走 danmaku 通道、重复文案被 3s 窗口误去重、或 chat 刷新后丢失全屏弹幕记录。
  final List<Map<String, dynamic>> _localSyncedDanmaku = [];

  // ---- mpv 日志降噪 & 音频自愈状态 ----
  final MpvLogRateLimiter _mpvLogLimiter = MpvLogRateLimiter();
  final List<DateTime> _mpvUnderrunHits = [];
  final List<DateTime> _mpvImageReaderHits = [];
  bool _lastVoiceJoined = false;
  Timer? _audioRecoveryTimer;
  DateTime? _lastAudioRecoveryAt;
  DateTime? _lastSelfHealAt;

  /// 弹幕可见区域高度（由 _danmakuLayer 的 LayoutBuilder 写入），
  /// 用于在 _pushDanmaku 里按字号算轨道数。
  double _danmakuBoxHeight = 200;

  /// 弹幕可见区域宽度（同上），轨道碰撞检测需要真实屏宽。
  double _danmakuBoxWidth = 360;

  /// 上一次记录的弹幕几何签名，用于抑制 LayoutBuilder 每帧刷日志。
  String _lastDanmakuGeo = '';

  // ---- MD3 控制条新增状态 ----
  bool _muted = false;
  String _mediaInfo = '';

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _vc?.setVolume(_muted ? 0.0 : _volume);
  }

  /// 播放页参数：生成模板文件 / 从文件重载
  Future<void> _showPlayerTuning() async {
    final pt = PlayerTuning.I;
    final exists = pt.hasFile;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('播放页参数',
                style: t(16, w: FontWeight.w800, color: Colors.white)),
            const SizedBox(height: 8),
            SelectableText(pt.filePath,
                style: t(11, color: const Color(0xFF7A7172))),
            const SizedBox(height: 10),
            Text(exists ? '文件已存在' : '文件不存在，点「生成模板」',
                style: t(12, color: exists ? const Color(0xFF8BE9A0) : const Color(0xFFE0A030))),
            const SizedBox(height: 12),
            SelectableText(pt.summary(),
                style: t(12, color: const Color(0xFFB0A8A9), height: 1.6)),
            if (pt.lastError.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('错误: ${pt.lastError}',
                  style: t(11, color: const Color(0xFFF2B8B5))),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () async {
                      await pt.saveTemplate();
                      await pt.load();
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('生成模板'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () async {
                      await pt.load();
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        setState(() {});
                        if (pt.lastError.isNotEmpty) _toast('重载失败');
                      }
                    },
                    child: const Text('重载'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  bool _chatPrimed = false;
  final List<_Flying> _flying = [];
  // 自己刚发的弹幕：本地先上屏，服务端回推的同一条要去重。
  // 必须是队列而不是单槽：连点 4 个表情时单槽会被后一次覆盖，
  // 前 3 个回推挡不住，表现为「表情重复飘」。
  final List<_LocalEcho> _localEchoes = [];
  /// 自己刚发出的图片弹幕回执占位（服务端广播会带上新的随机 imageUrl，用时间窗按条消费）
  final List<DateTime> _localImageEchoes = [];

  /// 已飘过的弹幕指纹，防止同一条经 danmaku / chat 两条通道各飘一次
  final List<String> _danmakuDedup = [];
  Timer? _progressTimer;
  Object? _lastCheckpoint;

  /// 全屏右侧设置面板是否打开
  bool _settingsPanelOpen = false;

  /// 画面尺寸模式（适应/拉伸/铺满/16:9/4:3）—— 直接读写全局偏好
  VideoScaleMode get _scaleMode => AppSession.I.videoScaleMode;

  // ---- 手势播放（参考 Kazumi 的交互设计）----
  double _volume = 1.0;
  double _brightness = 1.0;
  double _videoZoom = 1;
  final _gesturePreferences = PlayerGesturePreferences();
  PlayerInteractionOptions get _interactionOptions => _gesturePreferences.options;
  void _onGesturePreferencesChanged() {
    if (mounted) setState(() {});
  }
  String? _temporaryRateOperation;
  String? _temporaryRateIdentity;
  bool _locked = false;
  bool _autoSync = true;
  final _chatDisplay = ChatDisplayPreferences();
  void _onChatDisplayChanged() {
    if (mounted) setState(() {});
  }
  double _syncThreshold = 3;
  bool _audioOnly = false;
  bool _bgVideoSuspended = false;
  bool _lastAutoPipEnabled = false;
  bool _bgMediaActive = false;
  String _lastBgMediaSig = '';

  // ---- 字幕/音频偏移 & 定时关闭 & A-B 循环 ----
  double _subDelay = 0.0;
  double _audioDelay = 0.0;
  DateTime? _sleepUntil;
  bool _sleepAfterEpisode = false;
  double? _abStart;
  double? _abEnd;
  DateTime? _lastAbJumpAt;

  /// 控件自动隐藏（对照 SyncWe：播放时无操作 3 秒隐藏顶栏与控制条）
  bool _controlsVisible = true;
  Timer? _controlsTimer;

  /// 锁定状态下左侧「解锁」和右侧「截图」两个悬浮钮是否显示。
  /// 锁定后整套控件都不出，只有这两个侧边钮留着；
  /// 点画面在「收起 / 唤出」之间切换，收起后画面彻底干净。
  bool _lockedChipsVisible = true;

  void _startControlsTimer() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (_locked) return;
      // 设置面板开着时不要隐藏控件，否则面板背后突然空了
      if (_settingsPanelOpen) return;
      // 播放中、暂停中都隐藏。
      //
      // 以前要求 isPlaying 才隐藏：暂停状态下控件永远挂在屏幕上，
      // 用户暂停去接个水回来，画面上一直压着一排按钮。
      // 暂停时更需要干净画面（想看那一帧），所以一并收起。
      // 想看进度点一下画面就回来了。
      setState(() => _controlsVisible = false);
    });
  }

  /// 单击 = 显示/隐藏控件切换；双击 = 播放/暂停
  void _handlePlayerTap() {
    if (_locked) {
      // 锁定状态下单击只切换右侧截图钮的显隐（画面更干净）。
      // 左侧解锁钮不受影响、恒显示——它是唯一出口，
      // 一旦跟着收起来用户就锁死在里面了（上一版的 bug）。
      setState(() => _lockedChipsVisible = !_lockedChipsVisible);
      return;
    }
    final next = !_controlsVisible;
    setState(() => _controlsVisible = next);
    if (next) {
      _startControlsTimer();
    } else {
      _controlsTimer?.cancel();
    }
  }

  /// 上一次 ticker 看到的播放状态指纹，用于跳过无谓重建。
  String _lastTickSig = '';

  @override
  void initState() {
    super.initState();
    _chatDisplay.addListener(_onChatDisplayChanged);
    unawaited(_chatDisplay.load());
    _gesturePreferences.addListener(_onGesturePreferencesChanged);
    unawaited(_gesturePreferences.load());
    _roomDanmakuPreferences.addListener(_onRoomDanmakuChanged);
    unawaited(_roomDanmakuPreferences.load());
    _platformIdentity = _currentPlatformIdentity();
    WidgetsBinding.instance.addObserver(this);
    _instId = ++_nextInstId;
    _aliveCount++;
    Log.i('room', 'init inst=#$_instId alive=$_aliveCount entry=${widget.entry}');
    if (!AppSession.I.localChatHistory && widget.resumeSeconds >= 5 && widget.resumeKey.isNotEmpty) {
      _pendingResumeSec = widget.resumeSeconds;
      _pendingResumeKey = widget.resumeKey;
      _pendingResumeAt = DateTime.now();
    }
    AppSession.I.reportInRoom(true);
    AppSession.I.addListener(_onSession);
    _lastVoiceJoined = VoiceService.I.active;
    VoiceService.I.addListener(_onVoiceChanged);
    homeResumeTarget.addListener(_onHomeResumeTarget);
    PipService.I.inPip.addListener(_onPipChanged);
    PipService.I.onMediaAction = _handleMediaControlAction;
    VoiceNoteService.I.playingUrl.addListener(_onVoiceNoteChanged);
    LiveDanmakuPrefs.I.addListener(_onLiveDanmakuPrefsChanged);
    unawaited(LiveDanmakuPrefs.I.ensureLoaded().then((_) {
      if (mounted) {
        _syncLiveDanmakuConnection();
        setState(() {});
      }
    }));
    unawaited(DanmakuStickerStore.I.ensureLoaded());
    // 语音信令绑定（登录已建立 socket 才有意义；bind 内部会判重）
    VoiceService.I.bind();
    _ticker = Timer.periodic(const Duration(milliseconds: 700), (_) {
      // 只在「真的需要重绘」时才 setState。
      //
      // 以前无条件 setState(() {})：每 700ms 重建整个播放页，
      // 而播放页里带着分集面板和集数徽标（要遍历整部剧算季号）。
      // 暂停时画面纹丝不动也照样每秒重建 1.4 次，白烧 CPU → 卡顿。
      //
      // 注意别省过头：位置、时长、缓冲、播放态任一变化都要重绘，
      // 否则暂停时对面 seek 过来，进度条会停在旧位置（上一版的回归）。
      final vc = _vc;
      if (mounted && vc != null) {
        _syncPlaybackServices();
        final v = vc.value;
        if (v.isInitialized && !_isLivePlaying && v.duration > Duration.zero) {
          final pSec = v.position.inMilliseconds / 1000.0;
          if (_activeResumeTargetSec != null && _activeResumeAt != null) {
            final elapsed = DateTime.now().difference(_activeResumeAt!);
            if (pSec >= _activeResumeTargetSec! - 2.0 ||
                elapsed > const Duration(seconds: 6)) {
              _activeResumeTargetSec = null;
              _activeResumeAt = null;
              if (pSec > 0) _lastKnownPositionSec = pSec;
            }
          } else if (pSec > 0) {
            _lastKnownPositionSec = pSec;
          }
        }
        final session = AppSession.I;
        if (session.localChatHistory && _sourcePlayback.ready && !_isLivePlaying &&
            _playbackSeekTracker.sampleProgress(v.position,
                buffering: v.isBuffering || _seeking || !v.isPlaying,
                now: _stallClock.elapsed, rate: v.playbackSpeed)) {
          _applyRemoteState();
        }
        _checkStall(vc, v.isBuffering);
        final sig = '$_showBufferRetry|${v.position.inMilliseconds}|${v.duration.inMilliseconds}'
            '|${v.isPlaying}|${v.isBuffering}|${v.aspectRatio}';
        if (sig != _lastTickSig) {
          _lastTickSig = sig;
          setState(() {});
        }
      }
      _checkSkipIntroOutro();
      _checkSleepTimer();
      _checkAbLoop();
      _pumpArchiveDanmaku();
      _checkAutoNext();
    });
    // 每 10 秒上报观看进度，供「观看历史」续播 + 「我们的记录」统计。
    //
    // 红果的 fileId 是 hongguo:<vid>（不是 remote:xxx），这样历史续播时
    // 才能和红果剧集对上号；夸克用 remote:<quarkPath>（服务端 play-remote 生成）。
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      final vc = _vc;
      if (vc == null || !vc.value.isInitialized) return;
      _reportNow(vc);
    });
    // 聊天栏贴底状态由 NotificationListener<ScrollNotification / ScrollMetricsNotification>
    // 精准区分「用户上滑看历史」与「视口缩放/表情包解码撑开」，避免切集或图片加载时误取消贴底。
    _chatScrollSeen = _mergedChatMessages(AppSession.I).length;
    // 进房首帧直接定位到最新一条，不用手动滑
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 聊天栏贴底：必须单独判断 hasClients。
      //
      // 以前这两件事写在同一个 early return 里：
      //   if (!mounted || !_chatScroll.hasClients) return;
      // 聊天为空时 ListView 不挂 ScrollController，hasClients=false，
      // 于是 _consumeResumeTarget() 永远走不到 —— 这就是
      // 「首页点某部剧，进去还是继续看那部」的根因（日志里 chat=0，
      // 且完全没有 [resume] 续播记录）。
      if (_chatScroll.hasClients) {
        _chatScroll.jumpTo(_chatScroll.position.maxScrollExtent);
      }
      // 首页点了「继续看」→ 这里接手播放。
      // 放在首帧后：房间状态要先同步完，否则远端源拿不到当前房间信息。
      _consumeResumeTarget();
    });
    // 带着续播意图进房时**不要**先 syncMedia。
    //
    // remotePlayback 里还是上一次播的片（就是首页「继续看」那张卡对应的），
    // 先 sync 会立刻把旧片 load 出来；等 postFrame 里的 _consumeResumeTarget
    // 再切，旧片已经加载完了，用户看到的就是「点了别的剧，播的却是继续看那部」。
    //
    // 有续播意图时交给 _consumeResumeTarget 决定播什么；它内部处理完会
    // 通过 playRemote → session 通知 → _onSession → _syncMedia 正常开播。
    if (homeResumeTarget.value == null) {
      _syncMedia();
    }
  }

  void _onVoiceNoteChanged() {
    if (mounted) setState(() {});
  }

  void _onVoiceChanged() {
    if (!mounted) return;
    final joined = VoiceService.I.active;
    if (joined != _lastVoiceJoined) {
      _lastVoiceJoined = joined;
      // 语音/视频通话会切换 Android AudioManager 音频模式（MODE_IN_COMMUNICATION ↔ MODE_NORMAL），
      // 延迟 450ms 触发播放侧音频输出自愈，避免 OpenSL ES 陷入假播放无声状态。
      _scheduleAudioRecovery(
        joined ? 'voice-join' : 'voice-leave',
        delay: const Duration(milliseconds: 450),
      );
    }
    maybeShowIncomingVideoCallDialog(context);
  }

  void _scheduleAudioRecovery(
    String reason, {
    Duration delay = Duration.zero,
  }) {
    _audioRecoveryTimer?.cancel();
    _audioRecoveryTimer = Timer(delay, () {
      if (!mounted) return;
      final mp = _vc;
      if (mp == null || !mp.value.isInitialized) return;
      final now = DateTime.now();
      if (_lastAudioRecoveryAt != null &&
          now.difference(_lastAudioRecoveryAt!) < const Duration(seconds: 2)) {
        return;
      }
      _lastAudioRecoveryAt = now;
      Log.i('player', 'audio self-heal reload reason=$reason playing=${mp.value.isPlaying}');
      unawaited(mp.reloadAudio(muted: _muted, volume: _volume, audioDelay: _audioDelay));
    });
  }

  void _schedulePlaybackSelfHeal(_Mp mp, {required String reason}) {
    if (!mounted || _vc != mp || !mp.value.isInitialized || !mp.value.isPlaying) {
      return;
    }
    final now = DateTime.now();
    if (_lastSelfHealAt != null &&
        now.difference(_lastSelfHealAt!) < const Duration(seconds: 15)) {
      return;
    }
    _lastSelfHealAt = now;
    Log.i('player', 'playback self-heal reason=$reason live=$_isLivePlaying');
    unawaited(() async {
      await mp.reloadAudio(muted: _muted, volume: _volume, audioDelay: _audioDelay);
      if (!mounted || _vc != mp || _isLivePlaying || _seeking) return;
      if (reason == 'av-desync' && mp.value.isPlaying) {
        final pos = mp.position;
        final dur = mp.duration;
        if (dur > const Duration(seconds: 3) &&
            pos > const Duration(seconds: 1) &&
            pos < dur - const Duration(seconds: 2)) {
          try {
            await mp.seekTo(pos);
          } catch (_) {}
        }
      }
    }());
  }

  Future<void> _toggleVoiceRecord() async {
    if (_sendingVoice) return;
    if (_recordingVoice) {
      await _finishVoiceRecord();
      return;
    }
    await VoiceNoteService.I.stopPlay();
    final res = await VoiceNoteService.I.startRecord();
    if (!mounted) return;
    if (!res.ok) {
      _toast(res.needPermission
          ? '请允许麦克风权限后再点一次'
          : (res.error.isEmpty ? '无法启动录音' : res.error));
      return;
    }
    _recordTimer?.cancel();
    setState(() {
      _recordingVoice = true;
      _recordSec = 0;
    });
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_recordingVoice) return;
      setState(() => _recordSec++);
      if (_recordSec >= 59) {
        unawaited(_finishVoiceRecord());
      }
    });
  }

  Future<void> _cancelVoiceRecord() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    if (mounted) setState(() => _recordingVoice = false);
    await VoiceNoteService.I.cancelRecord();
  }

  Future<void> _finishVoiceRecord() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    if (!_recordingVoice) return;
    setState(() => _recordingVoice = false);
    final res = await VoiceNoteService.I.stopRecord();
    if (!mounted) return;
    if (!res.ok || res.path.isEmpty) {
      _toast('录音失败');
      return;
    }
    if (res.durationMs < 600) {
      try {
        await File(res.path).delete();
      } catch (_) {}
      _toast('说话时间太短');
      return;
    }
    setState(() => _sendingVoice = true);
    final resp = await AppSession.I.sendChatVoice(res.path);
    try {
      await File(res.path).delete();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _sendingVoice = false);
    if (resp['success'] != true) {
      _toast((resp['error'] ?? '语音发送失败').toString());
    } else {
      _chatPinnedToBottom = true;
      _scrollChatToBottom(force: true);
    }
  }

  void _onPipChanged() {
    if (PipService.I.inPip.value) {
      _bgMediaActive = false;
      _lastBgMediaSig = '';
      unawaited(PipService.I.stopBgAudio());
    }
    if (mounted) setState(() {});
  }

  void _syncPlaybackServices({bool forceBgUpdate = false}) {
    final vc = _vc;
    final initialized = vc != null && vc.value.isInitialized;
    final isPlaying = vc?.value.isPlaying ?? false;
    final shouldAutoPip = mounted &&
        AppSession.I.autoPip &&
        !_audioOnly &&
        !AppSession.I.backgroundAudioOnly &&
        initialized &&
        isPlaying;
    if (shouldAutoPip != _lastAutoPipEnabled) {
      _lastAutoPipEnabled = shouldAutoPip;
      unawaited(PipService.I.setAutoPip(
        enabled: shouldAutoPip,
        aspectRatio: vc?.value.aspectRatio ?? 16 / 9,
      ));
    }

    // 音乐播放器同款通知栏 & 锁屏媒体控制器：
    // 在前台播放时即提前拉起 MediaPlaybackService（避开 Android 12+/14+ 后台禁止拉起 FGS 限制），
    // 同时让直播与点播在听视频/后台播放时立刻拥有播放/暂停/快进快退/刷新/关闭控制卡片。
    final bgEnabled = _audioOnly ||
        AppSession.I.backgroundAudioOnly ||
        AppSession.I.backgroundPlay;
    final wantBgMedia = mounted &&
        !PipService.I.inPip.value &&
        initialized &&
        bgEnabled &&
        (isPlaying || _bgMediaActive);

    if (wantBgMedia) {
      final isLive = _isLivePlaying;
      final rawTitle = AppSession.I.currentTitle.trim();
      final title = rawTitle.isNotEmpty
          ? rawTitle
          : (isLive ? '正在收听直播' : '星辰正在播放');
      final subtitle = isLive
          ? (isPlaying ? '直播中 · 后台听声音' : '直播已暂停')
          : (isPlaying ? '正在听视频 · 后台音频' : '已暂停');
      final posMs = isLive ? 0 : vc.value.position.inMilliseconds;
      final durMs = isLive ? 0 : vc.value.duration.inMilliseconds;
      // 进度每 5 秒同步一次即可（Android MediaSession 会按 speed 自动推演），避免频繁跨端调用
      final posBucket = posMs ~/ 5000;
      final sig = '$title|$subtitle|$isPlaying|$isLive|$durMs|$posBucket';
      if (forceBgUpdate || !_bgMediaActive || sig != _lastBgMediaSig) {
        final wasActive = _bgMediaActive;
        _bgMediaActive = true;
        _lastBgMediaSig = sig;
        if (!wasActive) {
          unawaited(PipService.I.startBgAudio(
            title,
            subtitle: subtitle,
            isPlaying: isPlaying,
            isLive: isLive,
            positionMs: posMs,
            durationMs: durMs,
          ));
        } else {
          unawaited(PipService.I.updateBgAudio(
            title,
            subtitle: subtitle,
            isPlaying: isPlaying,
            isLive: isLive,
            positionMs: posMs,
            durationMs: durMs,
          ));
        }
      }
    } else if (_bgMediaActive) {
      _bgMediaActive = false;
      _lastBgMediaSig = '';
      unawaited(PipService.I.stopBgAudio());
    }
  }

  void _handleMediaControlAction(String action, int? positionMs) {
    if (!mounted) return;
    final vc = _vc;
    switch (action) {
      case 'toggle':
        unawaited(_togglePlay().then((_) {
          if (mounted) _syncPlaybackServices(forceBgUpdate: true);
        }));
      case 'play':
        if (vc != null && !vc.value.isPlaying) {
          unawaited(_togglePlay().then((_) {
            if (mounted) _syncPlaybackServices(forceBgUpdate: true);
          }));
        }
      case 'pause':
        if (vc != null && vc.value.isPlaying) {
          unawaited(_togglePlay().then((_) {
            if (mounted) _syncPlaybackServices(forceBgUpdate: true);
          }));
        }
      case 'prev':
        if (_isLivePlaying) {
          unawaited(_reloadCurrentLive());
        } else if (vc != null) {
          final target = (vc.value.position.inMilliseconds / 1000.0 - 15.0)
              .clamp(0.0, double.infinity);
          unawaited(_seekTo(target).then((_) {
            if (mounted) _syncPlaybackServices(forceBgUpdate: true);
          }));
        }
      case 'next':
        if (_isLivePlaying) {
          unawaited(_reloadCurrentLive());
        } else if (vc != null) {
          final dur = vc.value.duration.inMilliseconds / 1000.0;
          final target = (vc.value.position.inMilliseconds / 1000.0 + 15.0)
              .clamp(0.0, dur > 0 ? dur : double.infinity);
          unawaited(_seekTo(target).then((_) {
            if (mounted) _syncPlaybackServices(forceBgUpdate: true);
          }));
        }
      case 'seek':
        if (!_isLivePlaying && positionMs != null && positionMs >= 0) {
          unawaited(_seekTo(positionMs / 1000.0).then((_) {
            if (mounted) _syncPlaybackServices(forceBgUpdate: true);
          }));
        }
      case 'close':
        _bgMediaActive = false;
        _lastBgMediaSig = '';
        if (_audioOnly) {
          setState(() => _audioOnly = false);
          if (!_isLivePlaying && vc != null) {
            try {
              final np = vc.player.platform;
              if (np is NativePlayer) {
                unawaited(np.setProperty('vid', 'auto'));
              }
            } catch (_) {}
          }
        }
        if (vc != null && vc.value.isPlaying) {
          unawaited(_togglePlay());
        }
        unawaited(PipService.I.stopBgAudio());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final vc = _vc;
    if (state == AppLifecycleState.paused) {
      if (PipService.I.inPip.value) return;
      final isPlaying = vc?.value.isPlaying ?? false;
      if (isPlaying) {
        if (AppSession.I.backgroundAudioOnly || _audioOnly) {
          // 直播流（HTTP-FLV / HLS）不可动态设置 vid=no，否则 libmpv 无法在不可 seek 的直播流上重新切轨导致卡死断音；
          // 点播片源继续关闭视频解码省电省流，直播流保持流完整 + 前台保活服务与 WakeLock 持续后台出声。
          if (!_audioOnly && !_isLivePlaying && vc != null) {
            _bgVideoSuspended = true;
            try {
              final np = vc.player.platform;
              if (np is NativePlayer) {
                unawaited(np.setProperty('vid', 'no'));
              }
            } catch (_) {}
          }
          Log.i('player',
              '退到后台仅播音频 live=$_isLivePlaying audioOnly=$_audioOnly bgAudioOnly=${AppSession.I.backgroundAudioOnly}');
          _syncPlaybackServices(forceBgUpdate: true);
        } else if (AppSession.I.backgroundPlay) {
          Log.i('player', '退到后台继续播放 live=$_isLivePlaying');
          _syncPlaybackServices(forceBgUpdate: true);
        } else {
          Log.i('player', '退到后台自动暂停（后台播放已关闭）');
          unawaited(vc?.player.pause());
        }
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_bgVideoSuspended) {
        _bgVideoSuspended = false;
        if (!_audioOnly && !_isLivePlaying && vc != null) {
          try {
            final np = vc.player.platform;
            if (np is NativePlayer) {
              unawaited(np.setProperty('vid', 'auto'));
            }
          } catch (_) {}
        }
      }
      _syncPlaybackServices(forceBgUpdate: true);
      if (vc != null && vc.value.isInitialized && vc.value.isPlaying) {
        _scheduleAudioRecovery(
          'app-resumed',
          delay: const Duration(milliseconds: 250),
        );
      }
    }
  }

  Future<void> _toggleAudioOnly() async {
    final next = !_audioOnly;
    setState(() => _audioOnly = next);
    final mp = _vc;
    if (mp != null && !_isLivePlaying) {
      try {
        final np = mp.player.platform;
        if (np is NativePlayer) {
          await np.setProperty('vid', next ? 'no' : 'auto');
        }
      } catch (e) {
        Log.i('player', '切换仅听声音失败: $e');
      }
    }
    _syncPlaybackServices(forceBgUpdate: true);
  }

  Future<void> _enterPiP() async {
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized) {
      _toast('先开始播放再开启画中画');
      return;
    }
    if (!await PipService.I.isSupported()) {
      if (mounted) _toast('当前设备不支持画中画');
      return;
    }
    final ok = await PipService.I.enter(aspectRatio: vc.value.aspectRatio);
    if (!ok && mounted) {
      _toast('未能进入画中画，请检查系统画中画权限');
    }
  }

  void _onHomeResumeTarget() {
    if (!mounted || homeResumeTarget.value == null) return;
    _consumeResumeTarget();
  }

  /// 消费首页传来的续播意图。
  ///
  /// 为什么用「读完就清空」：ValueNotifier 是全局的，不清空的话
  /// 下次手动进房间还会重复触发同一条记录的续播。
  Future<void> _consumeNewServerResume(Map<String, dynamic> target) async {
    final s = AppSession.I;
    final identity = _currentPlatformIdentity();
    final room = (s.roomState['id'] ?? s.roomState['roomId'] ?? '').toString();
    bool current() =>
        mounted && s.localChatHistory && identity == _currentPlatformIdentity();
    final response = await submitRoomResume(
      intent: target,
      roomId: room,
      generation: s.roomGeneration,
      isCurrent: current,
      propose: (candidate, version) => s.proposeSelection(
        candidate,
        selectionVersion: version,
        operationId: s.newOperationId(),
      ),
    );
    if (!current()) return;
    _pendingResumeSec = null;
    _pendingResumeKey = '';
    _pendingResumeAt = null;
    _toast(response['success'] == true ? '已发起换片投票' : '续播记录无效、已过期或换片能力尚未就绪');
    unawaited(_syncMedia());
  }

  void _consumeResumeTarget() {
    final target = homeResumeTarget.value;
    if (target == null) {
      // 没有续播意图 → 正常按房间状态开播
      _syncMedia();
      return;
    }
    homeResumeTarget.value = null;
    if (AppSession.I.localChatHistory) {
      unawaited(_consumeNewServerResume(Map<String, dynamic>.from(target)));
      return;
    }

    final fileId = (target['fileId'] ?? '').toString();
    final source = (target['source'] ?? '').toString();
    final progress = (target['progress'] as num?)?.toDouble() ?? 0;
    final duration = (target['duration'] as num?)?.toDouble() ?? 0;
    if (fileId.isEmpty) {
      _syncMedia();
      return;
    }

    final shouldSeek = progress >= 5.0 &&
        (duration <= 0 ||
            (progress < duration - 5.0 && progress / duration < 0.95));
    void armResume(String key) {
      if (shouldSeek) {
        _pendingResumeSec = progress;
        _pendingResumeKey = key;
        _pendingResumeAt = DateTime.now();
      } else {
        _pendingResumeSec = null;
        _pendingResumeKey = '';
        _pendingResumeAt = null;
      }
    }

    Log.i('resume',
        '首页续播 source="$source" fileId=$fileId 进度=${progress.round()}s '
        '当前房=${AppSession.I.roomState['id']} 文件数=${AppSession.I.files.length}');

    // 红果：从 vid 反查剧和集，走正常播放路径
    if (source == 'hongguo' || fileId.startsWith('hongguo:')) {
      final vid = fileId.startsWith('hongguo:')
          ? fileId.substring('hongguo:'.length)
          : (target['vid'] ?? '').toString();
      final g = _groupByVid(vid);
      if (g != null) {
        final ep = g.episodes
            .where((e) => _episodeVid(e) == vid)
            .firstOrNull;
        if (ep != null) {
          armResume('hongguo:$vid');
          _resumeInFlight = true;
          unawaited(_playHongguoEpisode(AppSession.I, g, ep).whenComplete(() {
            _resumeInFlight = false;
          }));
          return;
        }
      }
      Log.i('resume', '红果：片库里找不到 vid=$vid');
      _toast('片库里找不到这一集');
      // 续播失败也要让房间按现状开播，否则界面一片黑
      _syncMedia();
      return;
    }

    // 夸克远端：直接重新换链播放
    if (source == 'quark' || fileId.startsWith('remote:')) {
      final quarkPath = fileId.startsWith('remote:')
          ? fileId.substring('remote:'.length)
          : (target['quarkPath'] ?? '').toString();
      if (quarkPath.isNotEmpty) {
        Log.i('resume', '夸克：playRemote path=${quarkPath.split('/').last}');
        armResume('remote:$quarkPath');
        _resumeInFlight = true;
        if (mounted) setState(() => _busyMedia = true);
        // 带上完整 playlist 和当前集下标：
        //   不传 playlist → 服务端把房间列表清空，徽标「片库 0」、点不了下一集
        //   不传 index    → 服务端算成 0，片库面板按第 1 集判季（显示第 1 季）
        final list = _playlistFromLibraryFor(quarkPath);
        final idx = _indexOfCurrentInPlaylist(
            list, {'quarkPath': quarkPath, 'name': ''});
        unawaited(AppSession.I
            .playRemote(
          quarkPath: quarkPath,
          name: (target['title'] ?? '').toString(),
          playlist: list,
          index: idx,
        )
            .then((resp) {
          _resumeInFlight = false;
          if (!mounted) return;
          if (resp['success'] != true) {
            _pendingResumeSec = null;
            _pendingResumeKey = '';
            _pendingResumeAt = null;
            setState(() => _busyMedia = false);
            final err = (resp['error'] ?? resp['message'] ?? '').toString();
            Log.i('resume', '夸克续播失败：$err');
            _toast(err.isEmpty ? '视频加载失败' : err);
            return;
          }
          unawaited(_syncMedia());
          final url =
              (AppSession.I.remotePlayback['url'] ?? '').toString().trim();
          if (url.isEmpty && _loadingKey == null) {
            setState(() => _busyMedia = false);
          }
        }));
        return;
      }
      _toast('这条记录缺少片源路径');
      _syncMedia();
      return;
    }

    // 房间本地文件：直接选片。
    // 注意 fileId 是服务端分配的 UUID，只在**原来那个房间**里有效。
    // 如果当前房间不是它所属的，selectFile 会找不到文件——
    // 这就是「点进去是空的」。
    final found = AppSession.I.fileById(fileId);
    Log.i('resume',
        '本地文件：fileId=$fileId 在当前房间${found == null ? "找不到" : "找到"}');
    if (found == null) {
      _toast('这条记录属于别的房间，切过去才能继续看');
      _syncMedia();
      return;
    }
    armResume(fileId);
    unawaited(AppSession.I.selectFile(fileId));
  }

  @override
  void didHaveMemoryPressure() {
    _lowMemory = true;
    _ranges?.reduceMemory();
    final native = _vc?.player.platform;
    if (native is NativePlayer) {
      unawaited(native.setProperty('demuxer-max-bytes', '33554432')
          .catchError((Object _) {}));
      if (_vc?.hlsVod == true) {
        for (final key in ['cache-secs', 'demuxer-readahead-secs']) {
          unawaited(native.setProperty(key, '20').catchError((Object _) {}));
        }
      }
    }
  }

  @override
  void dispose() {
    // Capture the final position before releasing the player and leaving the room.
    final old = _vc;
    if (old != null &&
        old.value.isInitialized &&
        !_isLivePlaying &&
        old.value.duration > Duration.zero) {
      _reportNow(
        old,
        overrideFileId:
            _activeReportFileId.isNotEmpty ? _activeReportFileId : null,
      );
    }
    _roomDanmakuPreferences.removeListener(_onRoomDanmakuChanged);
    _roomDanmakuPreferences.dispose();
    _gesturePreferences.removeListener(_onGesturePreferencesChanged);
    _gesturePreferences.dispose();
    _chatDisplay.removeListener(_onChatDisplayChanged);
    _chatDisplay.dispose();
    _officialOpener.invalidateRoom();
    _sourcePlayback.dispose();
    widget.streamResolver?.invalidateRoom();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(PipService.I.setAutoPip(enabled: false));
    unawaited(PipService.I.stopBgAudio());
    _aliveCount--;
    _loadSeq++;
    Log.i('room', 'dispose inst=#$_instId alive=$_aliveCount entry=${widget.entry}');
    if (_aliveCount <= 0) AppSession.I.reportInRoom(false);
    AppSession.I.removeListener(_onSession);
    VoiceService.I.removeListener(_onVoiceChanged);
    homeResumeTarget.removeListener(_onHomeResumeTarget);
    PipService.I.inPip.removeListener(_onPipChanged);
    if (PipService.I.onMediaAction == _handleMediaControlAction) {
      PipService.I.onMediaAction = null;
    }
    VoiceNoteService.I.playingUrl.removeListener(_onVoiceNoteChanged);
    LiveDanmakuPrefs.I.removeListener(_onLiveDanmakuPrefsChanged);
    unawaited(_liveDanmakuClient?.disconnect());
    _liveDanmakuScroll.dispose();
    _recordTimer?.cancel();
    unawaited(VoiceNoteService.I.cancelRecord());
    unawaited(VoiceNoteService.I.stopPlay());
    _ticker?.cancel();
    _stallDeadline?.cancel();
    _progressTimer?.cancel();
    _audioRecoveryTimer?.cancel();
    for (final sub in _mpvSubs) {
      sub.cancel();
    }
    _mpvSubs.clear();
    if (_fullscreen) {
      unawaited(SystemChrome.setPreferredOrientations([]));
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _vc = null;
    final retained = _retainedSourcePlayer;
    _retainedSourcePlayer = null;
    if (retained != null && !identical(retained, old)) {
      unawaited(_safeDisposePlayer(retained.player, retained));
    }
    if (old != null) {
      unawaited(_safeDisposePlayer(old.player, old));
    }
    _input.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  /// session 变化的「版本指纹」。
  ///
  /// session 的 notifyListeners 频率极高（播放进度、聊天、弹幕、在线状态、
  /// 房间快照……每次都是一条通知）。以前每来一条就无条件 setState 重建
  /// 整个播放页，等于几 Hz 的全页重建 —— 播放页卡顿的主因。
  ///
  /// 这里只把**播放页 UI 真正依赖的字段**编进指纹，指纹没变就不重建。
  String _sessionUiKey = '';
  String _syncDiagKey = '';
  String _lastHgBadgeKey = '';
  int _seenPermNoticeSeq = AppSession.I.permissionNoticeSeq;
  /// 已经提示过「vid 失效」的那个 vid，避免每帧重复提示。
  String _deadVid = '';

  String _computeSessionUiKey(AppSession s) {
    final pb = s.playback;
    final permSig = [
      for (final m in s.memberRows) '${m['username']}:${m['canControl']}'
    ].join(',');
    return [
      s.roomState['id'],
      s.roomState['name'] ?? s.roomState['roomName'],
      s.roomState['activeVote'].toString(),
      s.roomState['ownerUsername'],
      s.roomState['controlLocked'],
      s.myPermissions['control'],
      s.myPermissions['seek'],
      pb['fileId'],
      pb['isPlaying'],
      pb['quality'],
      s.remotePlayback['fileId'],
      s.remotePlayback['quarkPath'],
      s.remotePlayback['name'],
      s.playbackQuality,
      s.files.length,
      s.queue.length,
      s.chat.length,
      s.danmaku.length,
      _localSyncedDanmaku.length,
      s.users.length,
      permSig,
      _fullscreen,
    ].join('|');
  }

  void _onSession() {
    if (!mounted) return;
    final identity = _currentPlatformIdentity();
    if (identity != _platformIdentity) {
      _officialOpener.invalidateRoom();
      _sourcePlayback.clear();
      _playbackSeekTracker.reset();
      _platformIdentity = identity;
      widget.streamResolver?.invalidateRoom();
      ++_loadSeq;
      _resumeInFlight = false;
      _pendingResumeSec = null;
      _pendingResumeKey = '';
      _pendingResumeAt = null;
      _temporaryRateOperation = null;
      _temporaryRateIdentity = null;
      final old = _vc;
      _vc = null;
      unawaited(old?.dispose());
      _liveRoom = null;
      _livePlay = null;
      _loadingKey = null;
      _loadedSourceKey = '';
    }
    final s = AppSession.I;
    _peerMeasurement();
    _markPlaybackReceipt();
    if (s.permissionNoticeSeq != _seenPermNoticeSeq) {
      _seenPermNoticeSeq = s.permissionNoticeSeq;
      if (s.lastPermissionNotice.isNotEmpty) {
        _toast(s.lastPermissionNotice);
      }
    }
    // 只有播放页依赖的东西变了才重建；纯进度通知不重建整页。
    final key = _computeSessionUiKey(s);
    if (key != _sessionUiKey) {
      _sessionUiKey = key;
      setState(() {});
    }
    // 还没消费续播意图时不要 syncMedia：
    // 那时 remotePlayback 里是上一次播的片，先 sync 会把它 load 出来，
    // 等 _consumeResumeTarget 再切就晚了（用户看到播的是继续看那部）。
    if (homeResumeTarget.value == null) {
      _syncMedia();
    }
    // 弹幕/聊天是**副作用**：它们会往 _flying 里塞新条目、滚聊天列表，
    // 这些都不体现在 _computeSessionUiKey 里（弹幕不进 chat 时长度也不变）。
    // 所以这里必须看它们的返回值决定要不要再重建一次，
    // 否则新弹幕上不了屏 —— 这是我上一版为了省重建引入的回归。
    final pumped = _pumpDanmaku();
    _autoScrollChat();
    if (pumped && mounted) setState(() {});
  }

  List<Map<String, dynamic>> _mergedChatMessages(AppSession s) {
    return mergeChatAndDanmakuMessages(
      chatMessages: s.chat,
      danmakuMessages: s.danmaku,
      localSyncedDanmaku: _localSyncedDanmaku,
    );
  }

  void _recordSyncedDanmaku(
    Map<String, dynamic> ackResp, {
    required String fallbackText,
    required Color color,
    required String sender,
    required String senderName,
    bool isImage = false,
  }) {
    final raw = ackResp['message'];
    Map<String, dynamic>? msg;
    if (raw is Map) {
      msg = Map<String, dynamic>.from(raw);
    } else if (fallbackText.isNotEmpty) {
      msg = <String, dynamic>{
        'type': isImage ? 'image' : 'danmaku',
        'channel': 'danmaku',
        'from': sender,
        'fromName': senderName.isNotEmpty ? senderName : sender,
        'text': fallbackText,
        'color': danmakuColorToHex(color),
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };
    }
    if (msg == null) return;
    final id = (msg['id'] ?? '').toString();
    if (id.isNotEmpty &&
        _localSyncedDanmaku.any((e) => (e['id'] ?? '').toString() == id)) {
      return;
    }
    _localSyncedDanmaku.add({
      ...msg,
      'channel': 'danmaku',
    });
    if (_localSyncedDanmaku.length > 100) {
      _localSyncedDanmaku.removeRange(0, _localSyncedDanmaku.length - 100);
    }
  }

  /// 精准跟踪用户是否在看历史：
  /// 仅用户手动上滑才解除贴底；视口高度变化或表情包异步解码导致 maxScrollExtent 变大时，
  /// 绝不误把 _chatPinnedToBottom 置 false。
  bool _onChatScrollNotification(ScrollNotification n) {
    final m = n.metrics;
    final nearBottom = m.pixels >= m.maxScrollExtent - 60;
    if (n is ScrollStartNotification) {
      _userDraggingChat = n.dragDetails != null;
    } else if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null) {
        _userDraggingChat = true;
        if (!nearBottom) {
          _chatPinnedToBottom = false;
        } else {
          _chatPinnedToBottom = true;
        }
      } else if (nearBottom) {
        _chatPinnedToBottom = true;
      }
    } else if (n is UserScrollNotification) {
      if (n.direction == ScrollDirection.forward) {
        // 用户往旧消息方向（顶部）滑动 → 停止自动拽到底部
        _chatPinnedToBottom = false;
      } else if (n.direction == ScrollDirection.idle) {
        _userDraggingChat = false;
        if (nearBottom) _chatPinnedToBottom = true;
      }
    } else if (n is ScrollEndNotification) {
      _userDraggingChat = false;
      if (nearBottom) _chatPinnedToBottom = true;
    }
    return false;
  }

  /// 聊天列表内容高度（表情包异步解码撑开）或视口高度（切集/全屏切换）变化时，
  /// 若原本贴底且用户未拖拽，立即重新贴到底部。
  bool _onChatScrollMetrics(ScrollMetricsNotification n) {
    if (!_chatPinnedToBottom || _userDraggingChat) return false;
    final m = n.metrics;
    if (m.pixels < m.maxScrollExtent - 1.0) {
      _scheduleChatPinToBottom();
    }
    return false;
  }

  void _scheduleChatPinToBottom({bool animate = false}) {
    if (_chatPinScheduled) return;
    _chatPinScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chatPinScheduled = false;
      if (!mounted || !_chatScroll.hasClients) return;
      if (!_chatPinnedToBottom || _userDraggingChat) return;
      final max = _chatScroll.position.maxScrollExtent;
      if ((_chatScroll.offset - max).abs() <= 1.0) return;
      if (animate) {
        _chatScroll.animateTo(
          max,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } else {
        _chatScroll.jumpTo(max);
      }
    });
  }

  /// 发送消息/表情包后的多帧贴底确认：
  /// ListView.builder 末项若为高图/表情包，首帧布局时尚未计入完整高度或刚触发解码，
  /// 连续确认两帧并在图片解码回调 + ScrollMetricsNotification 中持续跟底。
  void _settleChatToBottom({bool animate = true}) {
    final gen = ++_chatSettleGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _chatSettleGen || !_chatScroll.hasClients) return;
      if (!_chatPinnedToBottom || _userDraggingChat) return;
      final max1 = _chatScroll.position.maxScrollExtent;
      if (animate && (_chatScroll.offset - max1).abs() > 1.0) {
        _chatScroll.animateTo(
          max1,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } else if (_chatScroll.offset != max1) {
        _chatScroll.jumpTo(max1);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || gen != _chatSettleGen || !_chatScroll.hasClients) return;
        if (!_chatPinnedToBottom || _userDraggingChat) return;
        final max2 = _chatScroll.position.maxScrollExtent;
        if (_chatScroll.offset < max2 - 1.0) {
          _chatScroll.jumpTo(max2);
        }
      });
    });
  }

  /// 有新消息时滚到底；用户正上滑看历史就不打扰
  void _autoScrollChat() {
    final len = _mergedChatMessages(AppSession.I).length;
    if (len == _chatScrollSeen) return;
    final grew = len > _chatScrollSeen;
    _chatScrollSeen = len;
    if (!grew || !_chatPinnedToBottom || _userDraggingChat) return;
    _settleChatToBottom(animate: false);
  }

  /// 主动滚到底（自己发消息时无视「用户在看历史」的保护）
  void _scrollChatToBottom({bool force = false}) {
    if (force) {
      _chatPinnedToBottom = true;
      _userDraggingChat = false;
    } else if (!_chatPinnedToBottom || _userDraggingChat) {
      return;
    }
    _settleChatToBottom(animate: true);
  }

  /// 把新增的弹幕推上屏。
  ///
  /// 返回 true 表示 _flying 有新条目（调用方需要 setState 让弹幕层重绘）。
  bool _pumpDanmaku() {
    final s = AppSession.I;
    // 首次同步时把已有的历史记为“已读”，否则进房会把历史全飘一遍
    if (!_chatPrimed) {
      _chatPrimed = true;
      _chatSeen = s.chat.length;
      _danmakuSeen = s.danmaku.length;
      Log.i('danmaku', 'primed | dm=${s.danmaku.length} chat=${s.chat.length} '
          'on=$_danmakuOn');
      return false;
    }
    if (!_danmakuOn) {
      _danmakuSeen = s.danmaku.length;
      _chatSeen = s.chat.length;
      return false;
    }
    var added = false;

    // 主路径：服务端 'danmaku' 事件
    if (s.danmaku.length > _danmakuSeen) {
      Log.i('danmaku', 'event +${s.danmaku.length - _danmakuSeen} | flying=${_flying.length}');
      final me = (s.me['username'] ?? '').toString();
      for (var i = _danmakuSeen; i < s.danmaku.length; i++) {
        final m = s.danmaku[i];
        final text = (m['text'] ?? '').toString().trim();
        final imageUrl = (m['imageUrl'] ?? '').toString().trim();
        if (text.isEmpty && imageUrl.isEmpty) continue;
        // 系统公告（如「超级管理员已进入当前房间」）不是用户弹幕。
        // 服务端每次重连都重发一条，混进弹幕流会反复刷屏，这里直接丢弃。
        if (_isSystemDanmaku(m)) {
          Log.i('danmaku', 'skip system | $text');
          continue;
        }
        // 记下去重指纹：服务端会同时把同一条塞进 danmaku 和 chat 两个事件，
        // 只按 _danmakuSeen 推进下标挡不住 chat 兜底路径的重复。
        final fp = _danmakuFingerprint(m, text, imageUrl: imageUrl);
        if (_danmakuDedup.contains(fp)) continue;
        _danmakuDedup.add(fp);
        final sender = (m['sender'] ?? m['from'] ?? m['username'] ?? '').toString();
        if (imageUrl.isNotEmpty) {
          if (sender.isNotEmpty && sender == me && _consumeLocalImageEcho()) {
            continue;
          }
          _pushImageDanmaku(
            imageUrl: s.mediaUrlWithToken(imageUrl),
            caption: text,
            sender: sender,
            color: _parseDanmakuColor(m['color']),
          );
          added = true;
          continue;
        }
        // 自己刚发的已经本地飘过了，服务端回推的同一条跳过
        if (_consumeLocalEcho(text)) continue;
        _pushDanmaku(text, sender: sender, color: _parseDanmakuColor(m['color']));
        added = true;
      }
      _danmakuSeen = s.danmaku.length;
    }

    // 兜底路径：某些服务端把弹幕塞进聊天流（type/channel = danmaku）
    if (s.chat.length > _chatSeen) {
      final me = (s.me['username'] ?? '').toString();
      for (var i = _chatSeen; i < s.chat.length; i++) {
        final m = s.chat[i];
        final kind = (m['type'] ?? m['channel'] ?? '').toString().toLowerCase();
        if (kind != 'danmaku') continue;
        final text = (m['text'] ?? '').toString().trim();
        final imageUrl = (m['imageUrl'] ?? '').toString().trim();
        if (text.isEmpty && imageUrl.isEmpty) continue;
        final fp = _danmakuFingerprint(m, text, imageUrl: imageUrl);
        if (_danmakuDedup.contains(fp)) continue;
        _danmakuDedup.add(fp);
        final sender = (m['sender'] ?? m['from'] ?? m['username'] ?? '').toString();
        if (imageUrl.isNotEmpty) {
          if (sender.isNotEmpty && sender == me && _consumeLocalImageEcho()) {
            continue;
          }
          _pushImageDanmaku(
            imageUrl: s.mediaUrlWithToken(imageUrl),
            caption: text,
            sender: sender,
            color: _parseDanmakuColor(m['color']),
          );
          added = true;
          continue;
        }
        if (_consumeLocalEcho(text)) continue;
        Log.i('danmaku', 'from chat | $text');
        _pushDanmaku(text, sender: sender, color: _parseDanmakuColor(m['color']));
        added = true;
      }
      _chatSeen = s.chat.length;
    }
    // 去重集合只留最近 200 条，避免长时间观看后无限增长
    if (_danmakuDedup.length > 200) {
      _danmakuDedup.removeRange(0, _danmakuDedup.length - 200);
    }
    return added;
  }

  /// 是否为服务端系统公告，而非用户发的弹幕。
  ///
  /// 服务端在 `type: 'announcement'` 下会下发「超级管理员已进入当前房间」这类
  /// 提示，并且每次 socket 重连都重发一次。这类消息不该进弹幕流。
  static bool _isSystemDanmaku(Map<String, dynamic> m) {
    final type = (m['type'] ?? m['channel'] ?? '').toString().toLowerCase();
    if (type == 'announcement' || type == 'system' || type == 'notice') {
      return true;
    }
    if (m['channel'] == 'chat-message' || m['channel'] == 'danmaku') return false;
    final from = (m['from'] ?? '').toString().toLowerCase();
    if (from == 'system' || from == 'server') return true;
    // 兜底：老版本服务端不带 type，但文案是固定的系统提示
    final text = (m['text'] ?? '').toString();
    return text.contains('已进入当前房间') || text.contains('已离开当前房间');
  }

  /// 弹幕去重指纹：优先用服务端 id，没有 id 时退化为「发送者|时间|文本|图片」
  static String _danmakuFingerprint(
    Map<String, dynamic> m,
    String text, {
    String imageUrl = '',
  }) {
    final id = (m['id'] ?? m['messageId'] ?? m['msgId'] ?? '').toString();
    if (id.isNotEmpty) return 'id:$id';
    final sender = (m['sender'] ?? m['from'] ?? m['username'] ?? '').toString();
    final at = (m['createdAt'] ?? m['time'] ?? m['ts'] ?? '').toString();
    return 'tx:$sender|$at|$text|$imageUrl';
  }

  void _rememberLocalImageEcho() {
    final now = DateTime.now();
    _localImageEchoes.removeWhere((t) => now.difference(t).inSeconds > 12);
    _localImageEchoes.add(now);
  }

  bool _consumeLocalImageEcho() {
    final now = DateTime.now();
    _localImageEchoes.removeWhere((t) => now.difference(t).inSeconds > 12);
    if (_localImageEchoes.isEmpty) return false;
    _localImageEchoes.removeAt(0);
    return true;
  }

  /// 登记一条「自己刚发的」弹幕，供服务端回推时抑制重复飘屏。
  ///
  /// 用队列而不是单槽：连点 4 个表情会连发 4 条，单槽只记得住最后一条，
  /// 前 3 条回推就挡不住，表现为表情重复飘。
  void _rememberLocalEcho(String text) {
    final now = DateTime.now();
    // 顺手清掉过期项，避免长时间观战后队列无限增长
    _localEchoes.removeWhere((e) => now.difference(e.at).inSeconds > 8);
    _localEchoes.add(_LocalEcho(text, now));
  }

  /// 服务端回推的弹幕是否属于「自己刚发的」。
  /// 命中则从队列里消费掉一条（同一文本连发 N 次就该消费 N 次），返回 true。
  bool _consumeLocalEcho(String text) {
    final now = DateTime.now();
    _localEchoes.removeWhere((e) => now.difference(e.at).inSeconds > 8);
    final i = _localEchoes.indexWhere((e) => e.text == text);
    if (i < 0) return false;
    _localEchoes.removeAt(i);
    return true;
  }

  /// 解析服务端下发的弹幕颜色（#rrggbb / #aarrggbb / 颜色名），失败回退白色
  static Color _parseDanmakuColor(Object? raw) {
    final v = (raw ?? '').toString().trim().toLowerCase();
    if (v.isEmpty) return Colors.white;
    final named = _danmakuColorPresets[v];
    if (named != null) return named;
    var hex = v.startsWith('#') ? v.substring(1) : v;
    if (hex.length == 3) {
      hex = hex.split('').map((c) => '$c$c').join();
    }
    if (hex.length == 6) hex = 'ff$hex';
    if (hex.length != 8) return Colors.white;
    final n = int.tryParse(hex, radix: 16);
    if (n == null) return Colors.white;
    return Color(n);
  }

  /// 估算文本像素宽度（弹幕轨道碰撞检测用）。
  ///
  /// 中文/日文/韩文/全角符号按 1 个字宽，ASCII 按 0.55 个字宽。
  /// 原版 canvas_danmaku 用 TextPainter 实测，但轨道分配只需要相对宽窄
  /// 判断谁飞得快，估算误差不影响正确性。
  static double _estimateTextWidth(String text, double fontSize) {
    var w = 0.0;
    for (final r in text.runes) {
      if (r <= 0x7F) {
        w += fontSize * 0.55;
      } else {
        w += fontSize;
      }
    }
    return w;
  }

  /// 分配轨道：从第 0 轨开始试，找到不碰撞的就用。
  ///
  /// 严格照搬原版 canvas_danmaku 的 `_scrollCanAddToTrack` 几何关系。
  ///
  /// 坐标定义（和 ScrollDanmakuPainter 一致）：
  ///   startPosition = viewWidth（右边缘外）
  ///   endPosition   = -itemWidth（左边缘外）
  ///   distance      = viewWidth + itemWidth
  ///   x(t)          = viewWidth - t/duration * distance
  ///
  /// 判定同轨上每条正在飞的弹幕：
  ///   条件1 `viewWidth - (prevX + prevWidth) < 0`
  ///        → 前一条的尾巴还没完全进入屏幕，新弹幕一进场就压上去，拒绝
  ///   条件2 前一条更窄（飞得更慢）时，算新弹幕追上它的时刻：
  ///        (1 - (viewWidth - prevX) / (prevWidth + viewWidth))
  ///          > viewWidth / (viewWidth + newWidth)
  ///        → 会在前一条飞出屏幕前追上，拒绝
  int _allocLane(
    String text,
    double textWidth,
    Duration duration,
    int laneCount, {
    int spanLanes = 1,
  }) {
    final now = DateTime.now();
    final viewWidth = _danmakuBoxWidth;
    if (viewWidth <= 0) return 0;
    final span = spanLanes.clamp(1, laneCount);
    final maxStartLane = (laneCount - span).clamp(0, laneCount - 1);
    for (var lane = 0; lane <= maxStartLane; lane++) {
      var ok = true;
      for (final f in _flying) {
        final overlaps =
            lane < (f.lane + f.spanLanes) && f.lane < (lane + span);
        if (!overlaps) continue;
        final elapsed = now.difference(f.startedAt).inMilliseconds;
        final total = f.duration.inMilliseconds;
        if (total <= 0 || elapsed >= total) continue; // 已飞完，不占用
        // 前一条当前的 x（屏幕坐标，从右往左）
        final prevX = viewWidth - (elapsed / total) * (viewWidth + f.width);
        final prevEnd = prevX + f.width;
        // 条件1：尾巴还在右边缘外
        if (viewWidth - prevEnd < 0) {
          ok = false;
          break;
        }
        // 条件2：前一条更窄（更慢），会被追上
        if (f.width < textWidth) {
          final progress =
              1 - ((viewWidth - prevX) / (f.width + viewWidth));
          final catchPoint = viewWidth / (viewWidth + textWidth);
          if (progress > catchPoint) {
            ok = false;
            break;
          }
        }
      }
      if (ok) return lane;
    }
    // 所有轨都占满：返回 -1 表示丢弃（对齐原版非 massiveMode 行为）
    return -1;
  }

  /// 推入一条图片表情包弹幕（尺寸按视频可见区与字号自适应，自动保留原图宽高比）
  String? _pushImageDanmaku({
    String? imageUrl,
    String? localImagePath,
    Uint8List? localImageBytes,
    String caption = '',
    String sender = '',
    Color? color,
  }) {
    final s = AppSession.I;
    if (s.danmakuHighlightOnly &&
        s.danmakuHighlightUser != null &&
        s.danmakuHighlightUser!.isNotEmpty &&
        sender.isNotEmpty &&
        sender != s.danmakuHighlightUser) {
      return null;
    }
    final fs = s.danmakuFontSize;
    final box = computeAdaptiveStickerBox(
      viewportWidth: _danmakuBoxWidth,
      viewportHeight: _danmakuBoxHeight,
      fontSize: fs,
    );
    final shownText = (s.danmakuShowSender && sender.isNotEmpty)
        ? (caption.isNotEmpty ? '$sender：$caption' : '$sender：')
        : caption;
    final captionW =
        shownText.isEmpty ? 0.0 : _estimateTextWidth(shownText, fs) + 8;
    final totalW = box.estimatedWidth + captionW;
    final dur = Duration(
      milliseconds: ((7200 + caption.length * 60) /
              s.danmakuSpeed.clamp(0.5, 3.0))
          .round(),
    );
    final laneH = fs * 1.4;
    final laneCount = (_danmakuBoxHeight / laneH).floor().clamp(1, 12);
    var lane = _allocLane(
      shownText,
      totalW,
      dur,
      laneCount,
      spanLanes: box.spanLanes,
    );
    if (lane < 0) {
      // 表情包兜底放到第 0 轨避免用户手发表情被高密度文字弹幕吞掉
      lane = 0;
    }
    final item = _Flying(
      text: shownText,
      lane: lane,
      spanLanes: box.spanLanes,
      duration: dur,
      width: totalW,
      fontSize: fs,
      opacity: s.danmakuOpacity,
      color: color ?? Colors.white,
      imageUrl: imageUrl,
      localImagePath: localImagePath,
      localImageBytes: localImageBytes,
    );
    setState(() => _flying.add(item));
    return item.id;
  }

  void _pushDanmaku(String text, {String sender = '', Color? color}) {
    final s = AppSession.I;
    // 只看 TA 模式：非目标用户且对方非空的弹幕直接跳过
    if (s.danmakuHighlightOnly &&
        s.danmakuHighlightUser != null &&
        s.danmakuHighlightUser!.isNotEmpty &&
        sender.isNotEmpty &&
        sender != s.danmakuHighlightUser) {
      return;
    }
    final shown = (s.danmakuShowSender && sender.isNotEmpty)
        ? '$sender：$text'
        : text;
    final fs = s.danmakuFontSize;
    final dur = Duration(
        milliseconds:
            ((6500 + text.length * 60) / s.danmakuSpeed.clamp(0.5, 3.0))
                .round());
    final textWidth = _estimateTextWidth(shown, fs);

    // 轨道数按可用高度 / 轨道高算，对齐原版 _calcTracks：
    // 轨道高 = 字号 × 1.4，至少能放下字号本身。
    final boxH = _danmakuBoxHeight;
    final laneH = fs * 1.4;
    final laneCount = (boxH / laneH).floor().clamp(1, 12);

    final lane = _allocLane(shown, textWidth, dur, laneCount);
    if (lane < 0) {
      Log.i('danmaku', 'drop | 轨道已满 n=${_flying.length} text=$shown');
      return;
    }
    Log.i('danmaku', 'push | fs=$_fullscreen on=$_danmakuOn lane=$lane '
        'lanes=$laneCount flying=${_flying.length} text=$shown');
    setState(() {
      _flying.add(_Flying(
        text: shown,
        lane: lane,
        duration: dur,
        width: textWidth,
        fontSize: fs,
        opacity: s.danmakuOpacity,
        color: color ?? Colors.white,
      ));
    });
  }

  /// 弹窗输入并发送一条弹幕（支持文字、颜色与图片表情包，点开不自动弹输入法）
  Future<void> _sendDanmakuDialog() async {
    final res = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _DanmakuComposeSheet(initialColor: _lastDanmakuColor),
    );
    if (res == null) return;
    final text = (res['text'] ?? '').toString().trim();
    final imagePath = (res['imagePath'] ?? '').toString().trim();
    final imageBytes = res['imageBytes'] as Uint8List?;
    final imageName = (res['imageName'] ?? '').toString().trim();
    final hasImage =
        imagePath.isNotEmpty || (imageBytes != null && imageBytes.isNotEmpty);
    if (text.isEmpty && !hasImage) return;
    final color = res['color'] as Color? ?? Colors.white;
    _lastDanmakuColor = color;

    final me = (AppSession.I.me['username'] ?? '').toString();
    final meName =
        (AppSession.I.me['displayName'] ?? AppSession.I.me['name'] ?? me)
            .toString();
    if (hasImage) {
      _rememberLocalImageEcho();
      final localId = _pushImageDanmaku(
        localImagePath: imagePath.isNotEmpty ? imagePath : null,
        localImageBytes: imageBytes,
        caption: text,
        sender: me,
        color: color,
      );
      final ok = await AppSession.I.sendChatImage(
        imagePath.isNotEmpty ? imagePath : null,
        bytes: imageBytes,
        filename: imageName.isNotEmpty ? imageName : null,
        channel: 'danmaku',
        text: text,
        color: danmakuColorToHex(color),
      );
      if (!mounted) return;
      if (ok['success'] != true) {
        final msg = (ok['message'] ?? ok['error'] ?? '表情包弹幕发送失败').toString();
        if (localId != null) {
          setState(() => _flying.removeWhere((f) => f.id == localId));
        }
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      } else {
        _recordSyncedDanmaku(
          ok,
          fallbackText: text,
          color: color,
          sender: me,
          senderName: meName,
          isImage: true,
        );
        setState(() {});
      }
      _chatPinnedToBottom = true;
      _scrollChatToBottom(force: true);
      return;
    }

    // 必须在发请求之前就登记并上屏：
    // 服务端回推的 'danmaku' 事件经常比 ack 先到（实测同毫秒内 event 先于 ack），
    // 若等 await 回来再设 _localEchoes，回推那条挡不住，就会飘两遍。
    _rememberLocalEcho(text);
    _pushDanmaku(text, sender: me, color: color);

    final ok = await AppSession.I.sendDanmaku(
      text,
      color: danmakuColorToHex(color),
    );
    if (!mounted) return;
    if (ok['success'] != true) {
      final msg = (ok['message'] ?? ok['error'] ?? '弹幕发送失败').toString();
      // 发送失败：把刚才乐观上屏的那条收回（队列里那条 8 秒后自然过期）
      setState(() => _flying.removeWhere((f) => f.text == text ||
          f.text == '$me：$text'));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    } else {
      _recordSyncedDanmaku(
        ok,
        fallbackText: text,
        color: color,
        sender: me,
        senderName: meName,
      );
      setState(() {});
    }
    // 弹幕回推后会进聊天栏，顺手滚到底
    _chatPinnedToBottom = true;
    _scrollChatToBottom(force: true);
  }

  /// 弹幕设置（自适应横屏右侧抽屉 / 竖屏底抽屉）
  Future<void> _openDanmakuSettings() async {
    await showAdaptivePlayerPanel<void>(
      context,
      builder: (ctx) => DanmakuSettingsView(
        onClose: () => Navigator.pop(ctx),
      ),
    );
  }

  VoidCallback _decoderAction(_Mp player, Object scope) => () {
    if (!mounted || scope != _decoderScope || !identical(player, _vc) ||
        !_sourcePlayback.ready || _audioOnly) {
      return;
    }
    _softwareScope = player.decoder == 'no' ? null : scope;
    unawaited(_syncNewServerMedia(recover: true, retry: true));
  };

  Future<void> _recoverStarvedSource() async {
    final scope = _rangeRetryScope = _decoderScope;
    try {
      await _syncNewServerMedia(recover: true, retry: true);
    } finally {
      if (_rangeRetryScope == scope) _rangeRetryScope = null;
    }
  }

  /// 按服务端 playback.fileId 决定当前该播哪个文件
  Future<void> _syncNewServerMedia({
    bool recover = false,
    bool retry = false,
    double? position,
    String? choose,
    Map<String,dynamic>? resolvedVersion,
    bool failed = false,
  }) async {
    final s = AppSession.I;
    _markPlaybackReceipt();
    final selected = (s.playback['fileId'] ?? '').toString();
    final identity = _currentPlatformIdentity();
    final version = s.selectionVersion;
    final resume = position ?? (_vc?.value.isInitialized == true ? _localSeconds : null);
    final previous = _versions.current;
    final oldDuration = _durationSeconds;
    _versions.bind((identity,version), selected, s.files);
    if (choose != null && !_versions.choose(choose)) return;
    if (failed && _sourcePlayback.ready && !_versions.fallback()) {
      _sourcePlayback.failPlayback();
      if (mounted) setState(() {});
      return;
    }
    do {
      final target = PlayerPlaybackTarget.fromSnapshot(s.playback, DateTime.now(),
          sinceReceived: _playbackReceiptClock.elapsed).position;
      final id = _versions.current;
      final pending = _sourcePlayback.sync(
        scope: identity, mediaId: id, selectionVersion: version,
        enabled: s.sourceV2Enabled && s.connected,
        isLive: s.playback['isLive'] == true,
        position: _versions.toMedia(recover && resume != null ? resume : target),
        recoveryPosition: resume == null ? null : _versions.toMedia(resume),
        recover: recover, retry: retry,
        resolvedVersion: id==choose?resolvedVersion:null,
      );
      if (retry && mounted) setState(() {});
      await pending;
      if (!mounted || identity != _currentPlatformIdentity() || version != s.selectionVersion ||
          selected != s.playback['fileId'] || id != _versions.current) {
        return;
      }
      if (!_sourcePlayback.canFallback || !_versions.fallback()) break;
    } while (true);
    _reportDuration(s);
    if (_sourcePlayback.ready && previous != _versions.current && (recover || choose != null)) {
      _toast(oldDuration > 0 && (_durationSeconds - oldDuration).abs() > 1
          ? '已换源，版本时长不同，画面可能不同步' : '已切换本机片源');
    }
    if (mounted && AppSession.I.localChatHistory) _applyRemoteState();
    if (mounted) setState(() {});
  }

  Future<void> _syncMedia() async {
    // 首页/详情页续播发起阶段禁止被旧 roomState 抢加载，避免消费掉 _pendingResumeSec 并跳回片头
    if (_resumeInFlight) return;
    final s = AppSession.I;
    if (s.localChatHistory) {
      await _syncNewServerMedia();
      return;
    }

    // ---- 优先处理服务端推来的云端直链播放 ----
    //
    // 服务端（和 OpenList 同机）已经把新鲜直链换好了，客户端直接拿去播。
    // 以前是每台手机各自去连 OpenList 换链，对方手机不在同一网络就废了。
    final rp = s.remotePlayback;
    final remoteUrl = (rp['url'] ?? '').toString().trim();
    final rawQpEarly = (rp['quarkPath'] ?? '').toString().trim();
    final liveRef = LiveService.parseDescriptor(
      remoteUrl.isNotEmpty ? remoteUrl : rawQpEarly,
    );
    if (liveRef != null) {
      final key = 'live:${liveRef.platform.id}:${liveRef.roomId}';
      if (key != _loadedSourceKey) {
        if (_loadingKey == key) return;
        _loadingKey = key;
        final seq = ++_loadSeq;
        _busyMedia = true;
        setState(() {});
        Log.i('live', 'sync 切入直播 $key name=${rp['name']}');
        await _openLiveRoom(
          liveRef.platform,
          liveRef.roomId,
          key: key,
          seq: seq,
        );
      }
      return;
    }
    // 诊断日志只在内容真变化时打一次。
    //
    // 以前是每次 _syncMedia 都 Log.i —— 而 _syncMedia 被 session 的每条
    // notifyListeners 都触发（进度、聊天、弹幕…），于是每秒往磁盘写几十行，
    // 日志实测刷了 1448 条同样的内容。播放时同步写文件是卡顿的直接来源。
    final diagKey =
        '$remoteUrl|${s.playback['fileId']}|$_loadedSourceKey';
    if (diagKey != _syncDiagKey) {
      _syncDiagKey = diagKey;
      Log.i('sync',
          'syncMedia url=${remoteUrl.isEmpty ? "(空)" : remoteUrl.substring(0, remoteUrl.length.clamp(0, 60))} '
          'fileId=${s.playback['fileId']} loadedKey=$_loadedSourceKey');
    }
    if (remoteUrl.isNotEmpty) {
      // ---- 红果虚拟地址：本机自己解密、播本地文件 ----
      //
      // 服务端广播的是 https://hongguo.cdn/{sid}/{vid}，它只当遥控器
      // 同步「看哪一集」，文件在两台手机上各自解密、各自缓存。
      // 这样没有上传（省 11 秒），服务器也不存文件。
      final hg = HongguoApi.parseFakeUrl(remoteUrl);      if (hg != null) {
        final key = 'hongguo:${hg.vid}';
        if (key != _loadedSourceKey) {
          if (_loadingKey == key) return;
          _loadingKey = key;
          final seq = ++_loadSeq;
          _busyMedia = true;
          setState(() {});
          // 用 vid 反查真实集号：对面手机收到的地址可能没有 sid，
          // 直接传 0 会让标题显示「第 0 集」。
          final owner = _groupByVid(hg.vid);
          var epNo = 0;
          if (owner != null) {
            for (final e in owner.episodes) {
              final evid = e.vid.isNotEmpty ? e.vid : _vidFromKey(e.quarkPath);
              if (evid == hg.vid) {
                epNo = e.episode;
                break;
              }
            }
          }
          Log.i('player',
              'load hongguo seq=$seq inst=#$_instId alive=$_aliveCount vid=${hg.vid} sid=${hg.seriesId} ep=$epNo');
          final local = await _decryptHongguoVid(hg.vid, epNo);
          if (!mounted) return;
          if (local == null) {
            _loadingKey = null;
            setState(() => _busyMedia = false);
            _toast('本集解密失败，可让房主换一集');
            return;
          }
          await _openPlayer(PlayableSource('file://$local'), key, seq);
          return;
        }
        _applyRemoteState();
        return;
      }

      final rawFid = (rp['fileId'] ?? '').toString().trim();
      final rawQp = (rp['quarkPath'] ?? '').toString().trim();
      final rawKey = rawFid.isNotEmpty
          ? rawFid
          : (rawQp.isNotEmpty ? rawQp : remoteUrl);
      final remoteKey =
          rawKey.startsWith('remote:') ? rawKey : 'remote:$rawKey';
      if (remoteKey != _loadedSourceKey) {
        if (_loadingKey == remoteKey) return;
        _loadingKey = remoteKey;
        final seq = ++_loadSeq;
        _busyMedia = true;
        setState(() {});
        final cacheLookup = rawQp.isNotEmpty
            ? rawQp
            : (rawFid.startsWith('remote:')
                ? rawFid.substring('remote:'.length)
                : '');
        final cachedLocal = cacheLookup.isNotEmpty
            ? QuarkCacheService.I.localPathFor(cacheLookup)
            : null;
        if (cachedLocal != null) {
          Log.i('player',
              'load cached quark seq=$seq inst=#$_instId alive=$_aliveCount path=$cachedLocal');
          await _openPlayer(PlayableSource('file://$cachedLocal'), remoteKey, seq);
          return;
        }
        Log.i('player',
            'load remote seq=$seq inst=#$_instId alive=$_aliveCount');
        // 云端直链是完整公网 URL，不需要再拼 token，也不需要 mediaHeaders
        unawaited(_probeMedia(remoteUrl));
        await _openPlayer(PlayableSource(remoteUrl), remoteKey, seq);
        return;
      }
      // 同一个源，只同步播放状态
      _applyRemoteState();
      return;
    }

    final fileId = (s.playback['fileId'] ?? '').toString();
    if (fileId.isEmpty) return;

    // 云端直链播放的 id 形如 remote:xxx，files 里根本没有这个文件。
    // 之前这里会走「fileById 查不到 → loadFiles()」的分支，而 loadFiles
    // 完成后又 notifyListeners → _syncMedia 再次进来 → 又查不到 →
    // 再 loadFiles()……形成死循环（日志里同一毫秒几十次 /api/files）。
    //
    // 但直接 return 也不对：房间状态里的 remotePlayback.url 可能是空的
    // （服务端重启、换链过期、房间重建都会丢），这时界面就是一片黑，
    // 标题有、时长是 --:--。所以这里改成主动补换一次直链。
    if (fileId.startsWith('remote:')) {
      if (_loadingKey == fileId) return; // 已经在换了
      final quarkPath = fileId.substring('remote:'.length);
      if (quarkPath.isEmpty) return;

      // 红果：服务端把 fileId 也记成 remote:<vid>，vid 是个 UUID，
      // 不是网盘路径。拿它去问 OpenList 换直链必然失败
      // （日志：路径纠正 8cc7734e-... → /https:/pan.quark.cn/.../8cc7734e-...，
      //  然后「取不到播放直链」）。红果必须走本地解密。
      if (RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(quarkPath)) {
        final hit = _libraryEpisodeForVid(quarkPath);
        if (hit == null) {
          // 片库里没有这个 vid —— 说明服务端房间状态是旧记录
          // （红果重新导入后 vid 全变了，旧 vid 就永远查不到）。
          // 只提示一次，别让 ticker 每 700ms 重复写日志 + 弹 toast。
          if (_deadVid != quarkPath) {
            _deadVid = quarkPath;
            Log.i('sync', '红果 vid=$quarkPath 片库里找不到（服务端旧记录），需重新选片');
            _toast('这一集的记录已失效，请重新从片库选一集');
          }
          return;
        }
        _deadVid = '';
        final key = 'hongguo:$quarkPath';
        if (key == _loadedSourceKey) return;
        if (_loadingKey == key) return;
        _loadingKey = key;
        final seq = ++_loadSeq;
        _busyMedia = true;
        setState(() {});
        Log.i('sync', '红果（按 vid 反查）inst=#$_instId alive=$_aliveCount vid=$quarkPath 集=${hit.$2}');
        final local = await _decryptHongguoVid(quarkPath, hit.$2);
        if (!mounted) return;
        if (local == null) {
          _loadingKey = null;
          setState(() => _busyMedia = false);
          _toast('本集解密失败，可让房主换一集');
          return;
        }
        await _openPlayer(PlayableSource('file://$local'), key, seq);
        return;
      }
      // 刚换过链就别再换：playRemote 成功后会 notifyListeners，
      // 那次 _syncMedia 已经拿着新 url 走上面的正常分支开播了。
      // 不设这个守卫的话会连着换两次链，播放器 load 两次、前一次被 abort。
      //
      // 但也不能永远不换：夸克直链约 3 小时过期，过期后要能重新换。
      // 所以记时间，超过 10 分钟允许再换一次。
      if (_resumeInFlight) return;
      final lastRelink = _relinkAt[fileId];
      if (lastRelink != null &&
          DateTime.now().difference(lastRelink) < const Duration(minutes: 10)) {
        return;
      }
      if (fileId.length == 80 &&
          (RegExp(r'%[0-9A-Fa-f]?$').hasMatch(quarkPath) ||
              !RegExp(r'\.[A-Za-z0-9]{2,5}$').hasMatch(quarkPath))) {
        _relinkAt[fileId] = DateTime.now();
        Log.i('sync', '忽略被截断的旧 remote fileId，跳过补换直链');
        return;
      }
      _relinkAt[fileId] = DateTime.now();
      _loadingKey = fileId;
      final seq = ++_loadSeq;
      _busyMedia = true;
      setState(() {});
      Log.i('sync', 'remote 缺直链，主动换链 quarkPath=${quarkPath.split('/').last}');
      // playRemote 会问服务端要新鲜直链，服务端换好后会推 remotePlayback，
      // 那时 _syncMedia 从上面的分支正常开播。
      //
      // 顺手把片库里的分集列表一起带上：服务端会把 playlist 存进房间状态，
      // 徽标「片库 N」和下一集按钮才有的可用。
      // index 也要带：不带的话服务端把 index 归 0，片库面板会显示第 1 季。
      final list = _playlistFromLibrary(s);
      final idx = _indexOfCurrentInPlaylist(
          list,
          {
            'quarkPath': quarkPath,
            'name': (rp['name'] ?? '').toString(),
          });
      final resp = await s.playRemote(
        quarkPath: quarkPath,
        playlist: list,
        index: idx,
      );
      // 失败（无播放权限 / 服务端换链失败）只记日志：
      // _relinkAt 的 10 分钟守卫已经把重试挡住，这里绝不重试。
      if (resp['success'] != true) {
        Log.i('sync',
            '补换直链失败：${resp['error'] ?? resp['message'] ?? ''}（不重试）');
      }
      if (!mounted) return;
      _loadingKey = null;
      if (_loadSeq == seq) setState(() => _busyMedia = false);
      return;
    }

    // 清晰度变了也要重新选源
    final qKey = '$fileId|${s.playbackQuality}';
    if (qKey == _loadedSourceKey) {
      _applyRemoteState();
      return;
    }
    final file = s.fileById(fileId);
    if (file == null) {
      // 文件列表还没拉到，补一次。
      // 加节流：5 秒内最多补一次，避免和 notifyListeners 互相触发成环。
      final now = DateTime.now();
      if (_lastLoadFilesAt == null ||
          now.difference(_lastLoadFilesAt!) > const Duration(seconds: 5)) {
        _lastLoadFilesAt = now;
        unawaited(s.loadFiles());
      }
      return;
    }
    var raw = s.mediaPathFor(file);

    // 夸克直链带 auth_key，约 3 小时过期，过期后夸克固定返回 403。
    // 片库里存的是导入那一刻的旧链接，直接播必然失败。
    // 只要这个文件带 quarkPath，就在每次播放前用 OpenList 实时换一条新鲜直链。
    final qp = (file['quarkPath'] ?? '').toString().trim();
    if (qp.isNotEmpty) {
      final fresh = await s.quarkRawUrl(qp);
      if (fresh.isNotEmpty) {
        final abs = fresh.startsWith('http')
            ? fresh
            : 'https://${Uri.parse(s.quarkBase).host}$fresh';
        if (abs != raw) {
          Log.i('player', 'quark 直链已刷新 path=$qp');
        }
        raw = abs;
      } else {
        Log.i('player',
            'quark 换链失败，沿用旧链接（可能已过期）：${s.quarkLastError}');
      }
    }
    if (raw.isEmpty) return;

    // 同一 key 正在加载中就不再发起第二次，避免两个 Player 同时出声
    if (_loadingKey == qKey) return;
    _loadingKey = qKey;
    final seq = ++_loadSeq;

    // 注意：_loadedSourceKey 只在成功后提交，失败可重试
    _busyMedia = true;
    setState(() {});
    final mediaUrl = s.mediaUrlWithToken(raw);
    final fname = (file['originalName'] ?? '').toString();
    if (fname.isNotEmpty) s.cacheFileName(fileId, fname);
    final u = Uri.tryParse(mediaUrl);
    Log.i('player',
        'load seq=$seq file=$fileId q=${s.playbackQuality} host=${u?.host} '
        'rawHost=${Uri.tryParse(raw)?.host} qkeys=[${u?.queryParametersAll.keys.join(",")}]');
    // 先探一次直链头部，确认有没有异常前缀（诊断用）
    unawaited(_probeMedia(mediaUrl));
    await _openPlayer(PlayableSource(mediaUrl, headers: s.mediaHeadersFor(raw)), qKey, seq);
  }

  /// 停播 + 销毁，吞掉 libmpv 析构期的异常
  Future<void> _safeDisposePlayer(Player player, _Mp mp) async {
    await mp.dispose();
  }

  /// 诊断：直接抓直链前 64 字节，判断是否存在异常前缀
  Future<void> _probeMedia(String url) async {
    final sw = Stopwatch()..start();
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..idleTimeout = const Duration(seconds: 5);
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Range', 'bytes=0-63');
      final res = await req.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length >= 64) break;
      }
      final head = bytes.take(64).toList();
      final hex = head
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(' ');
      final ascii = head
          .map((b) => (b >= 32 && b < 127) ? String.fromCharCode(b) : '.')
          .join();
      Log.i('probe',
          'range0-63 HTTP=${res.statusCode} ${sw.elapsedMilliseconds}ms '
          'ct=${res.headers.contentType} '
          'cr=${res.headers.value("content-range")} '
          'clen=${res.headers.contentLength} '
          'ar=${res.headers.value("accept-ranges")} '
          'got=${head.length}');
      Log.i('probe', 'hex: $hex');
      Log.i('probe', 'ascii: $ascii');
      if (head.length >= 8 &&
          head[0] == 0x89 &&
          head[1] == 0x50 &&
          head[2] == 0x4E &&
          head[3] == 0x47) {
        Log.i('probe', 'DIAG 检测到 PNG 前缀 89504E47 —— 文件头异常，MP4 无法解析');
      }
    } catch (e) {
      Log.i('probe', 'range0-63 FAILED ${sw.elapsedMilliseconds}ms $e');
    } finally {
      client?.close(force: true);
    }
  }

  /// 把服务端 playback 状态应用到本地播放器（偏差超过 0.8s 才 seek）
  void _applyRemoteState({bool force = false, bool? forcePlay}) {
    final live = _isLivePlaying;
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized || _seeking) return;
    final s = AppSession.I;
    if (s.localChatHistory) {
      final now = DateTime.now();
      _markPlaybackReceipt();
      final target = PlayerPlaybackTarget.fromSnapshot(s.playback, now,
        sinceReceived: _playbackReceiptClock.elapsed);
      final expired = target.pastEnd(_durationSeconds);
      if (expired && _reportedPastEndLoad != _loadSeq) {
        _reportedPastEndLoad = _loadSeq;
        Log.event(Diag.playerClockPastEnd, id: _loadSeq);
      }
      final seek = _playbackSeekTracker.next(
        operation: _playbackOperation(s),
        target: target,
        current: _localSeconds,
        duration: _durationSeconds,
        buffering: vc.value.isBuffering,
        cooling: _lastSeekAt != null && now.difference(_lastSeekAt!) < const Duration(seconds: 3),
        force: force,
      );
      if (seek != null) {
        Log.event(Diag.playerSyncSeek, id: _loadSeq);
        _lastSeekAt = now;
        unawaited(() async {
          try {
            await vc.seekTo(Duration(milliseconds: (_versions.toMedia(seek.position) * 1000).round()));
          } catch (_) {
            // A newer snapshot or a manual retry can recover without logging media details.
          } finally {
            if (_playbackSeekTracker.complete(seek.token) && mounted && identical(vc, _vc)) {
              _applyRemoteState();
            }
          }
        }());
      }
      if (target.playing != vc.value.isPlaying &&
          !(expired && target.playing && vc.player.state.completed)) {
        unawaited(target.playing ? vc.play() : vc.pause());
      }
      if (vc.player.state.rate != target.rate) unawaited(vc.setPlaybackSpeed(target.rate));
      return;
    }
    // 服务端只在「点播放/暂停/拖进度/换片」时广播一次 playback-state，
    // 播放过程中什么都不推。所以 s.playback['currentTime'] 是**上次事件那一刻**
    // 的快照，冻住不动（日志实测：本地播到 85s，这里一直是 29.241s）。
    // 直接拿它比就是「差 56 秒 → 跳回去 → 重新缓冲 4~8 秒」的死循环。
    //
    // 服务端 playbackSnapshot 本来就会按 updatedAt 外推，这里客户端自己补上
    // 同样的外推，不用依赖它推送，也不用改服务端。
    var remoteSec = double.tryParse('${s.playback['currentTime'] ?? 0}') ?? 0;
    final updatedAtMs =
        (s.playback['updatedAt'] is num) ? (s.playback['updatedAt'] as num).toInt() : 0;
    final serverPlaying = s.playback['isPlaying'] == true;
    if (serverPlaying && updatedAtMs > 0) {
      final rate =
          double.tryParse('${s.playback['playbackRate'] ?? 1}') ?? 1.0;
      final elapsedSec =
          (DateTime.now().millisecondsSinceEpoch - updatedAtMs) / 1000.0;
      // 只往前补，不往后倒；负数（时钟不同步）当 0 处理
      if (elapsedSec > 0) remoteSec += elapsedSec * (rate <= 0 ? 1.0 : rate);
      final dur = vc.value.duration.inMilliseconds / 1000.0;
      if (dur > 0 && remoteSec > dur) remoteSec = dur;
    }
    // forcePlay 为 true 时忽略服务端的 isPlaying（新开一集必须真的播起来）。
    //
    // 为什么需要：退出房间时如果给服务端发过 pause，服务端会一直记着
    // isPlaying=false；下次点播新一集，播放器刚初始化好就被这里
    // 立刻 pause()，用户看到的是「播放不出来」。
    final remotePlaying =
        forcePlay == true ? true : (s.playback['isPlaying'] == true);
    final localSec = vc.value.position.inMilliseconds / 1000.0;

    // 只在真正漂移时才 seek。同步 tick 每 700ms 触发一次，若每次都强制 seek，
    // mpv 的 demuxer 缓存会被反复清空（日志表现：cached range 永远停在 6.2s），
    // 弱网下彻底卡死。三条保护：
    // ① 正在缓冲时绝不 seek —— 越 seek 越清缓存，永远起不来
    // ② 本地正在正常前进时放宽阈值，容忍网络抖动
    // ③ seek 后 3 秒内不再 seek，给解复用器时间重建缓存
    final buffering = vc.value.isBuffering;
    final advancing = vc.value.isPlaying && localSec > _lastPosSec + 0.05;
    final drift = (remoteSec - localSec).abs();
    final now = DateTime.now();
    final cooled = _lastSeekAt == null ||
        now.difference(_lastSeekAt!) > const Duration(seconds: 3);
    final limit = advancing ? 3.0 : 2.0;

    final needSeek = force ? drift > 0.8 : drift > limit;
    if (!live && needSeek && !buffering && cooled) {
      _lastSeekAt = now;
      vc.seekTo(Duration(milliseconds: (remoteSec * 1000).round()));
    }
    _lastPosSec = localSec;
    final serverRev = (s.playback['revision'] as num?)?.toInt() ?? -1;
    final changedBy = (s.playback['changedBy'] ?? '').toString();
    final myUser = (s.me['username'] ?? '').toString();
    if (forcePlay == true) {
      _localPaused = false;
      _localPauseRev = -1;
    }

    // 本地刚暂停过（保护期）或本地主动暂停期间，不被旧心跳/未更新状态拉回播放；
    // 只有当远端确实有对方发起的、更新的 play 操作（serverRev > _localPauseRev 且 changedBy != 自己）才解除。
    final pauseGuarded = _localPauseGuardUntil != null &&
        DateTime.now().isBefore(_localPauseGuardUntil!);
    if (_localPaused) {
      final remoteResumedByOther = !pauseGuarded &&
          remotePlaying &&
          serverRev > _localPauseRev &&
          changedBy.isNotEmpty &&
          changedBy != myUser;
      if (remoteResumedByOther) {
        _localPaused = false;
        _localPauseRev = -1;
        if (!vc.value.isPlaying) vc.play();
      } else {
        if (vc.value.isPlaying) vc.pause();
      }
    } else if (pauseGuarded) {
      // 保护期内只跟随「暂停」，不跟随「播放」
      if (vc.value.isPlaying) vc.pause();
    } else if (remotePlaying && !vc.value.isPlaying) {
      vc.play();
    } else if (!remotePlaying && vc.value.isPlaying) {
      vc.pause();
    }
    final rate = double.tryParse('${s.playback['playbackRate'] ?? 1}') ?? 1;
    if (rate > 0 && (vc.value.playbackSpeed - rate).abs() > 0.01) {
      vc.setPlaybackSpeed(rate);
    }
  }

  /// 上一次采样到的播放位置，用于判断是否在正常前进
  double _lastPosSec = 0;

  /// 上一次因同步而 seek 的时间，用于冷却，避免连发 seek 清空缓存
  DateTime? _lastSeekAt;

  /// 上一次补拉文件列表的时间，用于节流，避免 loadFiles 和
  /// notifyListeners 互相触发成死循环
  DateTime? _lastLoadFilesAt;

  double _roomTime(int? milliseconds) {
    if (milliseconds == null) return 0;
    final value = milliseconds / 1000.0;
    return AppSession.I.localChatHistory ? _versions.toRoom(value) : value;
  }
  double get _localSeconds => _roomTime(_vc?.value.position.inMilliseconds);
  double get _durationSeconds => _roomTime(_vc?.value.duration.inMilliseconds);

  // A locally substituted cut must never shorten the room's selected movie.
  void _reportDuration(AppSession s) {
    final id = s.playback['fileId'], rev = s.playback['revision'];
    final selected = s.selectionVersion;
    if (id is! String || rev is! int || selected == null ||
        _versions.current != id || _vc?.value.isInitialized != true ||
        !_sourcePlayback.matchesSelection(_currentPlatformIdentity(), selected)) return;
    final duration = _durationSeconds;
    if (s.playback['duration'] != duration) {
      s.reportPlaybackDuration(id, rev, selected, duration);
    }
  }

  Future<void> _togglePlay() async {
    final vc = _vc;
    if (_isLivePlaying) {
      if (vc == null) return;
      if (vc.value.isPlaying) {
        await vc.pause();
      } else {
        await vc.play();
      }
      _startControlsTimer();
      if (mounted) setState(() {});
      return;
    }
    final s = AppSession.I;
    final nowPlaying = vc?.value.isPlaying ?? (s.playback['isPlaying'] == true);
    if (nowPlaying) {
      _localPaused = true;
      _localPauseRev = (s.playback['revision'] as num?)?.toInt() ?? -1;
      _localPauseGuardUntil =
          DateTime.now().add(const Duration(seconds: 4));
      await vc?.pause();
      // 暂停时把控件亮出来（对照 SyncWe），3 秒后照样自动收起
      if (mounted) setState(() => _controlsVisible = true);
      _startControlsTimer();
      final r = await s.playbackCommand('pause', currentTime: _localSeconds);
      _localPauseRev =
          (s.playback['revision'] as num?)?.toInt() ?? _localPauseRev;
      if (r['success'] == false && mounted) {
        _localPaused = false;
        _localPauseGuardUntil = null;
        final err = (r['error'] ?? r['message'] ?? '').toString();
        if (err.isNotEmpty) _toast(err);
        _applyRemoteState(force: true);
      }
    } else {
      _localPaused = false;
      _localPauseRev = -1;
      _localPauseGuardUntil = null;
      await vc?.play();
      _startControlsTimer();
      final r = await s.playbackCommand('play', currentTime: _localSeconds);
      if (r['success'] == false && mounted) {
        final err = (r['error'] ?? r['message'] ?? '').toString();
        if (err.isNotEmpty) _toast(err);
        _applyRemoteState(force: true);
      }
    }
    if (mounted) setState(() {});
  }

  /// 本地主动暂停后的保护截止时间与暂停状态锚点
  DateTime? _localPauseGuardUntil;
  bool _localPaused = false;
  int _localPauseRev = -1;

  // ---------- 手势播放：双击 / 横滑 / 纵滑 / 长按倍速 ----------

  void _startRoomTemporaryRate(double rate) {
    final s = AppSession.I;
    if (!roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'temporaryRate') || _temporaryRateOperation != null) return;
    final operation = s.newOperationId();
    _temporaryRateOperation = operation;
    _temporaryRateIdentity = _currentPlatformIdentity();
    unawaited(s.startTemporaryRate(rate, operationId: operation));
  }

  void _endRoomTemporaryRate() {
    final operation = _temporaryRateOperation;
    final identity = _temporaryRateIdentity;
    _temporaryRateOperation = null;
    _temporaryRateIdentity = null;
    final s = AppSession.I;
    if (operation == null || identity != _currentPlatformIdentity() || !roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'temporaryRate')) return;
    unawaited(s.restoreTemporaryRate(operation, operationId: s.newOperationId()));
  }

  Future<void> _onLongPressStart() async {
    if (_isLivePlaying) return;
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized) return;
    await vc.setPlaybackSpeed(2.0);
  }

  Future<void> _onLongPressEnd() async {
    if (_isLivePlaying) return;
    final vc = _vc;
    if (vc == null) return;
    final rate = double.tryParse('${AppSession.I.playback['playbackRate'] ?? 1}') ?? 1;
    await vc.setPlaybackSpeed(rate);
  }


  Future<void> _seekTo(double seconds) async {
    if (_isLivePlaying) {
      _toast('直播中不支持拖动进度');
      return;
    }
    final session = AppSession.I;
    final expiry = _sourcePlayback.expiresAt;
    if (session.localChatHistory && expiry != null && !expiry.isAfter(DateTime.now())) {
      final identity = _currentPlatformIdentity();
      final result = await session.playbackCommand('seek', currentTime: seconds);
      if (mounted && identity == _currentPlatformIdentity() && result['success'] == true) {
        await _syncNewServerMedia(recover: true, retry: true, position: seconds);
      }
      return;
    }
    // 用户主动拖动进度：取消续播保护窗口并同步最近进度，允许主动拖回 0s
    _activeResumeTargetSec = null;
    _activeResumeAt = null;
    _lastKnownPositionSec = seconds < 0 ? 0.0 : seconds;
    final mediaSeconds = AppSession.I.localChatHistory ? _versions.toMedia(seconds) : seconds;
    await _vc?.seekTo(Duration(milliseconds: (mediaSeconds * 1000).round()));
    final resp = await AppSession.I.playbackCommand('seek', currentTime: seconds);
    if (!mounted) return;
    if (resp['success'] == false) {
      final err = (resp['error'] ?? '没有拖动权限').toString();
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(err, style: t(13, w: FontWeight.w600, color: Colors.white)),
          backgroundColor: const Color(0xFF2A2F26),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ));
      _applyRemoteState(force: true);
      _dumpLayout();
    }
  }

  /// 倍速菜单（对照 SyncWe：0.5/1.0/1.25/1.5/2.0/3.0/3.5/4.0，选中带对勾）
  static const List<double> _rateOptions = [0.5, 1.0, 1.25, 1.5, 2.0, 3.0, 3.5, 4.0];

  /// 清晰度菜单：原画 / 1080p / 720p / 360p
  /// 夸克转码链路只提供单档直链，这里通过限制 mpv 解码高度实现降档，
  /// 4K 片源选 1080p 后解码量降到 1/4，弱网和弱机都能流畅。
  static const List<List<String>> _qualityOptions = [
    ['original', '原画', '不限制分辨率，码率最高'],
    ['1080p', '1080p', '适合大多数手机'],
    ['720p', '720p', '弱网 / 发热时用'],
    ['360p', '360p', '最省流量'],
  ];

  /// B 站风格底部面板：全宽、顶部圆角、标题 + 胶囊选项。
  ///
  /// 原来的 `margin: fromLTRB(60, 0, 60, 80)` 浮窗在竖屏（393 宽）只剩 273，
  /// 长文案直接撑爆容器，所以改成 B 站那种贴底的整幅 sheet。
  Future<T?> _biliSheet<T>({
    required String title,
    required List<T> options,
    required T current,
    required String Function(T) label,
    String Function(T)? hint,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: D.card2,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: t(15, w: FontWeight.w700, color: D.text)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final o in options)
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, o),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: o == current
                              ? D.green
                              : Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          label(o),
                          style: t(13.5,
                              w: FontWeight.w700,
                              color: o == current ? Colors.white : D.text2),
                        ),
                      ),
                    ),
                ],
              ),
              if (hint != null) ...[
                const SizedBox(height: 12),
                Text(hint(current),
                    style: t(11, w: FontWeight.w500,
                        color: D.text2.withValues(alpha: 0.7))),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showQualityMenu() async {
    final cur = AppSession.I.playbackQuality;
    final keys = _qualityOptions.map((o) => o[0]).toList();
    final picked = await _biliSheet<String>(
      title: '清晰度',
      options: keys,
      current: cur,
      label: (k) => _qualityOptions.firstWhere((o) => o[0] == k)[1],
      hint: (k) => _qualityOptions.firstWhere((o) => o[0] == k)[2],
    );
    if (picked == null) return;
    await AppSession.I.setPlaybackQuality(picked);
    await _applyQualityNow();
    if (mounted) setState(() {});
  }

  /// 解析并加载一个 B站 / 抖音直播间，逐条尝试可用流线路直到首帧出来。
  Future<void> _openLiveRoom(
    LivePlatform platform,
    String roomId, {
    required String key,
    required int seq,
    String qualityKey = '',
  }) async {
    final identity = _currentPlatformIdentity();
    final resolver = widget.streamResolver;
    final generation = resolver?.roomGeneration;
    bool current() => mounted && seq == _loadSeq &&
        identity == _currentPlatformIdentity() &&
        identical(resolver, widget.streamResolver) &&
        generation == resolver?.roomGeneration;
    final resolved = await resolvePlayerLiveStream(
      resolver: widget.streamResolver,
      platform: platform,
      contentId: roomId,
      qualityKey: qualityKey,
    );
    if (!current()) return;
    if (resolved.status != PlatformStreamStatus.ready) {
      if (resolved.status == PlatformStreamStatus.cancelled) return;
      await _vc?.pause();
      if (!current()) return;
      setState(() {
        _busyMedia = false;
        _loadingKey = null;
        _livePlay = null;
      });
      _toast(resolved.error.isEmpty ? '当前设备未获平台播放授权' : resolved.error);
      return;
    }
    final quality = LiveQualityOption(key: qualityKey, label: '授权线路', streams: resolved.streams);
    final res = resolved.livePlay ?? LivePlayResult(
      room: LiveRoomInfo(platform: platform, roomId: roomId, title: '', anchorName: '', living: true),
      qualities: [quality], activeQuality: quality,
    );
    _liveRoom = res.room;
    _livePlay = res;
    if (res.activeStreams.isEmpty) {
      Log.i('live', '取流无可用线路 $key err=${res.error}');
      setState(() {
        _loadedSourceKey = key;
        _busyMedia = false;
        _loadingKey = null;
      });
      _toast(res.error.isNotEmpty ? res.error : '未获取到直播流');
      return;
    }

    var opened = false;
    for (final cand in resolved.streams) {
      if (!current()) return;
      Log.i('live',
          '尝试线路 ${cand.format} q=${res.activeQuality?.label} host=${Uri.tryParse(cand.url)?.host}');
      final ok = await _openPlayer(
        PlayableSource(cand.url, headers: cand.headers, live: true, format: cand.format),
        key,
        seq,
      );
      if (ok) {
        opened = true;
        break;
      }
    }
    if (!current()) return;
    if (opened) {
      _liveQualityKey = res.activeQuality?.key ?? qualityKey;
      final qLabel = res.activeQuality?.label ?? '';
      _mediaInfo = [
        res.room.platform.label,
        res.room.displayAnchor,
        if (qLabel.isNotEmpty) qLabel,
      ].join(' · ');
      unawaited(LiveService.I.upsertFavoriteMeta(res.room));
      _syncLiveDanmakuConnection();
      if (mounted) setState(() {});
    } else {
      setState(() {
        _loadedSourceKey = key;
        _busyMedia = false;
        _loadingKey = null;
      });
      _toast('直播流暂不可用，可点「刷新」或切换清晰度重试');
    }
  }

  /// 直播模式下切换清晰度（本机重拉对应清晰度线路，不打扰对方）
  Future<void> _showLiveQualityMenu() async {
    final res = _livePlay;
    final room = _liveRoom;
    if (res == null || room == null || res.qualities.isEmpty) {
      _toast('暂无更多清晰度');
      return;
    }
    final cur = res.activeQuality ?? res.qualities.first;
    final picked = await _biliSheet<LiveQualityOption>(
      title: '直播画质',
      options: res.qualities,
      current: cur,
      label: (o) => o.label,
      hint: (o) => '当前：${o.label}（仅本端生效）',
    );
    if (picked == null || picked.key == cur.key || !mounted) return;
    final key = 'live:${room.platform.id}:${room.roomId}';
    _loadingKey = key;
    final seq = ++_loadSeq;
    setState(() => _busyMedia = true);
    await _openLiveRoom(
      room.platform,
      room.roomId,
      key: key,
      seq: seq,
      qualityKey: picked.key,
    );
  }

  void _onLiveDanmakuPrefsChanged() {
    if (!mounted) return;
    _syncLiveDanmakuConnection();
    setState(() {});
  }

  void _syncLiveDanmakuConnection() {
    final room = _liveRoom;
    final want = _isLivePlaying && room != null && LiveDanmakuPrefs.I.enabled;
    if (!want) {
      unawaited(_liveDanmakuClient?.disconnect());
      if (!_isLivePlaying) {
        _liveDanmakuTab = false;
        _liveDanmakuFeed.clear();
        _liveDanmakuStatus = '';
      }
      return;
    }
    final realId = room.realRoomId.trim().isNotEmpty
        ? room.realRoomId.trim()
        : room.roomId.trim();
    final key = '${room.platform.id}:$realId';
    final client = _liveDanmakuClient ??= LiveDanmakuClient(
      onMessage: _onLiveDanmakuMessage,
      onStatusChanged: _onLiveDanmakuStatus,
    );
    if (client.activeKey != key) {
      _liveDanmakuFeed.clear();
    }
    unawaited(client.connect(room));
  }

  void _onLiveDanmakuStatus(String status) {
    if (!mounted) return;
    if (_liveDanmakuStatus != status) {
      setState(() => _liveDanmakuStatus = status);
    }
  }

  void _onLiveDanmakuMessage(LiveDanmakuMessage msg) {
    if (!mounted || !_isLivePlaying || !LiveDanmakuPrefs.I.enabled) return;
    _liveDanmakuFeed.add(msg);
    if (_liveDanmakuFeed.length > 200) {
      _liveDanmakuFeed.removeRange(0, _liveDanmakuFeed.length - 200);
    }
    if (_danmakuOn && LiveDanmakuPrefs.I.flyOnScreen) {
      _pushDanmaku(msg.text, sender: msg.sender, color: msg.color);
    }
    if (_liveDanmakuTab && !_fullscreen) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_liveDanmakuScroll.hasClients) return;
        final pos = _liveDanmakuScroll.position;
        if (pos.maxScrollExtent - pos.pixels < 120) {
          _liveDanmakuScroll.jumpTo(pos.maxScrollExtent);
        }
      });
    }
  }

  Future<void> _toggleLiveDanmaku() async {
    final next = !LiveDanmakuPrefs.I.enabled;
    await LiveDanmakuPrefs.I.setEnabled(next);
  }

  Future<void> _toggleLiveDanmakuFly() async {
    final next = !LiveDanmakuPrefs.I.flyOnScreen;
    await LiveDanmakuPrefs.I.setFlyOnScreen(next);
  }

  /// 直播卡顿时重拉最新直播流
  Future<void> _reloadCurrentLive() async {
    final s = AppSession.I;
    final parsed = LiveService.parseDescriptor(
      (s.remotePlayback['url'] ?? s.remotePlayback['quarkPath'] ?? '').toString(),
    );
    final platform = _liveRoom?.platform ?? parsed?.platform;
    final roomId = _liveRoom?.roomId ?? parsed?.roomId;
    if (platform == null || roomId == null || roomId.isEmpty) return;
    final key = 'live:${platform.id}:$roomId';
    _loadingKey = key;
    final seq = ++_loadSeq;
    setState(() => _busyMedia = true);
    await _openLiveRoom(
      platform,
      roomId,
      key: key,
      seq: seq,
      qualityKey: _liveQualityKey,
    );
  }

  /// 立刻把清晰度应用到当前正在播的实例，不用重开
  Future<void> _applyQualityNow() async {
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized) return;
    final h = AppSession.I.playbackQualityHeight;
    await vc.applyMaxHeight(h);
  }

  Future<void> _cycleRate() async {
    final cur = double.tryParse('${AppSession.I.playback['playbackRate'] ?? 1}') ?? 1;
    final picked = await _biliSheet<double>(
      title: '倍速',
      options: _rateOptions,
      current: cur,
      label: (r) => '${r}x',
      hint: (r) => r == 1.0 ? '正常速度' : (r < 1.0 ? '比正常慢' : '比正常快 ${r}x'),
    );
    if (picked == null) return;
    await _vc?.setPlaybackSpeed(picked);
    await AppSession.I.playbackCommand('rate', rate: picked);
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    // 自己发言必然要看到，强制滚到底并恢复贴底状态
    _chatPinnedToBottom = true;

    // 竖屏聊天框发的也是「我说的话」，同样要飘屏。
    // 先本地乐观上屏，再登记 _localEchoes 挡掉服务端回推的同一条，
    // 否则会飘两遍（实测 event 常早于 ack）。
    if (_danmakuOn) {
      final me = (AppSession.I.me['username'] ?? '').toString();
      _rememberLocalEcho(text);
      _pushDanmaku(text, sender: me, color: _lastDanmakuColor);
    }

    await AppSession.I.sendChat(text);
    // 聊天和弹幕是两个通道，服务端不会把 chat 转成 danmaku，
    // 这里补发一条，竖屏/全屏的其他人也能看到飘屏。
    if (_danmakuOn && !AppSession.I.localChatHistory) {
      await AppSession.I.sendDanmaku(
        text,
        color: danmakuColorToHex(_lastDanmakuColor),
      );
    }
    _scrollChatToBottom(force: true);
  }

  /// 表情/快捷短语：发完滚到底
  Future<void> _sendQuickChat(String text) async {
    _chatPinnedToBottom = true;
    // 表情短语同样要飘屏，规则和聊天框一致
    if (_danmakuOn) {
      final me = (AppSession.I.me['username'] ?? '').toString();
      _rememberLocalEcho(text);
      _pushDanmaku(text, sender: me, color: _lastDanmakuColor);
    }
    await AppSession.I.sendChat(text);
    if (_danmakuOn && !AppSession.I.localChatHistory) {
      await AppSession.I.sendDanmaku(
        text,
        color: danmakuColorToHex(_lastDanmakuColor),
      );
    }
    _scrollChatToBottom(force: true);
  }

  /// 选择并发送聊天图片
  Future<void> _sendImage() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final f = picked.files.first;
    final resp = await AppSession.I.sendChatImage(
      (f.path ?? '').isNotEmpty ? f.path : null,
      bytes: f.bytes,
      filename: f.name,
    );
    if (mounted && resp['success'] != true) {
      _toast((resp['error'] ?? '图片发送失败').toString());
    }
    _chatPinnedToBottom = true;
    _scrollChatToBottom(force: true);
    if (mounted) setState(() {});
  }

  /// 全屏查看聊天图片
  void _viewChatImage(String url) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(8),
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (c, e, st) => const Icon(
                  Icons.broken_image_outlined,
                  size: 60,
                  color: Colors.white54),
            ),
          ),
        ),
      ),
    );
  }

  String _fmt(double sec) {    final d = Duration(seconds: sec.round());
    String two(int v) => v.toString().padLeft(2, '0');
    return d.inHours > 0
        ? '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  }

  Widget _officialContentOverlay() {
    final content = _sourcePlayback.appContent;
    if (content == null) return const SizedBox.shrink();
    return Positioned.fill(
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: PlayerOfficialContent(
                key: ValueKey(
                  '${_currentPlatformIdentity()}:${content.contentId}',
                ),
                content: content,
                opener: _officialOpener,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget? _roomVote(AppSession s,{bool compact=false}) {
    final raw = s.roomState['activeVote'];
    if (!roomPlaybackCapability(
          s.roomEventEnvelopeEnabled,
          s.roomState,
          'selectionVote',
        ) ||
        raw is! Map ||
        raw['status'] != 'pending' ||
        raw['roomId'] != (s.roomState['id'] ?? s.roomState['roomId']) ||
        raw['voteId'] is! String ||
        raw['selectionVersion'] is! int ||
        raw['deadline'] is! num) {
      return null;
    }
    final voteId = raw['voteId'] as String;
    final version = raw['selectionVersion'] as int;
    final voters = raw['voters'];
    final mine = voters is List
        ? voters
              .whereType<Map>()
              .where((v) => v['username'] == s.me['username'])
              .firstOrNull
        : null;
    final identity = _currentPlatformIdentity();
    return ConstrainedBox(
      constraints:BoxConstraints(maxHeight:MediaQuery.sizeOf(context).height*.28),
      child:SingleChildScrollView(child:PlayerChangeVotePanel(
                  compact: compact,
                  key: ValueKey('$identity:$voteId'),
                  proposalId: voteId,
                  title: '房间换片请求',
                  deadline: DateTime.fromMillisecondsSinceEpoch(
                    (raw['deadline'] as num).toInt(),
                  ),
                  canVote: mine != null,
                  voted:
                      mine?['choice'] == 'agree' || mine?['choice'] == 'reject',
                  onVote: (id, agree) async {
                    if (identity != _currentPlatformIdentity()) {
                      throw StateError('stale');
                    }
                    final result = await s.castSelectionVote(
                      id,
                      selectionVersion: version,
                      operationId: s.newOperationId(),
                      agree: agree,
                    );
                    if (!mounted ||
                        identity != _currentPlatformIdentity() ||
                        result['success'] != true) {
                      throw StateError('vote failed');
                    }
                  },
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    if (PipService.I.inPip.value) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: _vc != null
            ? Center(
                child: Video(
                  controller: _vc!.controller,
                  controls: NoVideoControls,
                  // 统一由 RoomScreen.didChangeAppLifecycleState 管理后台保活与暂停，禁止 Video 默认强停
                  pauseUponEnteringBackgroundMode: false,
                  fit: BoxFit.contain,
                  subtitleViewConfiguration: _subtitleViewConfig(s, pip: true),
                ),
              )
            : const SizedBox.shrink(),
      );
    }
    final playing = _vc?.value.isPlaying ?? (s.playback['isPlaying'] == true);

    if (_fullscreen) {
      // 全屏：整个 body 就是播放器，铺满，脱离房间页布局（沉浸式，无 SafeArea）；
      // 若正在视频通话则同步叠放可拖拽悬浮小窗。
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.black,
              child: LayoutBuilder(builder: (context, box) =>
                box.maxWidth > box.maxHeight
                    ? PlayerRoomLayout(video: _player(playing), chat: _drawer(s),vote:_roomVote(s))
                    : Column(children:[Expanded(child:_player(playing)),?_roomVote(s,compact:true)])),
            ),
            _officialContentOverlay(),
            VideoCallOverlay(
              initialTop: MediaQuery.paddingOf(context).top + 16,
              partnerLabel: _partnerVideoLabel(s),
              landscape: true,
            ),
          ],
        ),
      );
    }

    // 竖屏也接管返回键。
    //
    // 之前只有全屏视图里有 PopScope，竖屏时返回键走系统默认 pop——
    // 页面确实退了，但**没有停播放器、没有清 remotePlayback**，
    // 于是下次进房间又自动接上同一集（用户说的「退出之后继续播放
    // 还是之前的集数」）。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitRoom();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // 键盘弹出时不要压缩整个页面。
        //
        // 默认 resizeToAvoidBottomInset=true 会把整个 Scaffold 高度减去键盘
        // 高度，于是 Column 里的播放器、分集面板、聊天列表全部重新布局——
        // 这一页有 2467 集的分集网格和长聊天列表，重排一次就是几百毫秒，
        // 表现就是「点输入栏卡住」。
        //
        // 关掉后页面不缩放，键盘直接盖在聊天区底部；输入栏自己用
        // viewInsets 抬起来（见 _drawer 里的输入区 padding）。
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: LayoutBuilder(builder: (context, box) {
                if (box.maxWidth > box.maxHeight) {
                  return PlayerRoomLayout(
                    video: _player(playing, expand: true),
                    vote: _roomVote(s),
                    chat: _drawer(s),
                  );
                }
                return Column(
                children: [
                  _player(playing),
                  ?_roomVote(s,compact:true),
                  // 播放器（纯黑）与聊天区（D.bg 近黑带主题色）直接相接
                  // 会有一道生硬的横向切边，用一条极淡的线把过渡柔化。
                  Container(
                    height: 1,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: s.lightsOn ? 1.0 : 0.42,
                      duration: const Duration(milliseconds: 280),
                      child: _drawer(s),
                    ),
                  ),
                ],
                );
              }),
            ),
            _officialContentOverlay(),
            VideoCallOverlay(
              initialTop: MediaQuery.sizeOf(context).width *
                      UiTuning.I.playerHeightRatio +
                  MediaQuery.paddingOf(context).top +
                  54,
              partnerLabel: _partnerVideoLabel(s),
            ),
          ],
        ),
      ),
    );
  }


  // ---- 布局探针：用 GlobalKey 拿运行时的真实 offset/size ----
  final Map<String, GlobalKey> _layoutKeys = {
    for (final k in [
      'title', 'subtitle', 'lock', 'progress', 'play', 'next', 'time',
      'danmaku', 'info', 'rate', 'pip', 'fullscreen',
      'avatar', 'online', 'episode', 'voice', 'tabchat', 'tabsettings',
      'emoji', 'input', 'roombar', 'tabbar', 'back', 'chaticon', 'inputemoji', 'send', 'tabitems'
    ])
      k: GlobalKey(debugLabel: k),
  };

  void _dumpLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final out = <String>[];
      _layoutKeys.forEach((id, key) {
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final pos = box.localToGlobal(Offset.zero);
        out.add('$id x=${pos.dx.round()} y=${pos.dy.round()} '
            'w=${box.size.width.round()} h=${box.size.height.round()}');
      });
      if (out.isNotEmpty) Log.i('layout', '\n${out.join('\n')}');
    });
  }
  /// 弹幕层：每条从右向左飞过，结束自动移除
  Widget _danmakuLayer() {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          // 弹幕必须落在「画面实际可见区域」内。
          // 3840×1608 的片子塞进 360×242 的竖屏框，contain 之后画面只有
          // 360×150.75，上下各留 45.6 的黑边；弹幕 lane 0 从 top=6 起步，
          // 正好整条落在顶部黑边里，用户看到的就是「没有弹幕」。
          // 这里按当前 scaleMode 反算可见矩形，弹幕只在这个矩形里排 lane。
          final vw = box.maxWidth;
          final vh = box.maxHeight;
          var rect = Rect.fromLTWH(0, 0, vw, vh);
          final ar = _effectiveAspectRatio;
          if (ar > 0 && vw > 0 && vh > 0) {
            final forced = _scaleMode.forcedAspectRatio;
            final useAr = forced ?? ar;
            switch (_scaleMode) {
              case VideoScaleMode.contain:
              case VideoScaleMode.ratio16x9:
              case VideoScaleMode.ratio4x3:
                // 等比内缩：宽或高其中一个被填满
                var w = vw;
                var h = w / useAr;
                if (h > vh) {
                  h = vh;
                  w = h * useAr;
                }
                rect = Rect.fromLTWH((vw - w) / 2, (vh - h) / 2, w, h);
              case VideoScaleMode.cover:
                // 等比外扩并裁切：可见区域就是整个容器
                rect = Rect.fromLTWH(0, 0, vw, vh);
              case VideoScaleMode.fill:
                rect = Rect.fromLTWH(0, 0, vw, vh);
            }
          }
          if (_flying.isNotEmpty) {
            // 只在布局尺寸真的变化时记一条，否则弹幕飞行期间会每帧刷屏
            final geo = '${box.maxWidth.toStringAsFixed(0)}x'
                '${box.maxHeight.toStringAsFixed(0)}|'
                '${rect.top.toStringAsFixed(0)}..${rect.bottom.toStringAsFixed(0)}|'
                '$_fullscreen';
            if (geo != _lastDanmakuGeo) {
              _lastDanmakuGeo = geo;
              Log.i('danmaku', 'layer | n=${_flying.length} '
                  'w=${box.maxWidth.toStringAsFixed(1)} '
                  'h=${box.maxHeight.toStringAsFixed(1)} fs=$_fullscreen '
                  'video=${rect.top.toStringAsFixed(1)}..${rect.bottom.toStringAsFixed(1)} '
                  'lanes=${_flying.map((f) => f.lane).join(",")}');
            }
          }
          // 记录可见画面高度，_pushDanmaku 用它算轨道数。
          // 不能在 _pushDanmaku 里直接读 box，那里拿不到 LayoutBuilder 约束。
          if (rect.height > 0 && _danmakuBoxHeight != rect.height) {
            _danmakuBoxHeight = rect.height;
          }
          if (rect.width > 0 && _danmakuBoxWidth != rect.width) {
            _danmakuBoxWidth = rect.width;
          }
          return Stack(
            clipBehavior: Clip.none,
            children: [
              for (final f in List<_Flying>.from(_flying))
                _FlyingText(
                  key: ValueKey(f.id),
                  text: f.text,
                  lane: f.lane,
                  duration: f.duration,
                  width: box.maxWidth,
                  height: rect.height,
                  topOffset: rect.top,
                  fontSize: f.fontSize,
                  opacity: f.opacity,
                  color: f.color,
                  imageUrl: f.imageUrl,
                  localImagePath: f.localImagePath,
                  localImageBytes: f.localImageBytes,
                  onDone: () {
                    if (!mounted) return;
                    setState(() => _flying.removeWhere((e) => e.id == f.id));
                  },
                ),
            ],
          );
        },
      ),
    );
  }




  bool _fullscreen = false;

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    Log.i('fs', 'toggle → $next | vc=${_vc != null} init=${_vc?.value.isInitialized} '
        'ctrl=$_controlsVisible locked=$_locked');
    setState(() {
      _fullscreen = next;
      // 退出全屏时收起右侧设置面板，避免残留到竖屏
      if (!next) _settingsPanelOpen = false;
      // 退出全屏必须清锁：解锁按钮只在全屏渲染，竖屏没有这个入口。
      // 带着 _locked=true 回到竖屏 = 控件全被锁掉且无法解锁，直接卡死。
      if (!next) {
        _locked = false;
        _lockedChipsVisible = true;
        _controlsVisible = true;
      }
      // 切屏时清掉还在飞的弹幕：它们的飞行时长绑定发送时刻，
      // 跨布局继续飞会在新布局里重复出现一遍。
      _flying.clear();
    });
    // 参考 Kazumi display_mode_service：竖屏片源保持竖屏全屏，横屏片源锁定横屏，退出恢复自动旋转
    if (next) {
      if (_isVerticalVideo) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
      } else {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    // 退出全屏后聊天栏会重新布局（高度从 0 变成整屏剩余空间），
    // maxScrollExtent 变了但 ScrollController 还停在旧位置，
    // 表现为「回到竖屏聊天栏不在底部，得手动滑」。
    //
    // 只补一帧不够：横→竖要经过 SystemChrome 的方向切换 + 系统栏恢复，
    // 布局在随后几帧里还会继续变，maxScrollExtent 每帧都在长。
    // 这里连续贴底若干帧，等布局稳定。
    if (!next) {
      _chatPinnedToBottom = true;
      _userDraggingChat = false;
      _chatScrollSeen = _mergedChatMessages(AppSession.I).length;
      var ticks = 0;
      void pin() {
        if (!mounted || ticks >= 8) return;
        ticks++;
        if (_chatScroll.hasClients && _chatPinnedToBottom && !_userDraggingChat) {
          final max = _chatScroll.position.maxScrollExtent;
          if (_chatScroll.offset != max) _chatScroll.jumpTo(max);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => pin());
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => pin());
    }
    Log.i('player', 'fullscreen=$next');

    // 进全屏后让控件先露一下，3 秒后自动收起。
    //
    // 之前这里什么都没做：_controlsVisible 一直是上次的值，
    // 而 _startControlsTimer 只在「点画面唤出控件」「点播放/暂停」
    // 时被调用。结果进全屏后控件永远挂在屏幕上不消失（用户反馈
    // 「几秒不碰应该自己隐藏」）。退出全屏同理，竖屏也不该常驻。
    if (mounted) {
      setState(() => _controlsVisible = true);
      _startControlsTimer();
    }
  }

  /// 下一集：优先取队列里的下一个，其次取片库里的下一部
  /// 播完自动连播下一集。
  ///
  /// 触发条件：距结尾不到 1.5 秒，且没在播、没在拖动。
  /// 只对云端直链播放生效——房间上传的视频走片单队列，由用户手动切。
  ///
  /// 用 _autoNextFired 防重入：700ms 的 ticker 会在结尾附近触发多次，
  /// 不挡住就会连发好几个 play-remote 请求。
  bool _autoNextFired = false;

  /// EOF 停滞判定用的上一次位置（毫秒，-1 = 没有记录）。
  ///
  /// mpv 到 EOF 后 position 经常冻在「离 duration 还差几秒」的位置，
  /// 而 isPlaying 一直保持 true，于是下面的
  /// `if (vc.value.isPlaying && pos < dur) return;` 永远拦截，
  /// 播完不自动下一集。所以再加一条：位置贴住结尾且连续 2.5 秒不动，
  /// 就当作播完了。
  int _eofPosMs = -1;

  /// 位置第一次停在 [_eofPosMs] 的时间戳（毫秒）
  int _eofStillSinceMs = 0;

  Future<void> _loadArchiveReplay(_Mp mp, AppSession s) async {
    if (!s.danmakuReplayArchive) return;
    final fid = _activeMediaFileId(s);
    if (fid.isEmpty) return;
    final resp = await s.getMediaArchive(fileId: fid, limit: 500);
    if (!mounted || _vc != mp || resp['success'] != true) return;
    final raw = resp['danmaku'];
    if (raw is! List) return;
    final items = <Map<String, dynamic>>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final m = Map<String, dynamic>.from(e);
      final mt = (m['mediaTime'] as num?)?.toDouble() ?? 0;
      final text = (m['text'] ?? '').toString().trim();
      final sid = (m['sessionId'] ?? '').toString();
      if (mt <= 0 || text.isEmpty) continue;
      if (_watchSessionId.isNotEmpty && sid == _watchSessionId) continue;
      items.add(m);
    }
    items.sort((a, b) =>
        ((a['mediaTime'] as num?)?.toDouble() ?? 0)
            .compareTo((b['mediaTime'] as num?)?.toDouble() ?? 0));
    if (!mounted || _vc != mp) return;
    _archiveReplayDanmaku = items;
    if (items.isNotEmpty) {
      Log.i('archive', '已加载二刷回放弹幕 ${items.length} 条 fileId=$fid');
    }
  }

  void _pumpArchiveDanmaku() {
    if (!_danmakuOn || !AppSession.I.danmakuReplayArchive) return;
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized || !vc.value.isPlaying) return;
    if (_archiveReplayDanmaku.isEmpty) return;
    final pos = _localSeconds;
    if (pos < _lastReplayPosSec - 3.0) {
      for (final m in _archiveReplayDanmaku) {
        final mt = (m['mediaTime'] as num?)?.toDouble() ?? 0;
        if (mt > pos) {
          _replayedArchiveIds.remove((m['id'] ?? '').toString());
        }
      }
      _lastReplayPosSec = pos;
      return;
    }
    if (pos > _lastReplayPosSec + 5.0) {
      for (final m in _archiveReplayDanmaku) {
        final mt = (m['mediaTime'] as num?)?.toDouble() ?? 0;
        if (mt < pos - 1.5) {
          _replayedArchiveIds.add((m['id'] ?? '').toString());
        }
      }
    }
    var pushed = 0;
    for (final m in _archiveReplayDanmaku) {
      final id = (m['id'] ?? '').toString();
      final mt = (m['mediaTime'] as num?)?.toDouble() ?? 0;
      if (id.isEmpty || mt < _lastReplayPosSec - 0.3 || mt > pos + 0.4) {
        continue;
      }
      if (!_replayedArchiveIds.add(id)) continue;
      final text = (m['text'] ?? '').toString().trim();
      if (text.isEmpty) continue;
      final sender =
          (m['fromName'] ?? m['from'] ?? m['sender'] ?? '').toString();
      _pushDanmaku(text, sender: sender, color: _parseDanmakuColor(m['color']));
      pushed++;
      if (pushed >= 4) break;
    }
    _lastReplayPosSec = pos;
  }

  void _checkSkipIntroOutro() {
    final vc = _vc;
    final s = AppSession.I;
    if (vc == null || !vc.value.isInitialized || !vc.value.isPlaying) return;
    if (!s.skipEnabled || _seeking) return;
    final dur = _durationSeconds;
    final pos = _localSeconds;
    final intro = s.skipIntroSeconds;
    final outro = s.skipOutroSeconds;

    if (intro >= 5 &&
        dur > intro + 30 &&
        pos >= 0.5 &&
        pos < intro - 1.5 &&
        _skippedIntroKey != _loadedSourceKey) {
      _skippedIntroKey = _loadedSourceKey;
      _lastSeekAt = DateTime.now();
      final target = intro.toDouble();
      unawaited(vc.seekTo(Duration(seconds: intro)));
      unawaited(s.playbackCommand('seek', currentTime: target));
      return;
    }

    if (outro >= 5 &&
        dur > outro + 30 &&
        pos >= dur - outro &&
        pos < dur - 2 &&
        _skippedOutroKey != _loadedSourceKey &&
        !_autoNextFired) {
      _skippedOutroKey = _loadedSourceKey;
      _triggerArchiveIfNeeded(s, dur);
      if (s.remotePlayback.isNotEmpty) {
        _autoNextFired = true;
        unawaited(_playNext());
      } else {
        _lastSeekAt = DateTime.now();
        unawaited(vc.seekTo(Duration(milliseconds: ((dur - 1) * 1000).round())));
        unawaited(s.playbackCommand('seek', currentTime: dur - 1));
      }
    }
  }

  Future<void> _showSkipSettings() async {
    final s = AppSession.I;
    var enabled = s.skipEnabled;
    var intro = s.skipIntroSeconds;
    var outro = s.skipOutroSeconds;
    const presets = [0, 60, 90, 120, 150];

    final saved = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheet) => Container(
          decoration: BoxDecoration(
            color: D.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: D.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text('自动跳过片头片尾',
                          style: t(16, w: FontWeight.w700, color: D.text)),
                    ),
                    AppSwitch(
                      value: enabled,
                      onChanged: (v) => setSheet(() => enabled = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text('片头时长：${intro}s',
                        style: t(13.5, w: FontWeight.w600, color: D.text)),
                    const Spacer(),
                    if (_localSeconds > 5 && _localSeconds < 900)
                      TextButton(
                        onPressed: () => setSheet(() {
                          intro = _localSeconds.round();
                          enabled = true;
                        }),
                        child: Text('设为当前 ${_fmt(_localSeconds)}',
                            style: t(12, w: FontWeight.w600, color: D.green)),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final v in presets)
                      ChoiceChip(
                        label: Text(v == 0 ? '不跳' : '${v}s'),
                        selected: intro == v,
                        onSelected: (_) => setSheet(() => intro = v),
                      ),
                    ActionChip(
                      label: const Text('-10s'),
                      onPressed: () =>
                          setSheet(() => intro = (intro - 10).clamp(0, 3600)),
                    ),
                    ActionChip(
                      label: const Text('+10s'),
                      onPressed: () =>
                          setSheet(() => intro = (intro + 10).clamp(0, 3600)),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text('片尾时长：${outro}s',
                        style: t(13.5, w: FontWeight.w600, color: D.text)),
                    const Spacer(),
                    if (_durationSeconds > 30 &&
                        _durationSeconds - _localSeconds > 5 &&
                        _durationSeconds - _localSeconds < 900)
                      TextButton(
                        onPressed: () => setSheet(() {
                          outro = (_durationSeconds - _localSeconds).round();
                          enabled = true;
                        }),
                        child: Text(
                            '设为剩余 ${_fmt(_durationSeconds - _localSeconds)}',
                            style: t(12, w: FontWeight.w600, color: D.green)),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final v in presets)
                      ChoiceChip(
                        label: Text(v == 0 ? '不跳' : '${v}s'),
                        selected: outro == v,
                        onSelected: (_) => setSheet(() => outro = v),
                      ),
                    ActionChip(
                      label: const Text('-10s'),
                      onPressed: () =>
                          setSheet(() => outro = (outro - 10).clamp(0, 3600)),
                    ),
                    ActionChip(
                      label: const Text('+10s'),
                      onPressed: () =>
                          setSheet(() => outro = (outro + 10).clamp(0, 3600)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 46),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('保存并同步到房间'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final resp = await s.setSkipSettings(
      enabled: enabled,
      introSeconds: intro,
      outroSeconds: outro,
    );
    if (!mounted) return;
    if (resp['success'] != true) {
      _toast((resp['error'] ?? '保存失败').toString());
    }
  }

  String _activeMediaFileId(AppSession s) {
    if (_loadedSourceKey.startsWith('hongguo:')) return _loadedSourceKey;
    final pbFid = (s.playback['fileId'] ?? '').toString().trim();
    if (pbFid.isNotEmpty) return pbFid;
    final rpFid = (s.remotePlayback['fileId'] ?? '').toString().trim();
    if (rpFid.isNotEmpty) return rpFid;
    final qp = (s.remotePlayback['quarkPath'] ?? '').toString().trim();
    return qp.isNotEmpty ? 'remote:$qp' : '';
  }

  void _triggerArchiveIfNeeded(AppSession s, double durSec) {
    final fid = _activeMediaFileId(s);
    if (fid.isEmpty || _archivedFileId == fid) return;
    _archivedFileId = fid;
    Log.i('archive', '播放接近结尾，触发归档 fileId=$fid');
    unawaited(s.reportPlaybackEnded(
      fileId: fid,
      title: s.currentTitle == '未选片' ? '' : s.currentTitle,
      duration: durSec,
      sessionId: _watchSessionId,
    ));
  }

  void _checkAutoNext() {
    if (_isLivePlaying) return;
    if (_autoNextFired) return;
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized) return;
    final s = AppSession.I;
    final pos = vc.value.position;
    final dur = vc.value.duration;
    if (dur <= Duration.zero) return;
    final posMs = pos.inMilliseconds;
    final durMs = dur.inMilliseconds;
    if (durMs > 0 && posMs >= durMs - 2000) {
      _triggerArchiveIfNeeded(s, durMs / 1000.0);
    }
    if (s.remotePlayback.isEmpty) return;

    // ---- EOF 停滞判定 ----
    // 位置贴住结尾（差 2 秒以内）时，看它是否已经连续 2.5 秒没动。
    // 动了就重新计时；离开结尾就复位。
    if (durMs > 0 && posMs >= durMs - 2000) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (posMs == _eofPosMs) {
        if (now - _eofStillSinceMs > 2500) {
          _autoNextFired = true;
          _eofPosMs = -1;
          _eofStillSinceMs = 0;
          if (_sleepAfterEpisode) {
            _triggerSleepPause('本集已播完，定时关闭已暂停');
            return;
          }
          Log.i('player',
              'EOF 停滞判定 pos=$pos dur=$dur playing=${vc.value.isPlaying}');
          unawaited(_playNext());
          return;
        }
      } else {
        _eofPosMs = posMs;
        _eofStillSinceMs = now;
      }
    } else if (posMs < durMs - 2000) {
      _eofPosMs = -1;
      _eofStillSinceMs = 0;
    }

    // 结尾 1.5 秒内且已经停下（或已到结尾）
    final nearEnd = dur - pos <= const Duration(milliseconds: 1500);
    if (!nearEnd) {
      // 换了新的一集，位置回到开头，重置标记
      if (pos < dur - const Duration(seconds: 5)) _autoNextFired = false;
      return;
    }
    if (vc.value.isPlaying && pos < dur) return;
    _triggerArchiveIfNeeded(s, durMs / 1000.0);
    _autoNextFired = true;
    if (_sleepAfterEpisode) {
      _triggerSleepPause('本集已播完，定时关闭已暂停');
      return;
    }
    Log.i('player', '播放结束，自动切下一集');
    unawaited(_playNext());
  }

  /// 红果自动连播：按当前 vid 找到所属剧，再取它的下一集。
  ///
  /// 集号顺序以 `g.episodes` 按 `episode` 升序为准，不依赖列表原始顺序
  /// （片库里可能因为分批刮削/补全而乱序）。
  ///
  /// 找不到下一集时提示「已经是最后一集」，找到就走和手动选集
  /// 完全相同的路径（_playHongguoEpisode），保证两端的同步行为一致。
  Future<void> _playNextHongguo(String curVid) async {
    final s = AppSession.I;
    if (curVid.trim().isEmpty) {
      _toast('当前集没有 vid，无法连播');
      return;
    }
    final g = _groupByVid(curVid);
    if (g == null) {
      Log.i('hongguo', '自动连播：片库里找不到 vid=$curVid 所属的剧');
      _toast('片库里找不到这部剧，无法连播');
      return;
    }
    // 按集号升序排好，再找当前集的位置
    final eps = [...g.episodes]..sort((a, b) => a.episode.compareTo(b.episode));
    var idx = -1;
    for (var i = 0; i < eps.length; i++) {
      if (_episodeVid(eps[i]) == curVid) {
        idx = i;
        break;
      }
    }
    if (idx < 0) {
      Log.i('hongguo', '自动连播：当前 vid 不在剧集列表里 vid=$curVid 集数=${eps.length}');
      _toast('找不到当前集，无法连播');
      return;
    }
    if (idx + 1 >= eps.length) {
      Log.i('hongguo', '自动连播：已是最后一集 第${eps[idx].episode}集 共${eps.length}集');
      _toast('已经是最后一集了');
      // 最后一集播完 = 一起看完了整部剧。
      // 只在「房间里还有别人」时上报：一个人单独看完不算「一起看完」，
      // 否则统计里会混进单人记录。
      final me = (s.me['username'] ?? '').toString();
      final others =
          s.users.where((u) => (u['username'] ?? '').toString() != me).length;
      if (others > 0) {
        unawaited(s.markSeriesFinished(g.meta.id));
        Log.i('hongguo', '一起看完《${g.meta.title}》，已上报 seriesKey=${g.meta.id}');
      }
      return;
    }
    final next = eps[idx + 1];
    Log.i('hongguo',
        '自动连播 第${eps[idx].episode}集 → 第${next.episode}集（共${eps.length}集）');
    await _playHongguoEpisode(s, g, next);
  }

  Future<Map<String, dynamic>> _selectRoomCandidate(String candidate) {
    final s = AppSession.I;
    if (!s.localChatHistory) return s.selectFile(candidate);
    final version = s.selectionVersion;
    if (!roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'selectionVote') || version is! int) {
      return Future.value({'success': false, 'error': '换片投票能力尚未就绪'});
    }
    final operation = s.newOperationId();
    _beginLocalMeasurement(operation);
    return s.proposeSelection(candidate, selectionVersion: version, operationId: operation)
        .then((result) {
          if (result['success'] != true) widget.localMeasurements?.failed(operation);
          return result;
        });
  }

  Future<void> _playNext() async {
    if (AppSession.I.localChatHistory) {
      final s = AppSession.I;
      final current = (s.playback['fileId'] ?? '').toString();
      final index = s.queue.indexOf(current);
      if (index < 0 || index + 1 >= s.queue.length) {
        _toast('没有可投票的下一集');
        return;
      }
      final identity = _currentPlatformIdentity();
      final result = await _selectRoomCandidate(s.queue[index + 1]);
      if (mounted && identity == _currentPlatformIdentity() && result['success'] != true) {
        _toast('发起换片投票失败');
      }
      return;
    }
    final s = AppSession.I;

    // ---- 红果：走虚拟地址，服务端没有 playlist，得自己从片库算下一集 ----
    //
    // 为什么必须单独处理：红果的 remotePlayback.url 是
    // `https://hongguo.cdn/{sid}/{vid}`，服务端只当遥控器广播，
    // 它**不知道**这部剧有多少集、下一集是哪个 vid。
    // 所以 s.remoteNext() 一定返回失败（playlist 为空），
    // 用户就会看到「已经是最后一集了」——即使才播第 1 集。
    final hgUrl = (s.remotePlayback['url'] ?? '').toString();
    final hgCur = HongguoApi.parseFakeUrl(hgUrl);
    if (hgCur != null) {
      await _playNextHongguo(hgCur.vid);
      return;
    }

    // 云端直链播放：下一集从**片库**算。
    //
    // 片库是唯一数据源。以前问服务端要下一集，但服务端存的那份 playlist
    // 是上传时 slice(0,2000) 截断过的副本，整部剧超过 2000 集时后面几季
    // 根本不在里面（蜡笔小新 2467 集，第 10 季直接丢了）。
    // 而且服务端的 index 是它自己 findIndex 出来的，路径前缀不一致就归 0。
    //
    // 现在：本机片库有完整分集（季号已算好、顺序正确），直接在这里算。
    if (s.remotePlayback.isNotEmpty) {
      final rp = s.remotePlayback;

      // 1) 片库里的整部剧分集
      final libAll = _playlistFromLibrary(s);

      if (libAll.isNotEmpty) {
        // 2) 只保留当前这一季，下一集在本季内推进（不会串季）
        final season = _currentSeasonOf(libAll, rp);
        final seasonList = season > 0
            ? libAll.where((m) => _seasonOfItem(m) == season).toList()
            : libAll;
        final pool = seasonList.isNotEmpty ? seasonList : libAll;

        // 3) 定位当前集，下一集 = idx + 1
        final curIdx = _indexOfCurrentInPlaylist(pool, rp);
        if (curIdx >= 0 && curIdx + 1 < pool.length) {
          final next = pool[curIdx + 1];
          final nextQp = (next['quarkPath'] ?? '').toString();
          if (nextQp.isNotEmpty) {
            Log.i('player',
                '自动连播（片库）第$season季 ${curIdx + 1}/${pool.length} → ${curIdx + 2}');
            // 传整部剧的 playlist 让服务端存（它只用来算 index/给别端显示），
            // 但真正的下一集是我们自己算好的，不依赖它。
            final resp = await s.playRemote(
              quarkPath: nextQp,
              name: (next['name'] ?? '').toString(),
              playlist: libAll,
              index: libAll.indexOf(next),
            );
            if (!mounted) return;
            if (resp['success'] != true) {
              _toast((resp['error'] ?? '切集失败').toString());
            }
            return;
          }
        }
        if (curIdx >= 0) {
          _toast('这一季已经是最后一集了');
          return;
        }
        Log.i('player', '片库定位不到当前集，退回服务端 remote-next');
      }

      // 4) 片库没有这部剧（或定位失败）才问服务端。
      //    这条路径是兜底，正常情况走不到。
      final r = await s.remoteNext();
      if (!mounted) return;
      if (r['success'] != true) {
        _toast((r['error'] ?? '已经是最后一集了').toString());
        return;
      }
      final qp = (r['quarkPath'] ?? '').toString();
      if (qp.isEmpty) {
        _toast('下一集路径为空');
        return;
      }
      final resp = await s.playRemote(
        quarkPath: qp,
        name: (r['name'] ?? '').toString(),
      );
      if (!mounted) return;
      if (resp['success'] != true) {
        _toast((resp['error'] ?? '切集失败').toString());
      }
      return;
    }

    final cur = (s.playback['fileId'] ?? '').toString();
    final q = s.queue;
    var next = '';
    final idx = q.indexOf(cur);
    if (idx >= 0 && idx + 1 < q.length) {
      next = q[idx + 1];
    } else {
      final list = s.playableFiles;
      final i = list.indexWhere((f) => (f['id'] ?? '').toString() == cur);
      if (i >= 0 && i + 1 < list.length) {
        next = (list[i + 1]['id'] ?? '').toString();
      }
    }
    if (next.isEmpty) {
      _toast('已经是最后一部了');
      return;
    }
    final resp = await s.selectFile(next);
    if (!mounted) return;
    if (resp['success'] == false) _toast((resp['error'] ?? '切集失败').toString());
  }

  /// 锁定/解锁：锁定时隐藏所有控件并屏蔽手势，避免误触
  void _toggleLock() {
    setState(() {
      _locked = !_locked;
      // 每次进出锁定都让侧边钮回到可见，否则收起状态下解锁后
      // 会以为按钮丢了
      _lockedChipsVisible = true;
      // 解锁后把控件叫回来，不然画面上什么入口都没有
      if (!_locked) _controlsVisible = true;
    });
    if (!_locked) _startControlsTimer();
    Log.i('player', 'locked=$_locked');
  }


  // ---------- Kazumi 手势回调 ----------

  void _onSeekStart() {
    // 锁定状态下手势一律不生效：否则锁了还能拖动进度、调音量，
    // 「锁定」就形同虚设（防误触的意义全没了）。
    if (_locked) return;
    _vc?.pause();
  }





  // ================= 沉浸式播放器（对照深色客户端重构） =================

  Widget _player(bool playing, {bool expand = false}) {
    final s = AppSession.I;
    final dur = _durationSeconds;
    final pos = _seeking ? _seekPreview : _localSeconds;
    final rate = double.tryParse('${s.playback['playbackRate'] ?? 1}') ?? 1;
    final title = s.currentTitle;
    final media = MediaQuery.of(context);
    final width = media.size.width;
    final baseHeight = width * 9 / 16;
    final maxVerticalH = media.size.height * 0.60;
    final minVerticalH = baseHeight < maxVerticalH ? baseHeight : maxVerticalH;
    final portraitHeight = _fullscreen
        ? media.size.height
        : (_isVerticalVideo
            ? (media.size.height * 0.54).clamp(minVerticalH, maxVerticalH)
            : baseHeight);

    return AnimatedBuilder(
      animation: PlayerTuning.I,
      builder: (_, _) => PlayerPage(
      controller: _vc?.controller,
      expand: expand,
      interactionOptions: _interactionOptions,
      playbackRate: rate,
      onTemporaryRateStart: roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'temporaryRate') ? _startRoomTemporaryRate : null,
      onTemporaryRateEnd: roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'temporaryRate') ? _endRoomTemporaryRate : null,
      videoZoom: _videoZoom,
      onBrightnessDelta: (delta) => setState(() {
        _brightness = (_brightness + delta).clamp(0.05, 1);
      }),
      onVolumeDelta: (delta) {
        setState(() => _volume = (_volume + delta).clamp(0, 1));
        unawaited(_vc?.setVolume(_muted ? 0 : _volume));
      },
      onZoom: (scale) => setState(() => _videoZoom = scale),
      onSeekBy: (seconds) => _seekTo((_localSeconds + seconds).clamp(0, dur)),
      onGestureSeekStart: () => setState(() {
        _seeking = true;
        _seekPreview = _localSeconds;
      }),
      onGestureSeekUpdate: (delta) => setState(() {
        _seekPreview = (_seekPreview + delta * 0.25).clamp(0, dur);
      }),
      onGestureSeekEnd: (cancelled) {
        final target = _seekPreview;
        setState(() => _seeking = false);
        if (!cancelled) unawaited(_seekTo(target));
      },
      aspectRatio: _effectiveAspectRatio,
      initialized: _vc?.value.isInitialized ?? false,
      height: portraitHeight,
      fullscreen: _fullscreen,
      isLive: _isLivePlaying,
      onRefreshLive: _isLivePlaying ? () => unawaited(_reloadCurrentLive()) : null,
      liveDanmakuOn: LiveDanmakuPrefs.I.enabled,
      onToggleLiveDanmaku: _isLivePlaying ? () => unawaited(_toggleLiveDanmaku()) : null,
      audioOnly: _audioOnly,
      onToggleAudioOnly: _toggleAudioOnly,
      playing: playing,
      roomPaused: s.localChatHistory && _sourcePlayback.ready &&
          _vc?.value.isInitialized == true && !_isLivePlaying && s.playback['isPlaying'] == false,
      // 竖屏和全屏都跟随 _controlsVisible（用户要求：竖屏也要自动隐藏）。
      //
      // 注意这里**不能**写成 `_fullscreen ? _controlsVisible : true`：
      // 那样竖屏恒为 true，_startControlsTimer 把 _controlsVisible 设成
      // false 也没用，点画面切换同样失效（两个功能一起哑掉）。
      controlsVisible: _controlsVisible,
      lockedChipsVisible: _lockedChipsVisible,
      buffering: (_vc?.value.isBuffering ?? false) &&
          (!s.localChatHistory || s.playback['isPlaying'] == true),
      locked: _locked,
      danmakuOn: _danmakuOn,
      muted: _muted,
      brightness: _brightness,
      // 没载入影片时不要显示 00:00 / 00:00，用占位符更诚实
      positionText: dur > 0 ? _fmt(pos) : '--:--',
      durationText: dur > 0 ? _fmt(dur) : '--:--',
      rateLabel: '${rate}x',
      title: title,
      subtitle: _episodeSubtitle(s, title),
      mediaInfo: _mediaInfo,
      statusBadges: _playerStatusBadges(s),
      errorText: s.localChatHistory && _sourcePlayback.status.isNotEmpty
          ? _sourcePlayback.status
          : _showBufferRetry && _sourcePlayback.ready && _vc?.value.isBuffering == true &&
              s.localChatHistory && s.playback['isPlaying'] == true
              ? '缓冲时间较长' : null,
      progress: pos,
      maxProgress: dur,
      onSeekStart: _onSeekStart,
      onSeekUpdate: (v) => setState(() => _seekPreview = v),
      onSeekEnd: (v) async {
        setState(() => _seeking = false);
        await _seekTo(v);
      },
      onTap: _handlePlayerTap,
      onDoubleTap: _togglePlay,
      onLongPressStart: _onLongPressStart,
      onLongPressEnd: _onLongPressEnd,
      onPlayPause: _togglePlay,
      onNext: _playNext,
      onSeekBackward: () {
        final target = (_localSeconds - _interactionOptions.doubleTapSeconds).clamp(0, dur).toDouble();
        _seekTo(target);
      },
      onSeekForward: () {
        final target = (_localSeconds + _interactionOptions.doubleTapSeconds).clamp(0, dur).toDouble();
        _seekTo(target);
      },
      onToggleFullscreen: _toggleFullscreen,
      onToggleLock: _toggleLock,
      onToggleMute: _toggleMute,
      onCycleRate: _cycleRate,
      onQualityTap: _isLivePlaying ? _showLiveQualityMenu : _showQualityMenu,
      qualityLabel: _isLivePlaying
          ? (_livePlay?.activeQuality?.label ?? '画质')
          : AppSession.I.playbackQualityLabel,
      scaleMode: _scaleMode,
      subtitleConfig: _subtitleViewConfig(s),
      settingsPanel: _settingsPanelOpen
          ? PlayerSettingsPanel(
              scaleMode: _scaleMode,
              onScaleMode: (m) {
                AppSession.I.setVideoScaleMode(m);
                setState(() {});
              },
              qualityLabel: _isLivePlaying
                  ? (_livePlay?.activeQuality?.label ?? '画质')
                  : AppSession.I.playbackQualityLabel,
              onQuality: _isLivePlaying
                  ? () {
                      setState(() => _settingsPanelOpen = false);
                      _showLiveQualityMenu();
                    }
                  : _showQualityMenu,
              isLive: _isLivePlaying,
              onOpenLiveChannels: _isLivePlaying
                  ? () {
                      setState(() => _settingsPanelOpen = false);
                      _showLiveChannelsDrawer();
                    }
                  : null,
              liveDanmakuOn: LiveDanmakuPrefs.I.enabled,
              onToggleLiveDanmaku: _isLivePlaying
                  ? () => unawaited(_toggleLiveDanmaku())
                  : null,
              liveDanmakuFlyOn: LiveDanmakuPrefs.I.flyOnScreen,
              onToggleLiveDanmakuFly: _isLivePlaying
                  ? () => unawaited(_toggleLiveDanmakuFly())
                  : null,
              liveShieldCount: LiveDanmakuPrefs.I.shieldCount,
              onOpenLiveShieldWords: _isLivePlaying
                  ? () {
                      setState(() => _settingsPanelOpen = false);
                      unawaited(showLiveShieldWordsSheet(context));
                    }
                  : null,
              audioOnly: _audioOnly,
              onToggleAudioOnly: _toggleAudioOnly,
              backgroundAudioOnly: s.backgroundAudioOnly,
              onToggleBackgroundAudioOnly: () {
                s.setBackgroundAudioOnly(!s.backgroundAudioOnly);
                _syncPlaybackServices();
                setState(() {});
              },
              backgroundPlay: s.backgroundPlay,
              onToggleBackgroundPlay: () {
                s.setBackgroundPlay(!s.backgroundPlay);
                _syncPlaybackServices();
                setState(() {});
              },
              autoPip: s.autoPip,
              onToggleAutoPip: () {
                s.setAutoPip(!s.autoPip);
                _syncPlaybackServices();
                setState(() {});
              },
              rateLabel: '${rate}x',
              onRate: _cycleRate,
              skipLabel: s.skipEnabled
                  ? '头${s.skipIntroSeconds}s / 尾${s.skipOutroSeconds}s'
                  : '关闭',
              onSkipSettings: () {
                setState(() => _settingsPanelOpen = false);
                _showSkipSettings();
              },
              sleepTimerLabel: _sleepTimerLabel(),
              onSleepTimer: () {
                setState(() => _settingsPanelOpen = false);
                _showSleepTimerSheet();
              },
              abLoopLabel: _abLoopLabel(),
              onAbLoop: () {
                setState(() => _settingsPanelOpen = false);
                _showAbLoopSheet();
              },
              onForceSync: ((s.me['username'] ?? '').toString() ==
                          (s.roomState['ownerUsername'] ?? '').toString() ||
                      s.me['role'] == 'admin' ||
                      s.me['isSuperAdmin'] == true)
                  ? () async {
                      setState(() => _settingsPanelOpen = false);
                      final r = await AppSession.I.forceSyncRoom();
                      if (!mounted) return;
                      if (r['success'] != true) {
                        _toast((r['error'] ?? '同步失败').toString());
                      }
                    }
                  : null,
              undoPlaybackLabel: _undoPlaybackLabel(s),
              onUndoPlayback: _undoPlaybackLabel(s) == null
                  ? null
                  : () async {
                      setState(() => _settingsPanelOpen = false);
                      final r = await AppSession.I.undoPlaybackChange();
                      if (!mounted) return;
                      if (r['success'] != true) {
                        _toast((r['error'] ?? '撤回失败').toString());
                      }
                    },
              danmakuOn: _danmakuOn,
              onDanmakuToggle: () => unawaited(_setRoomDanmaku(!_danmakuOn)),
              onDanmakuSettings: () {
                setState(() => _settingsPanelOpen = false);
                _openDanmakuSettings();
              },
              replayArchivedDanmaku: s.danmakuReplayArchive,
              onToggleReplayArchive: () async {
                final next = !s.danmakuReplayArchive;
                await s.setDanmakuReplayArchive(next);
                if (next && _vc != null && _archiveReplayDanmaku.isEmpty) {
                  unawaited(_loadArchiveReplay(_vc!, s));
                }
                if (mounted) setState(() {});
              },
              onTrack: () {
                setState(() => _settingsPanelOpen = false);
                _showAudioTrack();
              },
              episodesSummary: _fullscreenEpisodesSummary(s),
              episodesBuilder: (_) => ListenableBuilder(
                listenable: AppSession.I,
                builder: (_, _) => _library(AppSession.I),
              ),
              audioTracks: _vc == null
                  ? const []
                  : [
                      for (final tr in _vc!.player.state.tracks.audio
                          .where((t) => t.id != 'no' && t.id != 'auto'))
                        (id: tr.id, label: _audioTrackLabel(tr)),
                    ],
              currentAudioTrackId: _vc?.player.state.track.audio.id ?? '',
              onSelectAudioTrack: _selectCurrentAudioTrack,
              onSubtitle: () {
                setState(() => _settingsPanelOpen = false);
                _showSubtitle();
              },
              subtitleSettingsLabel: '${s.subFontSize.round()}px',
              onSubtitleSettings: () {
                setState(() => _settingsPanelOpen = false);
                _openSubtitleSettings();
              },
              currentTitle: title,
              subtitleFileHint: (s.remotePlayback['quarkPath'] ?? '').toString(),
              onApplyOnlineSubtitle: _applyDownloadedSubtitle,
              subDelay: _subDelay,
              audioDelay: _audioDelay,
              onSyncOffsets: _applySyncOffsets,
              syncOffsetLabel: _syncOffsetLabel(),
              onSyncOffset: () {
                setState(() => _settingsPanelOpen = false);
                _showSyncOffsetSheet();
              },
              lightsOff: !s.lightsOn,
              onToggleLights: () async {
                final next = !s.lightsOn;
                final r = await AppSession.I.toggleLights(next);
                if (!mounted) return;
                if (r['success'] != true) {
                  _toast((r['error'] ?? '切换失败').toString());
                }
              },
              onInfo: _showMediaInfo,
              onScreenshot: _screenshot,
              onPiP: () {
                setState(() => _settingsPanelOpen = false);
                _enterPiP();
              },
              onClose: () => setState(() => _settingsPanelOpen = false),
              locked: _locked,
            )
          : null,
      onDanmakuToggle: () => unawaited(_setRoomDanmaku(!_danmakuOn)),
      onDanmakuSettings: _openDanmakuSettings,
      onDanmakuSend: _sendDanmakuDialog,
      onBack: () {
        // 返回键的语义（用户明确要求）：
        //   · 全屏时 → 先退出全屏（回到竖屏房间页）
        //   · 竖屏时 → 退出房间（回到首页），而不是什么都不做
        //
        // 之前 onBack 直接调 maybePop()，但外层 PopScope 是 canPop:false，
        // 结果只是退出全屏，用户以为「退不出房间」。
        if (_fullscreen) {
          _toggleFullscreen();
        } else {
          _exitRoom();
        }
      },
      softwareDecoder: _vc?.decoder == 'no',
      onChangeDecoder: _vc?.decoder != null && _sourcePlayback.ready && !_audioOnly
          ? _decoderAction(_vc!, _decoderScope) : null,
      onSync: () async {
        if (s.localChatHistory) {
          await _syncNewServerMedia(recover: true, retry: true);
          return;
        }
        await s.playbackCommand('force-sync');
      },
      onChat: () => setState(() => _tab = 0),
      onSettings: () {
        // 全屏时打开右侧设置面板，竖屏时回到房间设置 tab
        if (_fullscreen) {
          setState(() => _settingsPanelOpen = true);
        } else {
          setState(() => _tab = (_tab == 3) ? 0 : 3);
        }
      },
      onPiP: _enterPiP,
      onSelect: () {
        if (_isLivePlaying) {
          if (_fullscreen) {
            _showLiveChannelsDrawer();
          } else {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => LiveScreen(inRoom: true, streamResolver: widget.streamResolver)),
            );
          }
          return;
        }
        if (_fullscreen) {
          _showEpisodesDrawer();
        } else {
          setState(() => _tab = 1);
        }
      },
      onTrack: _showAudioTrack,
      onSubtitle: _showSubtitle,
      onInfo: _showMediaInfo,
      onScreenshot: _screenshot,
      onFlag: _addMarker,
      onJumpFlag: _jumpToMarker,
        danmakuLayer: _danmakuLayer(),
        // 锁定/解锁按钮已内置在 PlayerPage（左侧居中），不再用外部 lockLayer
        // lockLayer: _lockLayer(),
      ),
    );
  }
  /// 沉浸式播放区：视频铺满，标题/控件/进度全部浮在画面上
  /// 顶部副标题：对照 SyncWe 的「第 3 集 · S03E03.mp4」
  String _episodeSubtitle(AppSession s, String fileName) {
    if (_isLivePlaying) {
      final r = _liveRoom;
      if (r != null) {
        return [
          r.platform.label,
          r.displayAnchor,
          if (r.areaName.isNotEmpty) r.areaName,
        ].join(' · ');
      }
      return 'B站 / 抖音 实时直播通道';
    }
    final list = s.playableFiles;
    final idx = list.indexWhere(
        (f) => (f['id'] ?? '').toString() == (s.playback['fileId'] ?? '').toString());
    if (idx >= 0) {
      // 片名已经在标题里了，副标题只放「第几集 / 共几集 · 时长」，
      // 不再把同一个长文件名重复一遍（原来两行都是「第十季 台配 008…」）
      final dur = _durationSeconds;
      final parts = <String>[
        '第 ${idx + 1} 集',
        '共 ${list.length} 集',
        if (dur > 0) _fmt(dur),
      ];
      return parts.join(' · ');
    }
    if (fileName == '未选片') return '房间里还没有选片 · 点片库挑一部';
    return '${(s.roomState['name'] ?? s.roomState['id'] ?? '').toString()} · ${s.users.length} 人在看';
  }

  // ============================================================
  //  播放页（MD3）— 完全重写
  //  设计规范：Luxury/refined 影院感
  //    · 媒体边缘到边缘铺满，控件浮层（overlay）
  //    · 进度条独立一行，按钮行两端重中间轻
  //    · 左侧锁定 / 右侧功能区（非对称）
  //    · 间距落 4/8/12 栅格，数字等宽
  // ============================================================
  // ============================================================
  // 播放页（MD3 重写版）
  // 设计规范：Luxury/refined 影院感
  //  · 媒体边缘铺满，控件浮层                     
  //  · 顶部：左标题 + 右操作组（非对称）
  //  · 左侧：竖排锁定
  //  · 底部：进度条一行 + 播放控制一行 + 功能开关一行
  //  · 数字等宽（tabularFigures），间距落 4/8/12 栅格




  Widget _conversationHeader(AppSession s) => ColoredBox(
    color: const Color(0xFF0B0C13),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 2, 0),
      child: Row(children: [
        const Expanded(child: Text('房间聊天', style: TextStyle(color: Colors.white,
            fontSize: 17, fontWeight: FontWeight.w700))),
        IconButton(tooltip: '语音与视频',
          onPressed: () => showVideoCallControlSheet(context,
              partnerUsername: currentRoomCallPartner(s.roomState, s.users,
                  (s.me['username'] ?? '').toString())),
          icon: const Icon(Icons.mic_none_rounded, size: 20, color: Color(0xFFE2E4F1))),
        TextButton(onPressed: () => setState(() => _tab = 1),
          child: const Text('换片投票 ›', style: TextStyle(fontSize: 12, color: Color(0xFFC4CBF6)))),
        PopupMenuButton<int>(tooltip: '房间更多',
          icon: const Icon(Icons.more_vert, size: 18, color: Color(0xFFB1B4CA)),
          onSelected: (value) {
            if (value == 4) {
              showModalBottomSheet<void>(context: context,
                backgroundColor: const Color(0xFF171B35),
                isScrollControlled: true,
                builder: (_) => SafeArea(child: SingleChildScrollView(
                  child: ChatDisplaySettings(preferences: _chatDisplay))));
            } else {
              setState(() => _tab = value);
            }
          },
          itemBuilder: (_) => const [PopupMenuItem(value: 2, child: Text('房间成员')),
            PopupMenuItem(value: 4, child: Text('聊天显示')),
            PopupMenuItem(value: 3, child: Text('房间设置'))]),
      ]),
    ),
  );

  Widget _drawer(AppSession s) {
    return Column(
        children: [
          prism.Theme(
            data: buildPrismTheme(dark: true),
            child: _tab == 0 ? _conversationHeader(s) : _roomBar(s),
          ),
          Expanded(
            child: ColoredBox(
              color: const Color(0xFF0B0C13),
              // 只构建当前 tab，不要用 IndexedStack。
              //
              // IndexedStack 会保留全部 4 个 tab 的子树并让它们参与布局
              // （maintainState），而这里的分集面板带 2467 集网格、聊天是长列表。
              // 键盘弹出触发一次重排时，4 棵子树全要走一遍 —— 表现就是
              // 「点输入栏卡住」。旧版本用的就是 switch 按需构建，是后来
              // 改成 IndexedStack 才变卡的，这里改回去。
              //
              // 代价：切 tab 时另一个 tab 的滚动位置不保留。相比卡顿可以接受。
              child: switch (_tab) {
                1 => _library(s),
                2 => _members(s),
                3 => _settings(s),
                _ => _chat(s),
              },
            ),
          ),
        ],
      );
  }

  /// 房间条：头像 + 在线人数 + 集数 + 语音
  Widget _roomBar(AppSession s) {
    final pt = PlayerTuning.I;
    final name = (s.me['displayName'] ?? s.me['username'] ?? 'X').toString();

    // 集数徽标：云端播放显示「第 N 集 / 本季集数」，房间上传文件显示「片库 N」。
    //
    // 注意必须用**当前季**的集数，不能用 s.currentPlaylistTotal——
    // 那个是整部剧的总集数（2000），而正在看的是某一季（156 集），
    // 显示成「第 16 集 / 2000」会让人以为集数错乱。
    final bool remote = s.isRemotePlayback;
    final int total;
    final int cur;
    // ---- 红果优先：徽标显示「这部剧的集数」，不是 playlist 长度 ----
    //
    // 红果走虚拟地址，isRemotePlayback=true，但 remotePlayback.playlist
    // 是空的（服务器只当遥控器，不存列表）。如果先走 remote 分支，
    // _currentSeasonCounts 读到空 playlist 就返回 0——用户看到「0」。
    final hgBadge = _hongguoGroupForCurrent(s);
    if (hgBadge != null) {
      total = hgBadge.episodes.length;
      // 当前集：从虚拟地址的 vid 反查（兼容 vid 字段为空的老数据），
      // 兜底解析文件名里的「第N集」
      var ep = 0;
      final url = (s.remotePlayback['url'] ?? '').toString();
      final vu = HongguoApi.parseFakeUrl(url);
      if (vu != null) {
        for (final e in hgBadge.episodes) {
          final evid = e.vid.isNotEmpty ? e.vid : _vidFromKey(e.quarkPath);
          if (evid == vu.vid) {
            ep = e.episode;
            break;
          }
        }
      }
      if (ep == 0) {
        final f = s.fileById(s.playback['fileId']);
        final nm = (f?['originalName'] ?? '').toString();
        final m = RegExp(r'第\s*(\d+)\s*集').firstMatch(nm);
        ep = int.tryParse(m?.group(1) ?? '') ?? 0;
      }
      cur = ep;
      // 这条日志会被 ticker 每 700ms 触发一次（整页重建），
      // 无条件 Log.i 就是每 0.7 秒往磁盘写一行，播放时非常伤。
      // 只在数值真变化时记一次。
      final badgeKey = '$total|$cur|${vu?.vid}';
      if (badgeKey != _lastHgBadgeKey) {
        _lastHgBadgeKey = badgeKey;
        Log.i('roombar', '红果徽标 total=$total cur=$cur vid=${vu?.vid}');
      }
    } else if (remote) {
      final seasonInfo = _currentSeasonCounts(s);
      total = seasonInfo.total;
      cur = seasonInfo.cur;
    } else {
      total = s.playableFiles.length;
      cur = s.playableFiles.indexWhere((f) =>
              (f['id'] ?? '').toString() ==
              (s.playback['fileId'] ?? '')) +
          1;
    }

    final idlePillBg = Colors.white.withValues(alpha: 0.06);
    final idleBorder = Colors.white.withValues(alpha: 0.10);
    return ColoredBox(
      color: D.bgSoft,
      child: Container(
        key: _layoutKeys['roombar'],
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
        ),
        padding: EdgeInsets.fromLTRB(
            pt.roombarPadX, pt.roombarPadY, pt.roombarPadX, pt.roombarPadY),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: AppGlassPill(
                      preset: AppGlassPreset.tinted,
                      tintColor: _tab == 2 ? D.greenDim : idlePillBg,
                      onTap: () => setState(() => _tab = (_tab == 2) ? 0 : 2),
                      padding: const EdgeInsets.fromLTRB(2, 2, 7, 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              KeyedSubtree(
                                key: _layoutKeys['avatar'],
                                child: UserAvatar(
                                  displayName: name,
                                  avatarUrl: s.myAvatarUrl,
                                  size: pt.avatarSize,
                                  background: D.greenDim,
                                  foreground: D.green,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: KeyedSubtree(
                                  key: _layoutKeys['online'],
                                  child: Text(
                                    '${s.users.length}人',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t(
                                      pt.onlineSize,
                                      w: FontWeight.w600,
                                      color: _tab == 2 ? D.green : D.text,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  // 剧集胶囊（直播时显示「换台」，影视时显示「1/11 集」）
                  Material(
                    key: _layoutKeys['episode'],
                    color: _isLivePlaying
                        ? D.greenDim
                        : (_tab == 1 ? D.greenDim : idlePillBg),
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: (_isLivePlaying || _tab == 1)
                            ? D.green.withValues(alpha: 0.35)
                            : idleBorder,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        if (_isLivePlaying) {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => LiveScreen(inRoom: true, streamResolver: widget.streamResolver),
                            ),
                          );
                        } else {
                          setState(() => _tab = (_tab == 1) ? 0 : 1);
                        }
                      },
                      child: Container(
                        height: pt.episodeH,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _isLivePlaying
                                  ? Icons.live_tv_rounded
                                  : Icons.video_library_outlined,
                              size: 13.5,
                              color: (_isLivePlaying || _tab == 1)
                                  ? D.green
                                  : D.text2,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _isLivePlaying
                                  ? '换台'
                                  : (cur > 0 && total > 0
                                      ? '$cur/$total 集'
                                      : '选集 $total'),
                              maxLines: 1,
                              style: T2.tabular(t(
                                11.5,
                                w: FontWeight.w700,
                                color: (_isLivePlaying || _tab == 1)
                                    ? D.green
                                    : D.text2,
                              )),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (s.roomState['type'] == 'couple')
              VoiceCallEntry(
                isCoupleRoom: true,
                partnerUsername: currentRoomCallPartner(s.roomState, s.users,
                    (s.me['username'] ?? '').toString()),
              ),
            const SizedBox(width: 5),
            // 影院关灯快捷开关（与全屏菜单同步）
            AppGlassButton(
              size: pt.voiceH,
              iconSize: 15,
              tooltip: s.lightsOn ? '关灯' : '开灯',
              preset: AppGlassPreset.tinted,
              tintColor: !s.lightsOn ? D.greenDim : idlePillBg,
              foregroundColor: !s.lightsOn ? D.green : D.text2,
              icon: !s.lightsOn ? Icons.nights_stay_rounded : Icons.lightbulb_outline_rounded,
                onTap: () async {
                  final next = !s.lightsOn;
                  final r = await s.toggleLights(next);
                  if (!mounted) return;
                  if (r['success'] != true) {
                    _toast((r['error'] ?? '切换失败').toString());
                  }
                },
            ),
            const SizedBox(width: 5),
          ],
        ),
      ),
    );
  }


  Widget _library(AppSession s) {
    // ---- 红果优先：显示这部剧的全部分集 ----
    //
    // 红果走「虚拟地址 + 各自本地解密」，remotePlayback.playlist 是空的。
    // 如果先走云端分支，会拿到空 playlist，面板显示 0 集。
    final hgGroup = _hongguoGroupForCurrent(s);
    if (hgGroup != null) {
      return _hongguoEpisodeList(s, hgGroup);
    }
    // 红果地址存在但片库还没补全 → 显示加载态，不要掉进云端分支（会显示 0）
    final hgUrl = HongguoApi.parseFakeUrl(
        (s.remotePlayback['url'] ?? '').toString());
    if (hgUrl != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
            const SizedBox(height: 10),
            Text('正在读取分集…', style: t(12, color: D.text3)),
          ],
        ),
      );
    }

    // 云端直链播放时，片库面板改成显示「这一季的所有集」。
    if (s.isRemotePlayback) {
      return _remoteEpisodeList(s);
    }

    final list = s.playableFiles;
    return Column(
      children: [
        if (s.localChatHistory && _versions.options.length > 1)
          TextButton.icon(icon: const Icon(Icons.swap_horiz), label: const Text('切换本机片源'),
            onPressed: () async {
              final scope = (_currentPlatformIdentity(), s.selectionVersion, s.playback['fileId']);
              final id = await showModalBottomSheet<String>(context: context, builder: (ctx) =>
                SafeArea(child: ListView(shrinkWrap: true, children: [
                  const ListTile(title: Text('仅本机换源'), subtitle: Text('时长或剪辑不同可能导致画面不同步')),
                  if(s.roomState['capabilities']?['smartResolution']==true)
                    ListTile(leading: const Icon(Icons.speed), title: const Text('按解析速度择优'),
                      subtitle:const Text('仅比较同集最多 3 个版本，解析耗时不代表带宽'),
                      onTap:()=>Navigator.pop(ctx,'@smart')),
                  for (final f in _versions.options)
                    ListTile(title: Text('${f["provider"] == "openlist" ? "网盘" : f["provider"]} ${f["versionTags"] ?? ""}'),
                      subtitle: Text(_versions.failed.contains(f['id']) ? '上次播放失败' :
                        _versions.latency[f['id']] == null ? '尚未测速' : '解析耗时 ${_versions.latency[f["id"]]} ms'),
                      selected: f['id'] == _versions.current, onTap: () => Navigator.pop(ctx, f['id'])),
                ])));
              if (mounted && id != null && scope == (_currentPlatformIdentity(), s.selectionVersion, s.playback['fileId'])) {
                final choice = ++_choiceEpoch;
                if(id!='@smart'){
                  await _syncNewServerMedia(choose: id, recover: true, retry: true);
                  return;
                }
                final before=_versions.current;
                _toast('正在比较同集片源');
                final result=await s.sourceV2Post('resolve-version',body:{
                  'smart':true,'fileId':scope.$3,'selectionVersion':scope.$2,'resourceId':before,
                });
                if(!mounted||choice!=_choiceEpoch||before!=_versions.current||
                    scope!=(_currentPlatformIdentity(), s.selectionVersion, s.playback['fileId'])) {
                  return;
                }
                final winner=_versions.smartWinner(result);
                if(winner==null){_toast('暂时无法比较，请手动选源');return;}
                if(winner==before&&_sourcePlayback.ready){_toast('当前片源解析最快');return;}
                await _syncNewServerMedia(choose:winner,recover:true,retry:true,resolvedVersion:result);
              }
            }),
        _libraryToolbar(s),
        _queueStrip(s),
        Expanded(child: _libraryBody(s, list)),
      ],
    );
  }

  /// 当前播放的是不是红果的剧？是就返回片库里对应的剧。
  ///
  /// 两种识别方式：
  ///   ① 虚拟地址 https://hongguo.cdn/{sid}/{vid}（新链路，首选）
  ///   ② 文件名「剧名 第N集.mp4」匹配片库红果剧（兼容之前上传的老文件）
  SeriesGroup? _hongguoGroupForCurrent(AppSession s) {
    // ① 虚拟地址
    final url = (s.remotePlayback['url'] ?? '').toString();
    final hg = HongguoApi.parseFakeUrl(url);
    if (hg != null) {
      // seriesId 为空时（老数据 sourceId 没存 / URL 拼出双斜杠），
      // 不能靠 seriesId 匹配，改用 vid 反查片库：
      //   `hongguo:<sid>/<vid>` 的 key 里带着 sid，扫一遍就能找到剧。
      if (hg.seriesId.isEmpty) {
        final byVid = _groupByVid(hg.vid);
        if (byVid != null) {
          Log.i('roombar',
              '红果按 vid 反查到剧: ${byVid.meta.title} sid=${byVid.meta.sourceId} 集数=${byVid.episodes.length}');
          // 集数异常少（老数据只存了 1 集）→ 后台补全一次
          if (byVid.episodes.length <= 1) {
            final sid = _sidForGroup(byVid, hg.vid);
            if (sid.isNotEmpty) _ensureHongguoSeries(sid);
          }
          return byVid;
        }
        return null;
      }
      // 先按 id 找（收藏时 id = hg_<seriesId>）
      final id = 'hg_${hg.seriesId}';
      for (final g in LibraryStore.I.groups()) {
        if (g.meta.id == id) return g;
      }
      // 再按 sourceId 找（兼容 id 规则变化）
      for (final g in LibraryStore.I.groups()) {
        if (g.meta.sourceId == hg.seriesId) return g;
      }
      // 兜底：按 vid 反查（防止 sourceId 存错了）
      final byVid = _groupByVid(hg.vid);
      if (byVid != null) return byVid;
      // 片库里还没有这部剧 → 现场补一次（异步，下次 build 就有了）
      _ensureHongguoSeries(hg.seriesId);
      return null;
    }

    // ② 文件名匹配（兼容老的上传文件）
    final f = s.fileById(s.playback['fileId']);
    final name = (f?['originalName'] ?? '').toString().trim();
    if (name.isEmpty) return null;
    for (final g in LibraryStore.I.groups()) {
      if (!g.meta.isHongguo) continue;
      final t = g.meta.title.trim();
      if (t.isEmpty) continue;
      if (name.startsWith(t)) return g;
    }
    return null;
  }

  /// 取一部红果剧的 seriesId，多路兜底。
  ///
  /// 为什么需要兜底：`SeriesMeta.sourceId` 是后来才加的字段，
  /// 2.9.x 收藏的剧它是空的。空了会导致：
  ///   · `fakeUrl('', vid)` → `https://hongguo.cdn//{vid}`（双斜杠）
  ///   · 对面手机 `parseFakeUrl` 解析出空 sid → 片库匹配失败
  ///   · 徽标显示 0、分集面板空白、当前集不高亮
  ///
  /// 兜底顺序：
  ///   ① meta.sourceId
  ///   ② meta.id 形如 `hg_<sid>`
  ///   ③ 任意一集的 quarkPath `hongguo:<sid>/<vid>`
  String _sidForGroup(SeriesGroup g, [String vid = '']) {
    final direct = g.meta.sourceId.trim();
    if (direct.isNotEmpty) return direct;

    final id = g.meta.id.trim();
    if (id.startsWith('hg_') && id.length > 3) return id.substring(3);

    // 优先用指定 vid 那集的 key，其次任意一集
    if (vid.isNotEmpty) {
      final key = 'hongguo:$vid';
      for (final e in g.episodes) {
        if (e.quarkPath.contains(vid)) {
          final s = _sidFromKey(e.quarkPath);
          if (s.isNotEmpty) return s;
        }
      }
      // 忽略未使用的局部变量警告
      assert(key.isNotEmpty);
    }
    for (final e in g.episodes) {
      final s = _sidFromKey(e.quarkPath);
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  /// 用 vid 在片库里反查它属于哪部红果剧。
  ///
  /// 为什么需要：虚拟地址里的 seriesId 可能为空（老数据 sourceId 没存，
  /// 或 fakeUrl 拼出 `hongguo.cdn//{vid}` 双斜杠），这时按 sid 匹配全部失效。
  /// 但每集的 quarkPath 是 `hongguo:<sid>/<vid>`，vid 一定在，扫一遍即可。
  SeriesGroup? _groupByVid(String vid) {
    if (vid.trim().isEmpty) return null;
    final target = vid.trim();
    for (final g in LibraryStore.I.groups()) {
      // 不能只靠 meta.isHongguo（source == 'hongguo'）判断：
      // 老版本（2.9.x）写进片库的红果剧，SeriesMeta.source 是空串，
      // 只有 id 形如 `hg_<seriesId>`、集的 quarkPath 带 `hongguo:` 前缀。
      // 只认 source 会导致整部剧被 continue 跳过，
      // 表现就是「徽标能显示 82 集，但自动连播说找不到剧」。
      if (!_isHongguoGroup(g)) continue;
      for (final e in g.episodes) {
        final evid = _episodeVid(e);
        if (evid == target) {
          Log.i('hongguo', '_groupByVid 命中: ${g.meta.title} 第${e.episode}集');
          return g;
        }
      }
    }
    Log.i('hongguo', '_groupByVid 未命中 vid=$target');
    return null;
  }

  /// 判断一部剧是不是红果剧，兼容老数据。
  ///
  /// 三种认定方式（任一命中）：
  ///   ① `meta.source == 'hongguo'`（新数据）
  ///   ② `meta.id` 形如 `hg_<seriesId>`（收藏时固定这么生成）
  ///   ③ 任意一集的 quarkPath 以 `hongguo:` 开头
  bool _isHongguoGroup(SeriesGroup g) {
    if (g.meta.isHongguo) return true;
    if (g.meta.id.startsWith('hg_')) return true;
    for (final e in g.episodes) {
      if (e.quarkPath.startsWith('hongguo:')) return true;
    }
    return false;
  }

  /// 取一集的 vid，兼容 `vid` 字段为空的老数据。
  ///
  /// 老数据只有 `quarkPath = hongguo:<sid>/<vid>`，vid 要现场解出来。
  String _episodeVid(EpisodeMeta e) {
    if (e.vid.isNotEmpty) return e.vid;
    return _vidFromKey(e.quarkPath);
  }

  /// 正在补全的 seriesId，防重复请求
  final Set<String> _hgFetching = {};

  /// 片库里没有这部剧时，拉一次详情写进片库。
  ///
  /// 为什么需要：用户可能从「红果短剧」页直接点播，没先收藏。
  /// 这时片库面板读不到分集，徽标显示 0/0、网格空白。
  /// 现场补一次，下次 build 就有数据了（不会打断当前播放）。
  Future<void> _ensureHongguoSeries(String seriesId) async {
    if (seriesId.isEmpty) return;
    if (_hgFetching.contains(seriesId)) return;
    // 注意不要因为「已收藏」就跳过：老数据收藏了但只存了 1 集，
    // 这时需要重新拉一次把完整分集补进来。
    _hgFetching.add(seriesId);
    try {
      final d = await HongguoApi.I.webEpisodes(seriesId) ??
          await HongguoApi.I.detail(seriesId);
      if (d == null) return;
      final eps = (d['episodes'] is List)
          ? (d['episodes'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      await LibraryStore.I.saveHongguoSeries(
        seriesId: seriesId,
        title: (d['title'] ?? '').toString(),
        cover: (d['cover'] ?? '').toString(),
        abstract: (d['abstract'] ?? '').toString(),
        episodes: eps,
      );
      Log.i('hongguo', '自动补全片库 seriesId=$seriesId 分集=${eps.length}');
      if (mounted) setState(() {});
    } catch (e) {
      Log.i('hongguo', '自动补全失败: $e');
    } finally {
      _hgFetching.remove(seriesId);
    }
  }

  /// 红果剧的分集面板（复用云端那套 6×9 网格 + 翻页）。
  /// 从 `hongguo:<sid>/<vid>` 里取出 vid。
  ///
  /// 为什么需要：2.9.x 收藏的红果剧没有存 vid 字段（那时还没这个字段），
  /// 只有 quarkPath。取流和「当前集高亮」都要 vid，所以现场反解。
  String _vidFromKey(String key) {
    if (!key.startsWith('hongguo:')) return '';
    final rest = key.substring('hongguo:'.length);
    final slash = rest.indexOf('/');
    return slash < 0 ? '' : rest.substring(slash + 1);
  }

  /// 从 `hongguo:<sid>/<vid>` 里取出 seriesId。
  String _sidFromKey(String key) {
    if (!key.startsWith('hongguo:')) return '';
    final rest = key.substring('hongguo:'.length);
    final slash = rest.indexOf('/');
    return slash < 0 ? rest : rest.substring(0, slash);
  }

  /// 为 watch-progress 上报拼出元数据：来源 / 剧名 / 海报 / 聚合键 / 集号 / 远端地址。
  ///
  /// 为什么单独抽一个方法：进度每 10 秒上报一次，而这三类播放源
  /// （红果虚拟地址、夸克远端、房间本地文件）取元数据的方式完全不同，
  /// 塞在 Timer 回调里会变成一坨 if-else，还容易漏掉某个来源。
  ///
  /// 返回值顺序固定为 `(source, title, posterUrl, seriesKey, episode, remoteUrl)`，
  /// 用 record 而不是 Map，避免每 10 秒构造一次 Map 的开销。
  /// 上报一次观看进度（写观看历史，同步更新本地 history 并上送服务端）。
  ///
  /// 调用点：
  ///   · _progressTimer 每 10 秒一次（正常播放中）
  ///   · _openPlayer 成功后立刻一次（打开即算看过；续播刚 seek 时带 overridePositionSec 防止 0s 洗白原进度）
  ///   · dispose() / _openPlayer 切集释放旧播放器前各一次（补报最终进度）
  void _reportNow(
    _Mp mp, {
    double? overridePositionSec,
    String? overrideFileId,
    bool? isLiveOverride,
  }) {
    final session=AppSession.I;
    if(session.localChatHistory){
      if (identical(mp, _vc)) _reportDuration(session);
      final id=session.playback['fileId'], rev=session.playback['revision'];
      if (id is String && rev is int && session.connected &&
          session.roomState['capabilities']?['libraryActivity']==true &&
          !session.isLivePlayback && _sourcePlayback.matchesSelection(_currentPlatformIdentity(),session.selectionVersion) && identical(mp,_vc) &&
          mp.value.isInitialized && mp.value.position.inSeconds>0 &&
          (overrideFileId==null||overrideFileId==id)) {
        // Checkpoints store the projected server time, not the device position.
        // Do not replace valid history with an out-of-file time.
        final target = PlayerPlaybackTarget.fromSnapshot(session.playback, DateTime.now(),
            sinceReceived: _playbackReceiptClock.elapsed);
        if (_seeking || mp.value.isBuffering || target.pastEnd(_durationSeconds) ||
            (target.position - _localSeconds).abs() > 3) return;
        final key=(session.roomMembershipEpoch,id,rev,mp.value.position.inSeconds);
        if(_lastCheckpoint!=key){
          _lastCheckpoint=key;
          unawaited(LibrarySourceHub.I.checkpoint(id,rev,session.myPermissions['control']==true,
              _durationSeconds));
        }
      }
      return;
    }
    final live = isLiveOverride ?? _isLivePlaying;
    if (live) return;
    final id = (overrideFileId != null && overrideFileId.isNotEmpty)
        ? overrideFileId
        : () {
            final rawId = (AppSession.I.playback['fileId'] ?? '').toString();
            if (rawId.isEmpty && _loadedSourceKey.isEmpty) return '';
            return _historyIdFor(rawId);
          }();
    if (id.isEmpty || id.startsWith('live:')) return;
    final v = mp.value;
    final durSec = v.duration.inMilliseconds / 1000.0;
    if (!v.isInitialized || durSec <= 0) return;
    final rawPosSec = v.position.inMilliseconds / 1000.0;
    final now = DateTime.now();
    final posSec = resolveReportedPositionSec(
      playerPositionSec: rawPosSec,
      overridePositionSec: overridePositionSec,
      activeResumeTargetSec: _activeResumeTargetSec,
      activeResumeAt: _activeResumeAt,
      lastKnownPositionSec: _lastKnownPositionSec,
      durationSec: durSec,
      now: now,
    );
    if (_activeResumeTargetSec != null &&
        rawPosSec >= _activeResumeTargetSec! - 2.0) {
      _activeResumeTargetSec = null;
      _activeResumeAt = null;
    }
    if (posSec > 0) {
      _lastKnownPositionSec = posSec;
    }
    _activeReportFileId = id;
    final meta = _progressMeta(id);
    AppSession.I.reportProgress(
      id,
      posSec,
      durSec,
      source: meta.$1,
      title: meta.$2,
      posterUrl: meta.$3,
      seriesKey: meta.$4,
      episode: meta.$5,
      remoteUrl: meta.$6,
    );
  }

  /// 把服务端的 playback.fileId 换成适合写进观看历史的 id。
  ///
  /// 红果：服务端存的是 `remote:<uuid>`，历史要用 `hongguo:<vid>` 才能反查片库。
  /// 夸克/本地文件：原样返回。
  String _historyIdFor(String rawId) {
    // 0) 本机刚加载的源最准。
    //
    // _openPlayer 成功时会写 _loadedSourceKey（hongguo:<vid> 或
    // remote:<fileId>）。它代表「这台机器现在真正在播什么」，
    // 比服务端的 playback.fileId 更可靠——后者在刚切集时还是旧值。
    final lk = _loadedSourceKey;
    if (lk.startsWith('hongguo:')) return lk;
    if (lk.startsWith('remote:')) {
      // 剥掉重复的 remote: 前缀。
      // _loadedSourceKey 可能是 'remote:remote:/https:/...'
      // （拼 key 时 rp['fileId'] 本身已带 remote:），
      // 历史里要的是干净的一份 'remote:/https:/...'。
      var s = lk;
      while (s.startsWith('remote:remote:')) {
        s = 'remote:${s.substring('remote:remote:'.length)}';
      }
      return s;
    }
    final rp = AppSession.I.remotePlayback;
    // 1) 快照补全时已经算出 vid
    final hv = (rp['hongguoVid'] ?? '').toString();
    if (hv.isNotEmpty) return 'hongguo:$hv';
    // 2) 服务端推的 hongguo.cdn 假地址
    final hg = HongguoApi.parseFakeUrl((rp['url'] ?? '').toString());
    if (hg != null && hg.vid.isNotEmpty) return 'hongguo:${hg.vid}';
    return rawId;
  }

  (String, String, String, String, int, String) _progressMeta(String fileId) {
    // ---- 红果：fileId 形如 hongguo:<vid> ----
    //
    // 注意红果的 fileId 只带 vid 不带 sid（服务端 play-remote 传的是虚拟地址，
    // 回来的 fileId 就是 hongguo:vid）。所以要从 vid 反查剧。
    if (fileId.startsWith('hongguo:')) {
      final vid = fileId.substring('hongguo:'.length);
      final g = _groupByVid(vid);
      if (g != null) {
        final ep = g.episodes
            .where((e) => _episodeVid(e) == vid)
            .map((e) => e.episode)
            .firstOrNull;
        final epNum = ep ?? 0;
        return (
          'hongguo',
          epNum > 0 ? '${g.meta.title} 第$epNum集' : g.meta.title,
          g.meta.posterUrl,
          g.meta.id, // hg_<seriesId>
          epNum,
          HongguoApi.fakeUrl(_sidForGroup(g, vid), vid),
        );
      }
      // 片库里没有这部剧（比如从红果页直接点播没收藏）：
      // 至少把 source 和 vid 记下来，服务端能存进历史，
      // 用户之后补收藏了还能对上。
      //
      // 海报兜底：用 vid 反查不到剧，但 vid 可能属于某个已收藏的剧
      // （老数据 vid 字段为空时 _groupByVid 才失败）。这里再试一次
      // 「扫所有红果剧，看哪部的 quarkPath 里含这个 vid」。
      for (final g2 in LibraryStore.I.groups()) {
        if (!_isHongguoGroup(g2)) continue;
        for (final e2 in g2.episodes) {
          if (e2.quarkPath.endsWith('/$vid') || e2.quarkPath.contains(vid)) {
            return (
              'hongguo',
              e2.episode > 0 ? '${g2.meta.title} 第${e2.episode}集' : g2.meta.title,
              g2.meta.posterUrl,
              g2.meta.id,
              e2.episode,
              HongguoApi.fakeUrl(_sidForGroup(g2, vid), vid),
            );
          }
        }
      }
      return ('hongguo', '', '', 'hongguo:$vid', 0, '');
    }

    // ---- 夸克远端：fileId 形如 remote:<quarkPath> ----
    if (fileId.startsWith('remote:')) {
      final quarkPath = fileId.substring('remote:'.length);
      final slash = quarkPath.lastIndexOf('/');
      final fileName = slash >= 0 ? quarkPath.substring(slash + 1) : quarkPath;
      // 集号从文件名解析（第12集 / 12.mp4 / E12 等）
      final epNum = _episodeNumberFromName(fileName);

      // 从片库反查这部剧的海报和剧名。
      //
      // 只用精确路径查：夸克的「蜡笔小新 剧场版」目录下平铺着第 1 部到
      // 第 22 部，每部都是独立电影（独立豆瓣条目）。按目录匹配会把
      // A 电影的海报贴到 B 电影上。
      String poster = '';
      String title = '';
      String seriesKey = '';
      // 片库里的路径和播放路径可能差一段媒体前缀：
      //   片库： …-video/动漫/蜡笔小新 剧场版/xxx.ts
      //   播放： …-video/夸克自动转存测试/video/动漫/蜡笔小新 剧场版/xxx.ts
      // 直接查会 miss，所以两种都试一次。
      final ep = _libraryEpisodeFor(quarkPath);
      if (ep != null) {
        final series = LibraryStore.I.seriesById(ep.seriesId);
        if (series != null) {
          poster = series.posterUrl;
          title = series.title;
          // seriesKey 用剧 id，不能用目录——
          // 否则同目录下的多部电影在首页会被当成同一部合并掉。
          seriesKey = series.id;
        }
      }
      if (title.isEmpty) {
        // 片库里没这部剧：标题用净化后的文件名，
        // seriesKey 用完整文件路径（保证每部片各自独立一条记录）
        title = LibraryStore.cleanEpisodeTitle(fileName);
        seriesKey = quarkPath;
      } else if (epNum > 0) {
        title = '$title 第$epNum集';
      }
      return ('quark', title, poster, seriesKey, epNum, '');
    }

    // ---- 房间本地文件 ----
    //
    // fileId 是服务端分配的 UUID，和片库的键（完整网盘路径）对不上，
    // 没法可靠地反查海报。本地文件本来就少看，不值得为它做模糊匹配
    // （匹配错了反而显示成别的剧的海报，更误导）。
    // 所以这里只带文件名，海报留空，界面显示「无海报」占位。
    final f = AppSession.I.fileById(fileId);
    final name = (f?['originalName'] ?? '').toString();
    final epNum = _episodeNumberFromName(name);
    return ('local', name, '', '', epNum, '');
  }

  /// 从文件名里抠出集号，认不出来返回 0。
  ///
  /// 只处理最常见的几种：第12集 / 第 12 话 / EP12 / E12 / S01E12 / 纯数字文件名。
  /// 认不出来不算错——很多电影就一个文件，没有集号是正常的。
  int _episodeNumberFromName(String name) {
    if (name.isEmpty) return 0;
    final patterns = [
      RegExp(r'第\s*(\d+)\s*[集话話期]'),
      RegExp(r'[Ss]\d+[Ee](\d+)'),
      RegExp(r'[Ee][Pp]?\s*(\d+)'),
      RegExp(r'^(\d+)[.\s_-]'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(name);
      final n = int.tryParse(m?.group(1) ?? '');
      if (n != null && n > 0) return n;
    }
    return 0;
  }

  Widget _hongguoEpisodeList(AppSession s, SeriesGroup g) {
    // 按集号排序，保证网格顺序正确
    final eps = [...g.episodes]..sort((a, b) => a.episode.compareTo(b.episode));
    final total = eps.length;
    final pageCount =
        total > 0 ? ((total + _remotePageSize - 1) ~/ _remotePageSize) : 1;

    // 当前集：优先从虚拟地址里的 vid 反查（新链路），
    // 兜底从文件名「第N集」解析（兼容老的上传文件）
    var curEp = 0;
    final url = (s.remotePlayback['url'] ?? '').toString();
    final hg = HongguoApi.parseFakeUrl(url);
    if (hg != null) {
      for (final e in eps) {
        // 老数据的 vid 字段可能是空的（2.9.x 收藏时没存），
        // 但 quarkPath 里一定有 `hongguo:<sid>/<vid>`，从那里反解
        final evid = e.vid.isNotEmpty ? e.vid : _vidFromKey(e.quarkPath);
        if (evid == hg.vid) {
          curEp = e.episode;
          break;
        }
      }
    }
    if (curEp == 0) {
      final f = s.fileById(s.playback['fileId']);
      final name = (f?['originalName'] ?? '').toString();
      final m = RegExp(r'第\s*(\d+)\s*集').firstMatch(name);
      curEp = int.tryParse(m?.group(1) ?? '') ?? 0;
    }
    final curIdx = eps.indexWhere((e) => e.episode == curEp);
    Log.i('episode-panel',
        '红果面板 total=$total curEp=$curEp curIdx=$curIdx '
        'vid=${hg?.vid} 首集vid=${eps.isNotEmpty ? eps.first.vid : ""}');

    if (curIdx >= 0 && curIdx != _lastFollowedIndex) {
      _lastFollowedIndex = curIdx;
      final target = _pageOfEpisode(curIdx);
      if (target != _remotePage) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_userPagedAway && _remotePage != target) {
            setState(() => _remotePage = target);
          }
        });
      }
    }

    final page = _remotePage.clamp(0, pageCount - 1);
    final from = page * _remotePageSize;
    final to = (from + _remotePageSize).clamp(0, total);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(g.meta.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(13.5, w: FontWeight.w700, color: D.text)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        '红果',
                        if (total > 0) '共 $total 集',
                        if (curEp > 0) '第 $curEp 集',
                      ].join(' · '),
                      style: t(11.5, w: FontWeight.w500, color: D.text3),
                    ),
                  ],
                ),
              ),
              if (pageCount > 1) ...[
                _pageBtn(Icons.chevron_left, page > 0, () {
                  setState(() {
                    _remotePage = page - 1;
                    _userPagedAway = true;
                  });
                }),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('${page + 1}/$pageCount',
                      style: t(12, w: FontWeight.w600, color: D.text2)),
                ),
                _pageBtn(Icons.chevron_right, page < pageCount - 1, () {
                  setState(() {
                    _remotePage = page + 1;
                    _userPagedAway = true;
                  });
                }),
              ],
            ],
          ),
        ),
        Divider(height: 1, color: D.line),
        Expanded(
          child: total <= 0
              ? Center(child: Text('这部剧还没有分集', style: t(12, color: D.text3)))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.5,
                  ),
                  itemCount: to - from,
                  itemBuilder: (_, i) {
                    final idx = from + i;
                    final e = eps[idx];
                    final active = idx == curIdx;
                    return GestureDetector(
                      onTap: active
                          ? null
                          : () => _playHongguoEpisode(s, g, e),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active
                              ? D.green.withValues(alpha: 0.18)
                              : D.card,
                          borderRadius: BorderRadius.circular(8),
                          border: active
                              ? Border.all(color: D.green, width: 1.5)
                              : null,
                        ),
                        child: Text(
                          '${e.episode}',
                          style: t(13,
                              w: FontWeight.w700,
                              color: active ? D.green : D.text2),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 从房间片库面板点红果的某一集：取流 → 本机解密 → 同步切播。
  Future<void> _playHongguoEpisode(
      AppSession s, SeriesGroup g, EpisodeMeta e) async {
    if (s.localChatHistory) {
      _toast('此平台仅支持授权 App 同步，请从本房片源发起换片投票');
      return;
    }
    final identity = _currentPlatformIdentity();
    // 老数据（2.9.x 收藏）没有 vid 字段，只有 quarkPath 里的
    // `hongguo:<sid>/<vid>`，现场反解，不能直接判空。
    final vid = e.vid.isNotEmpty ? e.vid : _vidFromKey(e.quarkPath);
    if (vid.isEmpty) {
      _toast('这一集没有 vid，无法取流');
      return;
    }
    // 整季列表（按集号升序），预取要用
    final eps = [...g.episodes]..sort((a, b) => a.episode.compareTo(b.episode));

    final localPath = await _decryptHongguoVid(vid, e.episode);
    if (!mounted || identity != _currentPlatformIdentity() || s.localChatHistory) return;
    if (localPath == null) {
      if (mounted) _toast('第 ${e.episode} 集解密失败（网络问题，可再点一次）');
      return;
    }

    // 向服务器广播一个**虚拟地址**，两台手机各自本地解密。
    //
    // 为什么不用上传：上传要 11 秒，而两台手机反正都要解密，
    // 各解各的更快，服务器也不必存文件。服务端只校验地址格式
    // （https + 非内网），hongguo.cdn 这个域名不会被真正请求。
    //
    // seriesId 兜底：g.meta.sourceId 可能为空（老数据没存），
    // 空了会拼出 `hongguo.cdn//{vid}` 双斜杠，对面手机解析不出 sid，
    // 片库匹配失败 → 徽标显示 0、分集面板空白。
    // 从本集的 quarkPath（`hongguo:<sid>/<vid>`）或 g.meta.id（`hg_<sid>`）反解。
    final sid = _sidForGroup(g, vid);
    if (sid.isEmpty) {
      Log.i('hongguo', '缺少 seriesId: id=${g.meta.id} sourceId=${g.meta.sourceId} 集数=${g.episodes.length}');
    }
    final fake = HongguoApi.fakeUrl(sid, vid);
    Log.i('hongguo', '播放 第${e.episode}集 sid=${sid.isEmpty ? "(空)" : sid} vid=$vid url=$fake');
    await s.playRemote(url: fake, name: '${g.meta.title} 第${e.episode}集');
    if (!mounted || identity != _currentPlatformIdentity() || s.localChatHistory) return;

    // 本机立刻播本地文件，不等服务器、不下载
    HongguoPrefetch.remember(vid, localPath);
    // 换集必须清掉自动连播的防重入标记：
    // 上一集结尾时置了 true，不清的话新集播完不会再触发连播。
    // （_checkAutoNext 里的兜底重置依赖 dur 已经刷新，新集刚加载时
    //   dur 还是旧值，靠不住，所以这里显式清。）
    _autoNextFired = false;
    await _openPlayer(PlayableSource('file://$localPath'), 'hongguo:$vid', ++_loadSeq);

    // 预取后面 3 集（只解密，不上传）
    HongguoPrefetch.I.schedule(
      seriesTitle: g.meta.title,
      seriesId: g.meta.sourceId,
      episodes: eps,
      currentEpisode: e.episode,
    );
  }

  /// 解密某一集，返回本地路径；失败返回 null（带一次重试）。
  Future<String?> _decryptHongguoVid(String vid, int ep) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await HongguoApi.I.play(vid);
      final p = (r?['path'] ?? '').toString();
      if (p.isNotEmpty) return p;
      if (attempt == 0) {
        Log.i('hongguo', '第 $ep 集解密失败，1 秒后重试');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    return null;
  }

  /// 云端播放时的集数列表（带分页）。
  ///
  /// 一季可能有上千集，一次全渲染会卡，所以分页：每页 60 集。
  /// 一页 54 集 = 6 列 × 9 行，正好铺满竖屏片库面板。
  /// 用户明确要求「6*9 刚好布满」，不要留半页空白也不要滚动。
  static const int _remotePageSize = 54;
  int _remotePage = 0;

  /// 上一次自动定位到的集号，用于判断要不要重新跟页。
  ///
  /// 为什么需要：用户切到某一集时，片库面板应该**自动翻到那一集所在的页**，
  /// 而不是永远停在第 1 页让他手动翻几十页去找。
  int _lastFollowedIndex = -1;

  /// 用户手动翻过页。
  ///
  /// 为 true 时不再自动跟当前集，否则用户点「下一页」会被立刻拽回来，
  /// 看起来就是「翻页按钮没反应」。
  /// 切季 / 换片时自动复位。
  bool _userPagedAway = false;

  /// 上一次自动定位时所在的季，用于判断是否需要复位 _userPagedAway。
  int _lastAutoSeason = -1;

  /// 上一次打印的集数面板诊断 key，避免每帧刷屏
  String _lastPanelDiag = '';

  /// 计算某一集所在的页码
  int _pageOfEpisode(int index) {
    if (index < 0) return 0;
    return index ~/ _remotePageSize;
  }

  String _partnerVideoLabel(AppSession s) {
    for (final p in VoiceService.I.peers.values) {
      if (p.name.isNotEmpty) return p.name;
    }
    final partner = currentRoomCallPartner(s.roomState, s.users,
        (s.me['username'] ?? '').toString());
    return partner.isEmpty ? '通话' : partner;
  }

  /// 退出房间：停止播放 + 清本地播放状态 + 返回首页。
  ///
  /// 为什么不能只 Navigator.pop：
  ///   · 播放器还在跑（退出后还有声音）
  ///   · 本地的 remotePlayback 还留着，下次进房间又自动接上同一集，
  ///     用户看到的就是「退出之后继续播放还是之前的集数」
  Future<void> _exitRoom() async {
    // 1. 只停本地播放器（省电、不占音频焦点）；视频通话若未主动挂断则保留，退回首页悬浮小窗继续显示
    try {
      await _vc?.pause();
    } catch (_) {}

    // 2. 不动 remotePlayback，也不给服务端发 pause。
    //
    // 用户要的是「重进房间自动接着播」，所以：
    //   · remotePlayback 里的 url / playlist / index 全部保留
    //     → 重进房间 _syncMedia 看到 url 就会自动开播
    //     → 片库面板也照常显示全集（之前清空整个 map 导致 0 集）
    //   · 不发 playback-command('pause')
    //     → 服务端 isPlaying 保持 true，_applyRemoteState 不会把
    //       刚初始化好的播放器又暂停掉

    if (!mounted) return;

    // 3. 退出到首页，而不是回到「上一页」。
    //
    // 用户可能从两个地方进房间：
    //   · 首页「一起看」→ push RoomScreen              → pop 一次就回首页
    //   · 首页「片库」→ 点剧 → 点集 → push RoomScreen
    //     → pop 一次只回到剧集详情页（用户反馈「退出还是片库」）
    // 所以用 popUntil 一路弹回根路由。
    Navigator.of(context).popUntil((route) => route.isFirst);

    // 4. tab 复位必须放在 pop 之后。
    //
    // 顺序很重要：pop 会重建 HomeScreen，如果在 pop 之前发通知，
    // 旧 State 可能已经 dispose、新 State 还没 addListener，
    // 通知就丢了（用户看到的就是「退出后还停在片库 tab」）。
    // 用 postFrame 再发一次，确保新 State 已经挂上监听。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      homeTabRequest.value = HomeTab.watch;
    });
  }

  /// 播放页的集数面板（网格 + 翻页）。
  ///
  /// 三条硬要求（用户提的）：
  ///   ① 用小格子铺满，铺满就翻页（不是长列表）
  ///   ② **只显示当前这一季**的集数，不要混进别的季
  ///   ③ 切到下一集后不能消失
  ///
  /// ③ 的成因：切集时服务端会重发 remote-playback，如果新广播没带 playlist，
  /// 之前的列表就丢了。所以这里做了兜底——没有 playlist 时用「当前季的集数
  /// + 集号网格」占位，而不是显示空白。
  /// 播放页分集面板要用的「当前季列表」，带缓存。
  ///
  /// 为什么必须缓存：_ticker 每 700ms setState 重建整页，
  /// 这个函数每次都要遍历整部剧 2467 集并跑正则解析季号
  /// （蜡笔小新）。不缓存的话每秒几十次全量正则 → 播放页卡死。
  ///
  /// 缓存键 = 播放路径 + 片库版本 + 季号。任何一项变了才重算。
  ({List<Map<String, dynamic>> list, int season})? _seasonListCache;
  String _seasonListKey = '';

  ({List<Map<String, dynamic>> list, int season}) _seasonList(
      AppSession s) {
    final rp = s.remotePlayback;
    final qp = (rp['quarkPath'] ?? '').toString();
    final ver = LibraryStore.I.episodeCount;

    // 缓存键必须能区分「换了一集」。只放 selfSeason 不够：
    // 文件名不含季号时（如「云端视频.mp4」）selfSeason=0，
    // 同一季内换集就会命中旧缓存，面板高亮停在上一集。
    // 所以把 name 和 index 也编进去。
    final selfSeason =
        _seasonOfItem({'name': (rp['name'] ?? '').toString()});
    final key = '$qp|$ver|$selfSeason|${rp['name']}|${rp['index']}';
    if (key == _seasonListKey && _seasonListCache != null) {
      return _seasonListCache!;
    }

    // 片库优先，服务端 playlist 兜底
    List<Map<String, dynamic>> all = _playlistFromLibrary(s);
    if (all.isEmpty) {
      final raw = rp['playlist'];
      if (raw is List && raw.isNotEmpty) {
        all = [
          for (final it in raw)
            if (it is Map) Map<String, dynamic>.from(it),
        ];
      }
    }

    final season = _currentSeasonOf(all, rp);
    List<Map<String, dynamic>> out = all;
    if (season > 0 && all.isNotEmpty) {
      final same = all.where((m) => _seasonOfItem(m) == season).toList();
      if (same.isNotEmpty) {
        out = same;
      } else {
        Log.i('episode-panel',
            '季=$season 在 ${all.length} 项里一个都没匹配到，不展示整部剧');
        out = const [];
      }
    }

    final r = (list: out, season: season);
    _seasonListKey = key;
    _seasonListCache = r;
    return r;
  }

  Widget _remoteEpisodeList(AppSession s) {
    final rp = s.remotePlayback;

    // ---- 1~2. 当前季列表（带缓存，见 _seasonList）----
    final resolved = _seasonList(s);
    final curSeason = resolved.season;
    var playlist = resolved.list;

    final total = playlist.isNotEmpty
        ? playlist.length
        : (s.currentPlaylistTotal > 0 ? s.currentPlaylistTotal : 0);

    // 诊断日志：排查「没法翻页」时能直接看出过滤前后各多少集。
    // 只在数据真变化时打，否则每 700ms 的 tick 会刷屏。
    final diagKey = '$curSeason|${playlist.length}|$total';
    if (_lastPanelDiag != diagKey) {
      _lastPanelDiag = diagKey;
      Log.i('episode-panel',
          '季=$curSeason 过滤后=${playlist.length} total=$total '
          'pageSize=$_remotePageSize pageCount=${(total + _remotePageSize - 1) ~/ _remotePageSize}');
    }

    // 当前集在本季列表里的下标
    //
    // 关键：过滤后列表变了，不能再用服务端的 index（那是整部剧里的位置），
    // 必须按 quarkPath 在本季列表里重新定位。
    // 之前直接用 rp['index']，过滤成 156 集后 index=483 越界，
    // pageCount 算出来是 1，于是「没法翻页」。
    final curQuarkPath = (rp['quarkPath'] ?? '').toString();
    final curName = (rp['name'] ?? '').toString();
    int curIdx = -1;
    if (playlist.isNotEmpty) {
      if (curQuarkPath.isNotEmpty) {
        curIdx = playlist.indexWhere(
            (m) => _sameQuarkPath(curQuarkPath, (m['quarkPath'] ?? '').toString()));
      }
      // 路径没匹配上就按文件名匹配
      if (curIdx < 0 && curName.isNotEmpty) {
        curIdx = playlist.indexWhere(
            (m) => (m['name'] ?? '').toString() == curName);
      }
      // 还没匹配上：用服务端 index，但要夹到合法范围
      if (curIdx < 0) {
        final rawIdx =
            (rp['index'] is num) ? (rp['index'] as num).toInt() : -1;
        if (rawIdx >= 0 && rawIdx < playlist.length) curIdx = rawIdx;
      }
    }

    // ---- 3. 分页：每页铺满就翻 ----
    final pageCount =
        total > 0 ? ((total + _remotePageSize - 1) ~/ _remotePageSize) : 1;

    // 当前集变了 → 自动翻到它所在的页。
    //
    // 用 _userPagedAway 明确表示「用户手动翻过页」，而不是靠把
    // _lastFollowedIndex 设成 -2 这种取巧——那样下一帧
    // curIdx != -2 又成立，会立刻把用户拽回当前集所在页，
    // 表现就是「翻页按钮点了没反应」。
    if (!_userPagedAway && curIdx >= 0 && curIdx != _lastFollowedIndex) {
      _lastFollowedIndex = curIdx;
      final target = _pageOfEpisode(curIdx);
      if (target != _remotePage) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_userPagedAway && _remotePage != target) {
            setState(() => _remotePage = target);
          }
        });
      }
    }
    // 当前集换到别的季（或换片）时，清掉「用户手动翻页」标记，
    // 让新内容重新自动定位。
    if (curIdx >= 0 && _lastAutoSeason != curSeason) {
      _lastAutoSeason = curSeason;
      _userPagedAway = false;
    }

    final page = _remotePage.clamp(0, pageCount - 1);
    final from = page * _remotePageSize;
    final to =
        total > 0 ? (from + _remotePageSize).clamp(0, total) : 0;

    return Column(
      children: [
        // ---- 顶部：剧名 + 进度 + 翻页 ----
        Container(
          color: D.bgSoft,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.currentTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t(13.5, w: FontWeight.w700, color: D.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _episodeMetaText(curSeason, total, curIdx),
                      style: t(11.5, w: FontWeight.w500, color: D.text3),
                    ),
                  ],
                ),
              ),
              if (pageCount > 1) ...[
                _pageBtn(Icons.chevron_left, page > 0, () {
                  setState(() {
                    _remotePage = page - 1;
                    _userPagedAway = true; // 手动翻页后不自动跟
                  });
                }),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('${page + 1}/$pageCount',
                      style: t(12, w: FontWeight.w600, color: D.text2)),
                ),
                _pageBtn(Icons.chevron_right, page < pageCount - 1, () {
                  setState(() {
                    _remotePage = page + 1;
                    _userPagedAway = true;
                  });
                }),
                if (curIdx >= 0 && _pageOfEpisode(curIdx) != page) ...[
                  const SizedBox(width: 6),
                  Material(
                    color: D.greenDim,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => setState(() {
                        _remotePage = _pageOfEpisode(curIdx);
                        _lastFollowedIndex = curIdx;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        child: Text('回到当前',
                            style: t(11, w: FontWeight.w700, color: D.green)),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        Container(
          height: 1,
          color: Colors.white.withValues(alpha: 0.06),
        ),

        // ---- 集号网格：小格子铺满，满了就翻页 ----
        Expanded(
          child: total <= 0
              ? Center(
                  child: Text('暂无集数信息',
                      style: t(12, color: D.text3)),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    // 6 列小格子，一屏能铺满一页
                    crossAxisCount: 6,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.5,
                  ),
                  itemCount: to - from,
                  itemBuilder: (_, i) {
                    final idx = from + i;
                    final active = idx == curIdx;
                    // 有 playlist 时用真实集号，没有就用序号
                    int label = idx + 1;
                    String? tip;
                    if (playlist.isNotEmpty && idx < playlist.length) {
                      final m = playlist[idx];
                      final ep = (m['episode'] as num?)?.toInt() ?? 0;
                      if (ep > 0) label = ep;
                      final t2 = (m['title'] ?? '').toString().trim();
                      if (t2.isNotEmpty) tip = t2;
                    }
                    return _episodeCell(
                      idx: idx,
                      label: label,
                      active: active,
                      tooltip: tip,
                      onTap: () {
                        if (playlist.isNotEmpty && idx < playlist.length) {
                          final m = playlist[idx];
                          _playRemoteAt(
                            s,
                            m,
                            (m['name'] ?? '').toString(),
                          );
                        } else {
                          // 没有 playlist：只能按「下一集」逐步推进
                          _playRemoteByIndex(s, idx);
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 集数面板的副标题：「第 2 季 · 共 156 集 · 第 16 集」
  String _episodeMetaText(int season, int total, int curIdx) {
    final parts = <String>[
      if (season > 0) '第 $season 季',
      if (total > 0) '共 $total 集',
      if (curIdx >= 0) '第 ${curIdx + 1} 集',
    ];
    return parts.isEmpty ? '云端播放中' : parts.join(' · ');
  }

  /// 当前播放的是第几季（从 playlist 或 playback 里推）
  /// 当前季的（集数, 当前第几集）。
  ///
  /// 和片库面板用同一套过滤逻辑，保证「徽标显示 16/156」和
  /// 「面板里第 16 格高亮」永远一致。
  ({int total, int cur}) _currentSeasonCounts(AppSession s) {
    final rp = s.remotePlayback;
    // 直接复用 _seasonList 的缓存结果：它和面板是同一份数据，
    // 分开各算一遍的话每帧要跑两轮 2467 集正则。
    final resolved = _seasonList(s);
    final playlist = resolved.list;
    if (playlist.isEmpty) {
      final t = s.currentPlaylistTotal;
      return (total: t, cur: s.currentEpisodeIndex);
    }

    // 定位当前集
    final qp = (rp['quarkPath'] ?? '').toString();
    final nm = (rp['name'] ?? '').toString();
    var idx = -1;
    if (qp.isNotEmpty) {
      idx = playlist.indexWhere(
          (m) => _sameQuarkPath(qp, (m['quarkPath'] ?? '').toString()));
    }
    if (idx < 0 && nm.isNotEmpty) {
      idx = playlist.indexWhere((m) => (m['name'] ?? '').toString() == nm);
    }
    return (total: playlist.length, cur: idx >= 0 ? idx + 1 : 0);
  }

  /// 在片库里找某个播放路径对应的那一集。
  ///
  /// 实际匹配逻辑在 LibraryStore.episodeByPlayPath（首页也要用同一套），
  /// 这里只负责把当前的媒体前缀传进去。
  EpisodeMeta? _libraryEpisodeFor(String playPath) {
    return LibraryStore.I.episodeByPlayPath(
      playPath,
      mediaPrefix: AppSession.I.quarkMediaPrefix,
    );
  }

  /// 按红果 vid 反查片库集，返回 (quarkPath, 集号)。找不到返回 null。
  (String, int)? _libraryEpisodeForVid(String vid) {
    final e = LibraryStore.I.episodeByVid(vid);
    if (e == null) return null;
    return (e.quarkPath, e.episode);
  }

  /// 从片库取某个文件所属剧的分集列表。
  ///
  /// 只按 seriesId 精确匹配，**不做目录前缀猜测**。
  ///
  /// 为什么不能用目录前缀：夸克那套目录结构里，「蜡笔小新 剧场版」下面
  /// 平铺着第 1 部到第 22 部，每部都是一个独立电影（独立的豆瓣条目、
  /// 独立的海报和片名）。按目录匹配会把这 22 部当成同一部剧的 22 集，
  /// 结果就是「视频是对的，但海报和剧名是别的电影」。
  ///
  /// 匹配不上就返回空——徽标显示「片库 0」比显示错误的剧名好。
  List<Map<String, dynamic>> _playlistFromLibraryFor(String curPath) {
    if (curPath.isEmpty) return const [];
    final hit = _libraryEpisodeFor(curPath);
    if (hit == null) {
      Log.i('roombar', '片库未命中 curPath=${curPath.split('/').last}');
      return const [];
    }
    final series = LibraryStore.I.seriesById(hit.seriesId);
    if (series == null) {
      Log.i('roombar', '片库命中集但找不到剧 seriesId=${hit.seriesId}');
      return const [];
    }

    // 这部剧的所有集（片库里 episode 已经挂在 seriesId 下）
    final eps = LibraryStore.I
        .groups()
        .where((g) => g.meta.id == hit.seriesId)
        .expand((g) => g.episodes)
        .toList();
    // 单集也要返回：剧场版这类就是一部一个文件，
    // 返回空的话面板什么都不显示，用户以为片库没数据。
    if (eps.isEmpty) return const [];

    final out = <Map<String, dynamic>>[
      for (final e in eps)
        {
          'quarkPath': e.quarkPath,
          'name': e.title.isNotEmpty
              ? e.title
              : (e.quarkPath.contains('/')
                  ? e.quarkPath.substring(e.quarkPath.lastIndexOf('/') + 1)
                  : e.quarkPath),
          'episode': e.episode,
          'season': e.season,
        },
    ];
    Log.i('roombar',
        '片库分集：${out.length} 集 剧="${series.title}" id=${series.id.split('/').last}');
    return out;
  }

  /// 当前播放文件对应的片库分集列表
  ///
  /// 带缓存：这个函数被 700ms 的 ticker 每帧调用，而它要遍历整部剧
  /// 2467 集（蜡笔小新）。不缓存的话每秒几十次全量遍历，白烧 CPU。
  /// 键是播放路径 —— 同一集重复调用直接返回上次结果。
  List<Map<String, dynamic>> _playlistFromLibrary(AppSession s) {
    final rp = s.remotePlayback;
    final qp = (rp['quarkPath'] ?? '').toString();
    if (qp.isEmpty) return const [];
    // 片库变更时自动失效：LibraryStore 每次改动都会 notifyListeners，
    // 用它的集数当版本号，够用且不用额外挂监听。
    final ver = '${LibraryStore.I.episodeCount}';
    final key = '$qp|$ver';
    if (key == _libListKey && _libListCache != null) return _libListCache!;
    final list = _playlistFromLibraryFor(qp);
    _libListKey = key;
    _libListCache = list;
    return list;
  }

  String _libListKey = '';
  List<Map<String, dynamic>>? _libListCache;

  /// 从一条 playlist 项里取季号。
  ///
  /// **优先从文件名解析**，因为服务端的 season 字段可能全是 1
  /// （早期导入时季号没识别对，2000 集全记成第 1 季）。
  /// 文件名里通常写着「第二季 004」「第三季 台配 005」这种，更可靠。
  int _seasonOfItem(Map<String, dynamic> m) {
    // 1) 文件名里的「第X季」
    final name = (m['name'] ?? '').toString();
    final cn = RegExp(r'第\s*([一二三四五六七八九十百\d]{1,3})\s*季').firstMatch(name);
    if (cn != null) {
      final raw = cn.group(1)!;
      final n = int.tryParse(raw) ?? _cnToInt(raw);
      if (n > 0) return n;
    }
    // 2) 路径里的 /S10/ 这种目录名
    final qp = (m['quarkPath'] ?? '').toString();
    final dir = RegExp(r'/(?:S|Season\s*)(\d{1,2})/', caseSensitive: false)
        .firstMatch(qp);
    if (dir != null) {
      final n = int.tryParse(dir.group(1)!) ?? 0;
      if (n > 0) return n;
    }
    // 3) 退回服务端字段
    final sn = (m['season'] as num?)?.toInt() ?? 0;
    return sn > 0 ? sn : 0;
  }

  /// 中文数字转 int（一~九十九）
  static int _cnToInt(String s) {
    const digits = {
      '一': 1, '二': 2, '三': 3, '四': 4, '五': 5,
      '六': 6, '七': 7, '八': 8, '九': 9,
    };
    if (s == '十') return 10;
    if (s.contains('十')) {
      final parts = s.split('十');
      final tens = parts[0].isEmpty ? 1 : (digits[parts[0]] ?? 0);
      final ones = parts.length > 1 && parts[1].isNotEmpty
          ? (digits[parts[1]] ?? 0)
          : 0;
      return tens * 10 + ones;
    }
    return digits[s] ?? 0;
  }

  /// 路径规范化：用于跨来源比较 quarkPath。
  ///
  /// 播放路径是服务端换过链的，带 OpenList 挂载前缀
  /// 「夸克自动转存测试/video」；而片库 playlist 里的路径没有这一段。
  /// 直接字符串比永远不相等，于是「播第 10 季，片库面板显示第 1 季」。
  ///
  /// 做法：去掉这两段已知的中间层，统一分隔符，再去掉首尾斜杠。
  static String _normMatchPath(String p) {
    var s = p.trim().replaceAll('\\', '/');
    if (s.isEmpty) return '';
    for (final seg in const ['夸克自动转存测试/video/', '夸克自动转存测试/']) {
      s = s.replaceAll(seg, '');
    }
    // 挂载点前缀（https:/pan.quark.cn/list#/...）也去掉：
    // 只要相对媒体根的尾巴，两边就能对上。
    final idx = s.indexOf('/video/');
    if (idx >= 0) s = s.substring(idx + '/video/'.length);
    s = s.replaceAll(RegExp(r'/+'), '/');
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// 两条 quarkPath 是否指向同一个文件。
  ///
  /// 播放路径和片库路径可能差着挂载点/中间层前缀（见 [_normMatchPath]），
  /// 规范化后仍可能一头带前缀一头不带，所以再允许后缀互含。
  static bool _sameQuarkPath(String a, String b) {
    final x = _normMatchPath(a);
    final y = _normMatchPath(b);
    if (x.isEmpty || y.isEmpty) return false;
    if (x == y) return true;
    return x.endsWith('/$y') || y.endsWith('/$x');
  }

  /// 取路径的 basename（去掉 query/fragment）
  static String _baseName(String p) {
    var s = p.trim().replaceAll('\\', '/');
    final q = s.indexOf('?');
    if (q >= 0) s = s.substring(0, q);
    final h = s.indexOf('#');
    if (h >= 0) s = s.substring(0, h);
    if (s.isEmpty) return '';
    final i = s.lastIndexOf('/');
    return i >= 0 ? s.substring(i + 1) : s;
  }

  /// 在 [playlist] 里定位 [rp] 描述的当前集，返回下标（找不到返回 -1）。
  ///
  /// 三级匹配：规范化路径 → name 精确 → 服务端 index。
  int _indexOfCurrentInPlaylist(
      List<Map<String, dynamic>> playlist, Map<String, dynamic> rp) {
    if (playlist.isEmpty) return -1;
    final qp = (rp['quarkPath'] ?? '').toString();
    if (qp.isNotEmpty) {
      for (var i = 0; i < playlist.length; i++) {
        if (_sameQuarkPath(qp, (playlist[i]['quarkPath'] ?? '').toString())) {
          return i;
        }
      }
    }
    final nm = (rp['name'] ?? '').toString();
    if (nm.isNotEmpty) {
      final wantBase = _baseName(nm);
      for (var i = 0; i < playlist.length; i++) {
        if ((playlist[i]['name'] ?? '').toString() == nm) return i;
      }
      if (wantBase.isNotEmpty) {
        for (var i = 0; i < playlist.length; i++) {
          if (_baseName((playlist[i]['name'] ?? '').toString()) == wantBase) {
            return i;
          }
        }
      }
    }
    final idx = (rp['index'] is num) ? (rp['index'] as num).toInt() : -1;
    if (idx >= 0 && idx < playlist.length) return idx;
    return -1;
  }

  int _currentSeasonOf(
      List<Map<String, dynamic>> playlist, Map<String, dynamic> rp) {
    // 0) 当前集自己的文件名就带季号时，直接用。
    //
    // 「第十季 台配 007 对讲机好复杂哦.mp4」这种名字已经写明了第 10 季，
    // 再去 playlist 里定位反而是引入风险的地方（路径前缀不一致 / 服务端
    // index 被夹成 0 都会指错）。文件名是唯一事实源，先信它。
    final selfSeason =
        _seasonOfItem({'name': (rp['name'] ?? '').toString()});
    if (selfSeason > 1) {
      _logSeasonDiag('name-self', selfSeason);
      return selfSeason;
    }

    // 1) 规范化 quarkPath 比较
    //
    // 播放路径带 OpenList 挂载前缀「夸克自动转存测试/video」，playlist 项
    // 没有，精确字符串比永远失败 → 退到 index=0 → 第一季 → 面板显示第 1 季。
    final qp = (rp['quarkPath'] ?? '').toString();
    if (qp.isNotEmpty && playlist.isNotEmpty) {
      for (final m in playlist) {
        if (_sameQuarkPath(qp, (m['quarkPath'] ?? '').toString())) {
          final sn = _seasonOfItem(m);
          if (sn > 0) {
            _logSeasonDiag('path', sn);
            return sn;
          }
        }
      }
      // 精确路径（老数据，两边都没前缀）也认
      for (final m in playlist) {
        if ((m['quarkPath'] ?? '').toString() == qp) {
          final sn = _seasonOfItem(m);
          if (sn > 0) {
            _logSeasonDiag('path', sn);
            return sn;
          }
        }
      }
    }
    // 2) 按 name 的 basename 精确比较
    final nm = _baseName((rp['name'] ?? '').toString());
    if (nm.isNotEmpty && playlist.isNotEmpty) {
      for (final m in playlist) {
        final itemName = _baseName((m['name'] ?? '').toString());
        if (itemName == nm) {
          final sn = _seasonOfItem(m);
          if (sn > 0) {
            _logSeasonDiag('name', sn);
            return sn;
          }
        }
        final itemBase = _baseName((m['quarkPath'] ?? '').toString());
        if (itemBase.isNotEmpty && itemBase == nm) {
          final sn = _seasonOfItem(m);
          if (sn > 0) {
            _logSeasonDiag('name', sn);
            return sn;
          }
        }
      }
    }
    // 3) 退回 index 位置那一项
    final idx = (rp['index'] is num) ? (rp['index'] as num).toInt() : -1;
    if (idx >= 0 && idx < playlist.length) {
      final sn = _seasonOfItem(playlist[idx]);
      if (sn > 0) {
        _logSeasonDiag('index', sn);
        return sn;
      }
    }
    // 最后：从当前播放的 name 解析
    final rawName = (rp['name'] ?? '').toString();
    if (rawName.isNotEmpty) {
      return _seasonOfItem({'name': rawName});
    }
    return 0;
  }

  /// 季号来源诊断日志，走 _lastPanelDiag 同一套去重，别刷屏。
  String _lastSeasonSrcDiag = '';

  void _logSeasonDiag(String src, int season) {
    final key = '$src|$season';
    if (_lastSeasonSrcDiag == key) return;
    _lastSeasonSrcDiag = key;
    Log.i('episode-panel', 'season 来源=$src season=$season');
  }

  /// 单个集号小格子
  Widget _episodeCell({
    required int idx,
    required int label,
    required bool active,
    String? tooltip,
    required VoidCallback onTap,
  }) {
    return AppSquircleCard(
      color: active ? D.green : D.card,
        onTap: onTap,
        onLongPress: tooltip == null ? null : () => _toast('$label · $tooltip'),
        child: Center(
          child: Text(
            '$label',
            style: t(
              13,
              w: FontWeight.w700,
              color: active ? D.onAccent : D.text2,
            ),
          ),
        ),
    );
  }


  /// 分页按钮
  Widget _pageBtn(IconData icon, bool enabled, VoidCallback onTap) {
    return Material(
      color: enabled ? D.card2 : D.card.withValues(alpha: 0.4),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(
            icon,
            size: 18,
            color: enabled ? D.text2 : D.text3.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }



  /// 播放列表里点某一集
  Future<void> _playRemoteAt(
      AppSession s, Map<String, dynamic> item, String name) async {
    if (s.localChatHistory) {
      _toast('请从本房片源发起换片投票');
      return;
    }
    final qp = (item['quarkPath'] ?? '').toString();
    if (qp.isEmpty) {
      _toast('这一集没有路径信息');
      return;
    }
    // 带上完整 playlist 和这一集的下标：不带的话服务端会把房间状态里的
    // playlist 清空、index 归 0，片库面板就会退回第 1 季。
    final rpList = s.remotePlayback['playlist'];
    final playlist = (rpList is List && rpList.isNotEmpty)
        ? [
            for (final it in rpList)
              if (it is Map) Map<String, dynamic>.from(it),
          ]
        : _playlistFromLibrary(s);
    final idx = playlist.indexWhere(
        (m) => _sameQuarkPath(qp, (m['quarkPath'] ?? '').toString()));
    final resp = await s.playRemote(
      quarkPath: qp,
      name: name,
      playlist: playlist,
      index: idx,
    );
    if (!mounted) return;
    if (resp['success'] != true) {
      _toast((resp['error'] ?? resp['message'] ?? '切集失败').toString());
    }
  }

  /// 只有序号时（没有完整 playlist），走 remote-next 逐集推进太慢，
  /// 这里用序号请求服务端按 index 切集。
  Future<void> _playRemoteByIndex(AppSession s, int index) async {
    if (s.localChatHistory) {
      _toast('请从本房片源发起换片投票');
      return;
    }
    // 服务端 remote-next 只支持「下一集」，所以这里先算差值：
    // 如果目标就是下一集，直接调；否则提示用户用片库页切。
    final curIdx = (s.remotePlayback['index'] is num)
        ? (s.remotePlayback['index'] as num).toInt()
        : -1;
    if (index == curIdx) {
      return;
    }
    if (index == curIdx + 1) {
      final r = await s.remoteNext();
      if (!mounted) return;
      if (r['success'] == true) {
        // 同样要带 playlist + index，否则服务端把列表清空、index 归 0，
        // 面板又退回第 1 季。
        final rpList = s.remotePlayback['playlist'];
        final playlist = (rpList is List && rpList.isNotEmpty)
            ? [
                for (final it in rpList)
                  if (it is Map) Map<String, dynamic>.from(it),
              ]
            : _playlistFromLibrary(s);
        final qp = (r['quarkPath'] ?? '').toString();
        final rIdx =
            (r['index'] is num) ? (r['index'] as num).toInt() : -1;
        await s.playRemote(
          quarkPath: qp,
          name: (r['name'] ?? '').toString(),
          playlist: playlist,
          index: rIdx,
        );
      } else {
        _toast((r['error'] ?? '切集失败').toString());
      }
      return;
    }
    _toast('请到「片库」里点这一集');
  }

  static const _modeOrder = ['sequential', 'loop', 'single', 'shuffle'];
  static const _modeLabels = {
    'sequential': '顺序',
    'loop': '循环',
    'single': '单曲',
    'shuffle': '随机',
    'category': '分类',
  };

  String _modeLabel(String mode) => _modeLabels[mode] ?? mode;

  Future<void> _cycleMode() async {
    final cur = AppSession.I.queueMode;
    final idx = _modeOrder.indexOf(cur);
    final next = _modeOrder[(idx + 1) % _modeOrder.length];
    final resp = await AppSession.I.setQueueMode(next);
    if (!mounted) return;
    if (resp['success'] == false) {
      _toast(AppSession.I.lastError ?? '切换失败');
    }
  }

  /// 队列条：横向显示待播列表，点即播放，点 × 移出
  Widget _queueStrip(AppSession s) {
    final q = s.queueFiles;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Row(
        children: [
          GestureDetector(
            onTap: _cycleMode,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: D.greenDim,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.repeat, size: 13, color: D.green),
                  const SizedBox(width: 5),
                  Text(_modeLabel(s.queueMode),
                      style: t(12, w: FontWeight.w700, color: D.greenDeep)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: q.isEmpty
                ? Text('队列空 · 在下面片库点「＋」加入',
                    style: t(11.5, w: FontWeight.w500, color: D.text3))
                : SizedBox(
                    height: 32,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: q.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        final f = q[i];
                        final id = (f['id'] ?? '').toString();
                        final isCur = id == (s.playback['fileId'] ?? '').toString();
                        return GestureDetector(
                          onTap: () async {
                            final resp = await _selectRoomCandidate(id);
                            if (resp['success'] == false && mounted) {
                              _toast((resp['error'] ?? '播放失败').toString());
                            }
                          },
                          onLongPress: () async {
                            final resp = await s.queueRemove([id]);
                            if (resp['success'] == false && mounted) {
                              _toast((resp['error'] ?? '移出失败').toString());
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isCur ? D.green : D.card2,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${i + 1}. ${(f['originalName'] ?? '')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(11.5,
                                  w: FontWeight.w600,
                                  color: isCur ? Colors.white : D.text2),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _libraryToolbar(AppSession s) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => s.loadFiles(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: D.card2,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('刷新',
                  style: t(12.5, w: FontWeight.w700, color: D.text2)),
            ),
          ),
          const Spacer(),
          Text('${s.playableFiles.length} 部', style: t(12, w: FontWeight.w500, color: D.text2, height: 1.35)),
        ],
      ),
    );
  }

  Future<void> _showMediaInfo() async {
    final s = AppSession.I;
    final title = s.currentTitle;
    final v = _vc?.value;
    final size = v?.size;
    final res = (size != null && size.width > 0 && size.height > 0)
        ? '${size.width.toInt()} × ${size.height.toInt()}'
        : '未知';
    final rate = _vc?.value.playbackSpeed ?? 1.0;
    final buffering = _vc?.value.isBuffering ?? false;
    final pos = _localSeconds;
    final dur = _durationSeconds;
    final q = s.playbackQualityLabel;
    final total = s.playableFiles.length;
    final curIdx = s.playableFiles.indexWhere(
        (f) => (f['id'] ?? f['fileId'] ?? '') == s.playback['fileId']);
    final ep = total > 0 ? '${curIdx + 1} / $total' : '—';
    final buffered = buffering
        ? '缓冲中…'
        : '${(pos / (dur > 0 ? dur : 1) * 100).clamp(0, 100).toStringAsFixed(0)}%';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: D.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('画面信息', style: t(17, w: FontWeight.w800, color: D.text)),
              const SizedBox(height: 14),
              _infoLine('当前影片', title),
              _infoLine('分辨率', res),
              _infoLine('播放速率', '${rate.toStringAsFixed(2)}×'),
              _infoLine('清晰度', q),
              _infoLine('缓冲', buffered),
              _infoLine('进度', '${_fmt(pos)} / ${_fmt(dur)}'),
              _infoLine('片库位置', ep),
              _infoLine('播放内核', 'libmpv (media_kit)'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(k, style: t(12.5, w: FontWeight.w500, color: D.text3)),
          ),
          Expanded(
            child: Text(v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: t(13, w: FontWeight.w700, color: D.text)),
          ),
        ],
      ),
    );
  }

  Future<void> _screenshot() async {
    final vc = _vc;
    if (vc == null) {
      _toast('当前没有可截取的画面');
      return;
    }
    _busyMedia = true;
    if (mounted) setState(() {});
    try {
      final watermark = AppVisualPreferences.I.watermark.value;
      final source = await vc.screenshot();
      if (source == null || source.isEmpty) {
        _toast('截图失败：内核未返回画面');
        return;
      }
      final bytes = await screenshotBytes(source, enabled: watermark);
      final name = 'SyncWatch_${DateTime.now().millisecondsSinceEpoch}.png';

      // 必须写进系统相册（MediaStore），不能只放 App 私有目录：
      // getApplicationDocumentsDirectory() 是 /data/data/<pkg>/app_flutter，
      // 相册和图库应用根本扫不到，用户按了截图在相册里找不到。
      // gal 在 Android 10+ 走 MediaStore.Images，无需存储权限；
      // Android 9 及以下需要 WRITE_EXTERNAL_STORAGE，已在 manifest 声明。
      try {
        await Gal.putImageBytes(Uint8List.fromList(bytes), name: name);
        if (mounted) _toast('已保存到相册 → $name');
        return;
      } on GalException catch (e) {
        Log.i('shot', 'Gal 保存失败：$e');
        // 权限被拒时先申请一次再重试，用户可能在系统弹窗里点过拒绝
        if (e.type == GalExceptionType.permissionDenied) {
          try {
            final granted = await Gal.requestPermission();
            if (granted) {
              await Gal.putImageBytes(
                  Uint8List.fromList(bytes), name: name);
              if (mounted) _toast('已保存到相册 → $name');
              return;
            }
          } catch (e2) {
            Log.i('shot', 'Gal 重试仍失败：$e2');
          }
        }
      }

      // 兜底：相册写入失败时至少留一份在 App 目录，并把路径告诉用户
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(bytes);
      if (mounted) _toast('相册写入失败，已存到应用目录 → $name');
    } catch (e) {
      if (mounted) _toast('截图失败：$e');
    } finally {
      if (mounted) setState(() => _busyMedia = false);
    }
  }

  String _audioTrackLabel(AudioTrack tr) {
    final parts = <String>[
      if ((tr.title ?? '').trim().isNotEmpty) tr.title!.trim(),
      if ((tr.language ?? '').trim().isNotEmpty) tr.language!.trim(),
      if ((tr.codec ?? '').trim().isNotEmpty) tr.codec!.trim(),
    ];
    if (parts.isNotEmpty) return parts.join(' · ');
    return '音轨 ${tr.id}';
  }

  String _fullscreenEpisodesSummary(AppSession s) {
    if (s.isRemotePlayback) {
      final resolved = _seasonList(s);
      if (resolved.list.isNotEmpty) {
        final idx = _indexOfCurrentInPlaylist(resolved.list, s.remotePlayback);
        return idx >= 0
            ? '第 ${idx + 1}/${resolved.list.length} 集'
            : '共 ${resolved.list.length} 集';
      }
      return '片库分集';
    }
    final total = s.playableFiles.length;
    if (total <= 0) return '房间片库';
    final cur = s.playableFiles.indexWhere(
        (f) => (f['id'] ?? '').toString() == (s.playback['fileId'] ?? '').toString());
    return cur >= 0 ? '第 ${cur + 1}/$total 集' : '共 $total 个';
  }

  /// 全屏从底部「选集」胶囊打开右侧选集面板
  Future<void> _showEpisodesDrawer() async {
    await showAdaptivePlayerPanel<void>(
      context,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildPlayerPanelHeader(
            title: '选集',
            subtitle: _fullscreenEpisodesSummary(AppSession.I),
            actions: [
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: AppSession.I,
              builder: (_, _) => _library(AppSession.I),
            ),
          ),
        ],
      ),
    );
  }

  /// 全屏直播模式：从右侧滑出换台抽屉，直接切换 B站 / 抖音直播间而不退出全屏画面
  Future<void> _showLiveChannelsDrawer() async {
    if (_settingsPanelOpen && mounted) {
      setState(() => _settingsPanelOpen = false);
    }
    await LiveService.I.ensureLoaded();
    if (!mounted) return;
    var filter = LiveService.I.favorites.any((e) => e.living) ? 'living' : 'all';
    var refreshing = false;
    String? switchingKey;

    await showAdaptivePlayerPanel<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setPanel) {
          final all = LiveService.I.favorites;
          final liveCount = all.where((e) => e.living).length;
          final curPlatform = _liveRoom?.platform;
          final curRoomId = _liveRoom?.roomId ?? '';

          final shown = all.where((e) {
            if (filter == 'living') return e.living;
            if (filter == 'bilibili') return e.platform == LivePlatform.bilibili;
            if (filter == 'douyin') return e.platform == LivePlatform.douyin;
            return true;
          }).toList();

          Future<void> refreshNow() async {
            if (refreshing) return;
            setPanel(() => refreshing = true);
            final identity = _currentPlatformIdentity();
            for (final info in LiveService.I.favorites.toList()) {
              final result = await resolvePlayerLiveStream(
                resolver: widget.streamResolver, platform: info.platform,
                contentId: info.roomId,
              );
              if (!ctx2.mounted || identity != _currentPlatformIdentity()) return;
              if (result.status != PlatformStreamStatus.ready) {
                _toast(result.error.isEmpty ? '当前设备未获平台播放授权' : result.error);
                break;
              }
              final room = result.livePlay?.room;
              if (room != null) await LiveService.I.upsertFavoriteMeta(room);
            }
            if (ctx2.mounted) setPanel(() => refreshing = false);
          }

          Future<void> switchTo(LiveRoomInfo info) async {
            final k = '${info.platform.id}:${info.roomId}';
            if (switchingKey != null) return;
            setPanel(() => switchingKey = k);
            try {
              final identity = _currentPlatformIdentity();
              final result = await resolvePlayerLiveStream(
                resolver: widget.streamResolver, platform: info.platform,
                contentId: info.roomId,
              );
              if (!ctx2.mounted || identity != _currentPlatformIdentity()) return;
              if (result.status != PlatformStreamStatus.ready || AppSession.I.localChatHistory) {
                setPanel(() => switchingKey = null);
                _toast(result.status != PlatformStreamStatus.ready
                    ? (result.error.isEmpty ? '当前设备未获平台播放授权' : result.error)
                    : '换片投票接口尚未接入');
                return;
              }
              final fakeUrl = LiveService.fakeUrl(info.platform, info.roomId);
              final qDesc =
                  LiveService.quarkDescriptor(info.platform, info.roomId);
              final title = LiveService.formatSyncTitle(info);
              final resp = await AppSession.I.playRemote(
                quarkPath: qDesc,
                url: fakeUrl,
                name: title,
              );
              if (!ctx2.mounted) return;
              if (resp['success'] == false) {
                setPanel(() => switchingKey = null);
                _toast((resp['error'] ?? '切台失败').toString());
                return;
              }
              Log.i('live',
                  '全屏右侧换台 ${info.platform.id}/${info.roomId} name=$title');
              Navigator.pop(ctx2);
            } catch (e) {
              if (ctx2.mounted) {
                setPanel(() => switchingKey = null);
                _toast('切台失败：$e');
              }
            }
          }

          Widget chip(String key, String label) {
            final active = filter == key;
            return GestureDetector(
              onTap: () => setPanel(() => filter = key),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: active
                      ? AppThemeColor.primary.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active
                        ? AppThemeColor.primary.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Text(
                  label,
                  style: t(
                    11,
                    w: FontWeight.w700,
                    color: active ? Colors.white : Colors.white70,
                  ),
                ),
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              buildPlayerPanelHeader(
                title: '换台',
                subtitle: '正在直播 $liveCount · 共 ${all.length} 位',
                actions: [
                  IconButton(
                    tooltip: '刷新开播状态',
                    onPressed: refreshing ? null : refreshNow,
                    icon: refreshing
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white70,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    color: Colors.white70,
                    constraints:
                        const BoxConstraints.tightFor(width: 34, height: 34),
                    padding: EdgeInsets.zero,
                  ),
                  IconButton(
                    tooltip: '搜索更多直播间',
                    onPressed: () async {
                      Navigator.pop(ctx2);
                      if (_fullscreen) await _toggleFullscreen();
                      if (!mounted) return;
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => LiveScreen(inRoom: true, streamResolver: widget.streamResolver),
                        ),
                      );
                    },
                    icon: const Icon(Icons.search_rounded, size: 18),
                    color: Colors.white70,
                    constraints:
                        const BoxConstraints.tightFor(width: 34, height: 34),
                    padding: EdgeInsets.zero,
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx2),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: Colors.white70,
                    constraints:
                        const BoxConstraints.tightFor(width: 34, height: 34),
                    padding: EdgeInsets.zero,
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      chip('living', '开播中 ($liveCount)'),
                      const SizedBox(width: 6),
                      chip('all', '全部 (${all.length})'),
                      const SizedBox(width: 6),
                      chip('bilibili', 'B站'),
                      const SizedBox(width: 6),
                      chip('douyin', '抖音'),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.tv_off_rounded,
                                  size: 32, color: Colors.white38),
                              const SizedBox(height: 8),
                              Text(
                                all.isEmpty ? '还没有收藏主播' : '当前筛选下暂无直播间',
                                style: t(12.5,
                                    w: FontWeight.w600, color: Colors.white60),
                              ),
                              if (filter == 'living' && all.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                TextButton(
                                  onPressed: () =>
                                      setPanel(() => filter = 'all'),
                                  child: const Text('查看全部收藏'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 18),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final info = shown[idx];
                          final isCurrent = info.platform == curPlatform &&
                              info.roomId == curRoomId;
                          final k = '${info.platform.id}:${info.roomId}';
                          final busy = switchingKey == k;
                          final isBili = info.platform == LivePlatform.bilibili;
                          final tagColor = isBili
                              ? const Color(0xFFFB7299)
                              : const Color(0xFF38BDF8);
                          final preview = info.cover.isNotEmpty
                              ? info.cover
                              : info.anchorAvatar;
                          final onlineText = info.online >= 10000
                              ? '${(info.online / 10000).toStringAsFixed(1)}w'
                              : (info.online > 0 ? '${info.online}' : '');

                          return Material(
                            color: isCurrent
                                ? AppThemeColor.primary.withValues(alpha: 0.2)
                                : Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(12),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: busy ? null : () => switchTo(info),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isCurrent
                                        ? AppThemeColor.primary
                                            .withValues(alpha: 0.75)
                                        : Colors.white.withValues(alpha: 0.08),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 72,
                                        height: 44,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            NetPoster(
                                              url: preview,
                                              fallbackText: info.displayAnchor,
                                              fallbackSize: 13,
                                              memCacheWidth: 200,
                                            ),
                                            Positioned(
                                              left: 4,
                                              top: 4,
                                              child: Container(
                                                width: 7,
                                                height: 7,
                                                decoration: BoxDecoration(
                                                  color: info.living
                                                      ? const Color(0xFF22C55E)
                                                      : Colors.white38,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: Colors.black54,
                                                    width: 1,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                        vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: tagColor.withValues(
                                                      alpha: 0.2),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  info.platform.label,
                                                  style: t(9.5,
                                                      w: FontWeight.w700,
                                                      color: tagColor),
                                                ),
                                              ),
                                              const SizedBox(width: 5),
                                              Expanded(
                                                child: Text(
                                                  info.displayAnchor,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: t(12,
                                                      w: FontWeight.w700,
                                                      color: Colors.white),
                                                ),
                                              ),
                                              if (isCurrent)
                                                Text(
                                                  '当前',
                                                  style: t(10,
                                                      w: FontWeight.w700,
                                                      color:
                                                          AppThemeColor.primary),
                                                )
                                              else if (onlineText.isNotEmpty)
                                                Text(
                                                  onlineText,
                                                  style: t(10,
                                                      w: FontWeight.w500,
                                                      color: Colors.white54),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            info.displayTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: t(
                                              11,
                                              w: FontWeight.w500,
                                              color: info.living
                                                  ? Colors.white70
                                                  : Colors.white38,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (busy) ...[
                                      const SizedBox(width: 6),
                                      SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppThemeColor.primary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _selectCurrentAudioTrack(String id) async {
    final mp = _vc;
    if (mp == null) return;
    final identity = _currentPlatformIdentity();
    final tracks = mp.player.state.tracks.audio;
    final track = tracks.where((t) => t.id == id).firstOrNull;
    if (track == null) return;
    final applied = await applyPlayerAudioSelection(
      trackId: id,
      availableIds: tracks.map((t) => t.id).toSet(),
      current: () =>
          mounted &&
          identical(_vc, mp) &&
          identity == _currentPlatformIdentity(),
      apply: (_) => mp.player.setAudioTrack(track),
    );
    if (!applied) return;
    setState(() => _mediaInfo = '音轨: ${_audioTrackLabel(track)}');
  }

  Future<void> _showAudioTrack() async {
    final mp = _vc;
    if (mp == null) {
      _toast('播放器还没就绪');
      return;
    }
    final all = mp.player.state.tracks.audio
        .where((tr) => tr.id != 'no' && tr.id != 'auto')
        .toList();
    if (all.isEmpty) {
      _toast('当前片源没有可选音轨');
      return;
    }
    final curId = mp.player.state.track.audio.id;
    final picked = await showAdaptivePlayerPanel<AudioTrack>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildPlayerPanelHeader(
            title: '音轨',
            subtitle: '共 ${all.length} 条可用音轨',
            actions: [
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          Flexible(
            child: ListView(
              shrinkWrap:
                  MediaQuery.sizeOf(ctx).width <= MediaQuery.sizeOf(ctx).height,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              children: [
                for (final tr in all)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: tr.id == curId
                          ? D.green.withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.pop(ctx, tr),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              Icon(Icons.audiotrack_rounded,
                                  size: 18,
                                  color: tr.id == curId ? D.green : D.text2),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _audioTrackLabel(tr),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t(13.5,
                                      w: tr.id == curId
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: tr.id == curId ? D.green : D.text),
                                ),
                              ),
                              if (tr.id == curId)
                                Icon(Icons.check_rounded,
                                    size: 18, color: D.green),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null || !mounted || !identical(mp, _vc)) return;
    await _selectCurrentAudioTrack(picked.id);
  }

  /// 当前可用的字幕列表（内嵌 + 外挂）
  List<SubtitleOption> _subtitleOptions = [];

  /// 当前选中的字幕（null = 关闭）
  SubtitleOption? _currentSubtitle;

  bool _isSameSubtitle(SubtitleOption a, SubtitleOption b) {
    if (a.kind != b.kind) return false;
    if (a.isEmbedded) return a.trackId == b.trackId;
    if (a.remotePath.isNotEmpty || b.remotePath.isNotEmpty) {
      return a.remotePath == b.remotePath;
    }
    return a.path == b.path;
  }

  /// 挂载字幕：探测内嵌轨 + 从 OpenList 扫描同目录外挂文件（自动挂载最佳匹配）。
  Future<void> _attachSubtitles(_Mp mp, AppSession s) async {
    var embedded = SubtitleService.I.embeddedTracks(mp.player);
    if (embedded.isEmpty) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted || _vc != mp) return;
      embedded = SubtitleService.I.embeddedTracks(mp.player);
    }

    final rp = s.remotePlayback;
    final rawQp = (rp['quarkPath'] ?? '').toString().trim();
    List<SubtitleOption> externals = const [];

    if (rawQp.isNotEmpty && !rawQp.startsWith('hongguo:')) {
      final remoteSubs = await s.openlistSubtitlesForVideo(rawQp);
      if (!mounted || _vc != mp) return;
      if (remoteSubs.isNotEmpty) {
        final nameToPath = <String, String>{
          for (final f in remoteSubs)
            if ((f['name'] ?? '').toString().isNotEmpty &&
                (f['path'] ?? '').toString().isNotEmpty)
              (f['name'] ?? '').toString(): (f['path'] ?? '').toString(),
        };
        externals = SubtitleService.matchExternalSubtitles(
          videoPath: rawQp,
          siblingFiles: nameToPath.keys.toList(),
          remotePathByName: nameToPath,
        );
      }
    }

    final opts = <SubtitleOption>[...embedded, ...externals];
    SubtitleOption? active = embedded.isNotEmpty ? embedded.first : null;

    if (externals.isNotEmpty &&
        (externals.first.score >= 50 || externals.length == 1) &&
        externals.first.remotePath.isNotEmpty) {
      final subUrl = await s.openlistSubtitleUrl(externals.first.remotePath);
      if (!mounted || _vc != mp) return;
      if (subUrl.isNotEmpty) {
        final resolved = externals.first.withPath(subUrl);
        opts[embedded.length] = resolved;
        final ok = await SubtitleService.I.apply(mp.player, resolved);
        if (!mounted || _vc != mp) return;
        if (ok) active = resolved;
      }
    }

    setState(() {
      _subtitleOptions = opts;
      _currentSubtitle = active;
    });
    Log.i('subtitle',
        '挂载完成 内嵌=${embedded.length} 外挂=${externals.length} 自动=${active?.label ?? "无"}');
  }

  /// 根据 AppSession 字幕偏好构建 media_kit SubtitleViewConfiguration
  SubtitleViewConfiguration _subtitleViewConfig(AppSession s,
      {bool pip = false}) {
    final bgColor = s.subBgOpacity < 0.04
        ? Colors.transparent
        : Color.fromRGBO(0, 0, 0, s.subBgOpacity);
    final shadows = s.subBgOpacity < 0.08
        ? const [
            Shadow(blurRadius: 5, color: Colors.black, offset: Offset(0, 1)),
            Shadow(blurRadius: 10, color: Colors.black87, offset: Offset(0, 0)),
          ]
        : null;
    return SubtitleViewConfiguration(
      style: t(
        pip ? (s.subFontSize * 0.72).clamp(16.0, 32.0) : s.subFontSize,
        w: FontWeight.w600,
        color: Color(s.subColorArgb),
        height: 1.38,
      ).copyWith(
        backgroundColor: bgColor,
        shadows: shadows,
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        pip ? 8 : s.subBottomPadding,
      ),
    );
  }

  /// 打开字幕样式与偏移设置弹窗
  Future<void> _openSubtitleSettings() async {
    await showSubtitleSettingsSheet(
      context,
      initialDelay: _subDelay,
      onDelayChanged: (sec) => _applySyncOffsets(sub: sec),
    );
    if (mounted) setState(() {});
  }

  /// 挂载在线下载的字幕并更新列表
  Future<void> _applyDownloadedSubtitle(SubtitleOption downloaded) async {
    final mp = _vc;
    if (mp == null) {
      _toast('播放器还没就绪');
      return;
    }
    final ok = await SubtitleService.I.apply(mp.player, downloaded);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _subtitleOptions = [
          downloaded,
          ..._subtitleOptions.where((o) => !_isSameSubtitle(o, downloaded)),
        ];
        _currentSubtitle = downloaded;
      });
    } else {
      _toast('字幕下载成功但挂载失败');
    }
  }

  /// 字幕选择面板：横屏全屏自动从右侧宽面板滑入，竖屏走底部抽屉
  Future<void> _showSubtitle() async {
    final mp = _vc;
    if (mp == null) {
      _toast('播放器还没就绪');
      return;
    }

    // 面板打开时刷新一次内嵌轨（有些格式的轨道要播放后才出现）
    if (_subtitleOptions.isEmpty) {
      await _attachSubtitles(mp, AppSession.I);
      if (!mounted) return;
    }

    final options = _subtitleOptions;
    final cur = _currentSubtitle;
    final picked = await showAdaptivePlayerPanel<Object>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildPlayerPanelHeader(
            title: '字幕',
            subtitle: options.isEmpty
                ? '未找到同目录字幕'
                : '共 ${options.length} 条可选字幕',
            actions: [
              IconButton(
                onPressed: () => Navigator.pop(ctx, 'sub_settings'),
                icon: Icon(Icons.tune_rounded, size: 19, color: D.text2),
                tooltip: '字幕样式与设置',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx, 'rescan'),
                icon: Icon(Icons.refresh_rounded, size: 19, color: D.text2),
                tooltip: '重新扫描同目录字幕',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          Flexible(
            child: ListView(
              shrinkWrap: MediaQuery.sizeOf(ctx).width <=
                  MediaQuery.sizeOf(ctx).height,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              children: [
                _subtitleRow(
                  ctx,
                  label: '关闭字幕',
                  icon: Icons.subtitles_off_rounded,
                  selected: cur == null,
                  value: 'off',
                ),
                for (final o in options)
                  _subtitleRow(
                    ctx,
                    label: o.label,
                    icon: o.isEmbedded
                        ? Icons.closed_caption
                        : (o.isDownloaded
                            ? Icons.cloud_done_outlined
                            : Icons.subtitles_outlined),
                    selected: cur != null && _isSameSubtitle(o, cur),
                    value: o,
                    subtitle: o.isEmbedded
                        ? '内嵌'
                        : (o.isDownloaded
                            ? '已缓存 · ${o.path.split('/').last}'
                            : (o.remotePath.isNotEmpty
                                ? '云端 · ${o.remotePath.split('/').last}'
                                : o.path.split('/').last)),
                  ),
                Divider(height: 18, color: D.line),
                _subtitleRow(
                  ctx,
                  label: '在线搜字幕',
                  icon: Icons.travel_explore_rounded,
                  selected: false,
                  value: 'search_online',
                  subtitle: '迅雷字幕 / OpenSubtitles 一键下载缓存',
                ),
                _subtitleRow(
                  ctx,
                  label: '字幕样式与设置',
                  icon: Icons.text_fields_rounded,
                  selected: false,
                  value: 'sub_settings',
                  subtitle:
                      '字号 ${AppSession.I.subFontSize.round()}px · 位置 · 颜色 · 偏移',
                ),
                _subtitleRow(
                  ctx,
                  label: '从手机选字幕文件',
                  icon: Icons.folder_open_outlined,
                  selected: false,
                  value: 'pick_file',
                  subtitle: '支持 .srt / .ass / .ssa / .vtt',
                ),
                _subtitleRow(
                  ctx,
                  label: '输入字幕网址',
                  icon: Icons.link,
                  selected: false,
                  value: 'input_url',
                  subtitle: '粘贴直链，如 https://.../xxx.ass',
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (picked == null || !mounted) return;

    if (picked is String && picked == 'sub_settings') {
      await _openSubtitleSettings();
      return;
    }
    if (picked is String && picked == 'search_online') {
      final downloaded = await showOnlineSubtitleSheet(
        context,
        initialQuery: AppSession.I.currentTitle,
        fileHint: (AppSession.I.remotePlayback['quarkPath'] ?? '').toString(),
      );
      if (downloaded == null || !mounted) return;
      await _applyDownloadedSubtitle(downloaded);
      return;
    }

    if (picked is String && picked == 'rescan') {
      await _attachSubtitles(mp, AppSession.I);
      return;
    }
    if (picked is String && picked == 'off') {
      final ok = await SubtitleService.I.apply(mp.player, null);
      if (!mounted) return;
      setState(() => _currentSubtitle = null);
      if (!ok) _toast('关闭失败');
      return;
    }
    if (picked is String && picked == 'pick_file') {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
      );
      final p = res?.files.single.path ?? '';
      if (p.isEmpty || !mounted) return;
      final name = res!.files.single.name;
      final opt = SubtitleOption(
        label: name.isNotEmpty ? name : p.split('/').last,
        kind: SubtitleKind.external,
        path: p,
      );
      final ok = await SubtitleService.I.apply(mp.player, opt);
      if (!mounted) return;
      if (ok) {
        setState(() {
          _subtitleOptions = [opt, ..._subtitleOptions];
          _currentSubtitle = opt;
        });
      } else {
        _toast('字幕加载失败');
      }
      return;
    }
    if (picked is String && picked == 'input_url') {
      final ctrl = TextEditingController();
      final url = await showDialog<String>(
        context: context,
        builder: (dctx) => AlertDialog(
          backgroundColor: D.card,
          title: Text('输入字幕网址', style: t(16, w: FontWeight.w700, color: D.text)),
          content: TextField(
            controller: ctrl,
            style: t(13.5, color: D.text),
            decoration: InputDecoration(
              hintText: 'https://.../subtitle.ass',
              hintStyle: t(13, color: D.text3),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dctx, ctrl.text.trim()),
              child: const Text('加载'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (url == null || url.isEmpty || !mounted) return;
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        _toast('请输入有效的 http/https 字幕直链');
        return;
      }
      final fname = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '外挂字幕';
      final opt = SubtitleOption(
        label: fname.isNotEmpty ? fname : '外挂字幕',
        kind: SubtitleKind.external,
        path: url,
      );
      final ok = await SubtitleService.I.apply(mp.player, opt);
      if (!mounted) return;
      if (ok) {
        setState(() {
          _subtitleOptions = [opt, ..._subtitleOptions];
          _currentSubtitle = opt;
        });
      } else {
        _toast('字幕直链加载失败');
      }
      return;
    }
    if (picked is SubtitleOption) {
      var target = picked;
      if (picked.isExternal &&
          picked.path.isEmpty &&
          picked.remotePath.isNotEmpty) {
        final url = await AppSession.I.openlistSubtitleUrl(picked.remotePath);
        if (!mounted) return;
        if (url.isEmpty) {
          _toast('获取字幕直链失败');
          return;
        }
        target = picked.withPath(url);
        final idx = _subtitleOptions
            .indexWhere((o) => _isSameSubtitle(o, picked));
        if (idx >= 0) {
          _subtitleOptions = [..._subtitleOptions]..[idx] = target;
        }
      }
      final ok = await SubtitleService.I.apply(mp.player, target);
      if (!mounted) return;
      if (ok) {
        setState(() => _currentSubtitle = target);
      } else {
        _toast('切换失败，这个字幕可能不可用');
      }
    }
  }

  /// 字幕面板的一行
  Widget _subtitleRow(
    BuildContext ctx, {
    required String label,
    required IconData icon,
    required bool selected,
    required Object value,
    String? subtitle,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.pop(ctx, value),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? D.green.withValues(alpha: 0.15) : D.card2,
          borderRadius: BorderRadius.circular(10),
          border: selected ? Border.all(color: D.green, width: 1) : null,
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: selected ? D.green : D.text2),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: t(13.5,
                          w: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? D.green : D.text)),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(11, color: D.text3)),
                    ),
                ],
              ),
            ),
            if (selected) Icon(Icons.check, size: 16, color: D.green),
          ],
        ),
      ),
    );
  }

  Future<void> _editReactions() async {
    final s = AppSession.I;
    final ctrl = TextEditingController(text: s.customReactions.join(' '));
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: D.card,
        title: Text('自定义表情集', style: t(16, w: FontWeight.w800, color: D.text)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('空格分隔的表情，最多 12 个。改完在聊天下方反应栏直接生效。',
                style: t(12, w: FontWeight.w500, color: D.text3, height: 1.4)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 12,
              style: t(16, w: FontWeight.w600, color: D.text),
              cursorColor: D.green,
              decoration: InputDecoration(
                filled: false,
                hintText: '💖 😂 👍 🔥 …',
                hintStyle: t(16, w: FontWeight.w500, color: D.text3),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: D.line),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: t(14, w: FontWeight.w600, color: D.text3)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text('保存', style: t(14, w: FontWeight.w800, color: D.green)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null) return;
    final list = res
        .split(RegExp(r'\s+'))
        .where((e) => e.trim().isNotEmpty)
        .toList();
    s.setCustomReactions(list);
    if (mounted) setState(() {});
  }

  void _addMarker() {
    unawaited(_addMarkerDialog());
  }

  Future<void> _addMarkerDialog() async {
    final s = AppSession.I;
    final pos = _seeking ? _seekPreview : _localSeconds;
    final fid = _activeMediaFileId(s);
    final ctrl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: D.card,
        title: Text('在 ${_fmt(pos)} 添加标记',
            style: t(16, w: FontWeight.w800, color: D.text)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          style: t(14, color: D.text),
          cursorColor: D.green,
          decoration: InputDecoration(
            hintText: '可选备注，如：名场面 / 好笑',
            hintStyle: t(13, color: D.text3),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: D.line),
            ),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: t(14, color: D.text3)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('保存标记',
                style: t(14, w: FontWeight.w800, color: D.green)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (note == null || !mounted) return;
    s.addMarker(pos, label: note.isEmpty ? '标记' : note, fileId: fid);
  }

  Future<void> _jumpToMarker() async {
    final s = AppSession.I;
    final curId = _activeMediaFileId(s);
    final initial = s.markers
        .where((m) => (m['fileId'] ?? '').toString() == curId)
        .toList();
    if (initial.isEmpty) {
      _toast('当前片源还没有标记点');
      return;
    }
    final picked = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: D.card,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final mine = s.markers
              .where((m) => (m['fileId'] ?? '').toString() == curId)
              .toList();
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                    child: Row(
                      children: [
                        Text('本集标记（${mine.length}）',
                            style: t(16, w: FontWeight.w800, color: D.text)),
                        const Spacer(),
                        if (mine.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              s.clearMarkersForFile(curId);
                              Navigator.pop(ctx);
                            },
                            child: Text('清空',
                                style: t(13,
                                    w: FontWeight.w700, color: D.text3)),
                          ),
                      ],
                    ),
                  ),
                  if (mine.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text('暂无标记点',
                          style: t(13, color: D.text3)),
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(ctx).size.height * 0.45,
                      ),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final m in mine.reversed)
                            Builder(builder: (_) {
                              final tSec =
                                  (m['time'] as num?)?.toDouble() ?? 0;
                              final note = (m['label'] ?? '').toString().trim();
                              final hasNote =
                                  note.isNotEmpty && note != '标记';
                              return ListTile(
                                leading: Icon(Icons.flag_rounded,
                                    size: 18, color: D.green),
                                title: Text(_fmt(tSec),
                                    style: t(14.5,
                                        w: FontWeight.w700, color: D.text)),
                                subtitle: hasNote
                                    ? Text(note,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t(12, color: D.text2))
                                    : null,
                                onTap: () => Navigator.pop(ctx, tSec),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(Icons.send_rounded,
                                          size: 17, color: D.text2),
                                      tooltip: '发到聊天',
                                      onPressed: () async {
                                        final msg = hasNote
                                            ? '📍 标记 ${_fmt(tSec)} · $note'
                                            : '📍 标记 ${_fmt(tSec)}';
                                        await s.sendChat(msg);
                                      },
                                    ),
                                    IconButton(
                                      icon: Icon(Icons.delete_outline_rounded,
                                          size: 18, color: D.text3),
                                      tooltip: '删除',
                                      onPressed: () {
                                        s.removeMarker(m);
                                        setSheet(() {});
                                      },
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    await _seekTo(picked);
  }

  // ============================================================
  //  语音面板
  // ============================================================
  static String _fmtDelay(double sec) {
    if (sec.abs() < 0.05) return '0.0s';
    final sign = sec > 0 ? '+' : '';
    return '$sign${sec.toStringAsFixed(1)}s';
  }

  String _syncOffsetLabel() {
    if (_subDelay.abs() < 0.05 && _audioDelay.abs() < 0.05) return '默认';
    final parts = <String>[
      if (_subDelay.abs() >= 0.05) '字幕 ${_fmtDelay(_subDelay)}',
      if (_audioDelay.abs() >= 0.05) '音频 ${_fmtDelay(_audioDelay)}',
    ];
    return parts.join(' · ');
  }

  void _applySyncOffsets({double? sub, double? audio}) {
    if (sub != null) {
      _subDelay = ((sub * 10).round() / 10.0).clamp(-15.0, 15.0);
      unawaited(_vc?.setSubtitleDelay(_subDelay));
    }
    if (audio != null) {
      _audioDelay = ((audio * 10).round() / 10.0).clamp(-5.0, 5.0);
      unawaited(_vc?.setAudioDelay(_audioDelay));
    }
    if (mounted) setState(() {});
  }

  Future<void> _showSyncOffsetSheet() async {
    await showAdaptivePlayerPanel<void>(
      context,
      builder: (ctx) => SyncOffsetView(
        subDelay: _subDelay,
        audioDelay: _audioDelay,
        onChanged: _applySyncOffsets,
        onClose: () => Navigator.pop(ctx),
      ),
    );
  }

  String _sleepTimerLabel() {
    if (_sleepAfterEpisode) return '播完本集';
    if (_sleepUntil != null) {
      final rem =
          _sleepUntil!.difference(DateTime.now()).inSeconds.clamp(0, 86400);
      final h = rem ~/ 3600;
      final m = (rem % 3600) ~/ 60;
      final sec = rem % 60;
      if (h > 0) {
        return '剩 $h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
      }
      return '剩 $m:${sec.toString().padLeft(2, '0')}';
    }
    return '关闭';
  }

  void _triggerSleepPause(String reason) {
    _sleepUntil = null;
    _sleepAfterEpisode = false;
    _localPaused = true;
    _localPauseRev = (AppSession.I.playback['revision'] as num?)?.toInt() ?? -1;
    _localPauseGuardUntil = DateTime.now().add(const Duration(seconds: 4));
    unawaited(_vc?.pause());
    unawaited(AppSession.I.playbackCommand('pause', currentTime: _localSeconds));
    if (mounted) setState(() {});
    _toast(reason);
  }

  void _checkSleepTimer() {
    final until = _sleepUntil;
    if (until == null) return;
    if (!DateTime.now().isBefore(until)) {
      _triggerSleepPause('定时关闭已触发，已暂停播放');
    } else if (_settingsPanelOpen && mounted) {
      setState(() {});
    }
  }

  Future<void> _showSleepTimerSheet() async {
    final choice = await showModalBottomSheet<SleepChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      builder: (ctx) => Theme(
        data: ThemeData.dark(),
        child: SleepTimerPicker(
          until: _sleepUntil,
          afterEpisode: _sleepAfterEpisode,
          onPick: (value) => Navigator.pop(ctx, value),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    setState(() {
      _sleepAfterEpisode = choice.afterEpisode;
      _sleepUntil = choice.minutes == 0
          ? null
          : DateTime.now().add(Duration(minutes: choice.minutes));
    });
  }

  String _abLoopLabel() {
    if (_abStart != null && _abEnd != null) {
      return '${_fmt(_abStart!)} → ${_fmt(_abEnd!)}';
    }
    if (_abStart != null) return '起点 ${_fmt(_abStart!)}';
    return '关闭';
  }

  void _checkAbLoop() {
    if (_abStart == null || _abEnd == null) return;
    if (_abEnd! <= _abStart! + 0.5) return;
    if (_vc == null || !_vc!.value.isPlaying) return;
    if (_lastAbJumpAt != null &&
        DateTime.now().difference(_lastAbJumpAt!) <
            const Duration(milliseconds: 700)) {
      return;
    }
    if (_localSeconds >= _abEnd!) {
      _lastAbJumpAt = DateTime.now();
      unawaited(_seekTo(_abStart!));
    }
  }

  Future<void> _showAbLoopSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
            color: Color(0xFF1A1A1A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('A-B 区间循环',
                      style: t(16, w: FontWeight.w800, color: Colors.white)),
                  const SizedBox(height: 6),
                  Text(
                    '起点 A：${_abStart != null ? _fmt(_abStart!) : '未设置'}   '
                    '终点 B：${_abEnd != null ? _fmt(_abEnd!) : '未设置'}',
                    style: t(12.5, color: Colors.white70),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.first_page_rounded, color: P.primary),
                    title: Text('设当前进度为起点 A',
                        style: t(14, w: FontWeight.w600, color: Colors.white)),
                    subtitle: Text('当前 ${_fmt(_localSeconds)}',
                        style: t(11.5, color: Colors.white54)),
                    onTap: () {
                      setState(() {
                        _abStart = _localSeconds;
                        if (_abEnd != null && _abEnd! <= _abStart! + 0.5) {
                          _abEnd = null;
                        }
                      });
                      setSheet(() {});
                    },
                  ),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.last_page_rounded, color: P.primary),
                    title: Text('设当前进度为终点 B',
                        style: t(14, w: FontWeight.w600, color: Colors.white)),
                    subtitle: Text('当前 ${_fmt(_localSeconds)}（到点自动跳回 A）',
                        style: t(11.5, color: Colors.white54)),
                    onTap: () {
                      var b = _localSeconds;
                      var a = _abStart ?? 0.0;
                      if (b < a) {
                        final tmp = a;
                        a = b;
                        b = tmp;
                      }
                      if (b - a < 0.5) {
                        _toast('A 与 B 间隔至少需 0.5 秒');
                        return;
                      }
                      setState(() {
                        _abStart = a;
                        _abEnd = b;
                      });
                      setSheet(() {});
                    },
                  ),
                  if (_abStart != null || _abEnd != null)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.clear_rounded,
                          color: Colors.redAccent),
                      title: Text('清除 A-B 循环',
                          style: t(14,
                              w: FontWeight.w600, color: Colors.redAccent)),
                      onTap: () {
                        setState(() {
                          _abStart = null;
                          _abEnd = null;
                        });
                        Navigator.pop(ctx);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<String> _playerStatusBadges(AppSession s) {
    final badges = <String>[];
    if (_sleepAfterEpisode || _sleepUntil != null) {
      badges.add('定时 ${_sleepTimerLabel()}');
    }
    if (_abStart != null && _abEnd != null) {
      badges.add('A-B ${_abLoopLabel()}');
    }
    if (s.skipEnabled) badges.add('跳过片头尾');
    if (_subDelay.abs() >= 0.05 || _audioDelay.abs() >= 0.05) {
      badges.add(_syncOffsetLabel());
    }
    if (!s.lightsOn) badges.add('关灯');
    return badges;
  }

  String? _undoPlaybackLabel(AppSession s) {
    final u = s.lastUndoablePlaybackChange;
    if (u == null) return null;
    final uFid = (u['fileId'] ?? '').toString();
    final curFid = (s.playback['fileId'] ?? '').toString();
    if (uFid.isNotEmpty && curFid.isNotEmpty && uFid != curFid) return null;
    final before = u['before'] is Map ? u['before'] as Map : const {};
    final tSec = (num.tryParse('${before['currentTime'] ?? 0}') ?? 0)
        .round()
        .clamp(0, 30 * 24 * 3600);
    final h = tSec ~/ 3600;
    final m = (tSec % 3600) ~/ 60;
    final sec = tSec % 60;
    final fmt = h > 0
        ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}'
        : '$m:${sec.toString().padLeft(2, '0')}';
    return '回到 $fmt';
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(text, style: t(13, w: FontWeight.w600, color: Colors.white)),
        backgroundColor: const Color(0xFF2A2F26),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        duration: const Duration(milliseconds: 2000),
      ));
  }

  Widget _libraryBody(AppSession s, List<Map<String, dynamic>> list) {
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.video_library_outlined, size: 34, color: D.text3),
              const SizedBox(height: 10),
              Text('房间里还没有片', style: t(14.5, w: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('可贴链接解析播放，或刷新已有片库',
                  textAlign: TextAlign.center, style: t(12, w: FontWeight.w500, color: D.text2, height: 1.35)),
              const SizedBox(height: 14),
              GestureDetector(
                onTap: () => s.loadFiles(),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: D.greenDim,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('刷新片库',
                      style: t(12.5, w: FontWeight.w700, color: D.greenDeep)),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      itemCount: list.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final f = list[i];
        final name = (f['originalName'] ?? f['storedName'] ?? '未命名').toString();
        final meta = f['metadata'];
        final durSec =
            meta is Map ? double.tryParse('${meta['duration'] ?? 0}') ?? 0.0 : 0.0;
        final selected = (f['id'] ?? '').toString() ==
            (s.playback['fileId'] ?? '').toString();
        final thumb = (f['thumbnailUrl'] ?? '').toString();
        return GestureDetector(
          onTap: () async {
            final resp = await _selectRoomCandidate((f['id'] ?? '').toString());
            if (!mounted) return;
            if (resp['success'] == false) {
              ScaffoldMessenger.of(context)
                ..clearSnackBars()
                ..showSnackBar(SnackBar(
                  content: Text((resp['error'] ?? '选片失败').toString(),
                      style: t(13, w: FontWeight.w600, color: Colors.white)),
                  backgroundColor: const Color(0xFF2A2F26),
                  behavior: SnackBarBehavior.floating,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                  shape:
                      RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ));
            }
          },
          child: AppSquircleCard(
            padding: const EdgeInsets.all(10),
            color: selected ? D.greenDim : D.card2,
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 64,
                    height: 40,
                    child: thumb.isEmpty
                        ? Container(
                            color: const Color(0xFF1B1F1A),
                            child: const Icon(Icons.movie_outlined,
                                size: 18, color: Colors.white38),
                          )
                        : Image.network(
                            s.mediaUrlWithToken(thumb),
                            headers: s.mediaHeaders,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: const Color(0xFF1B1F1A),
                              child: const Icon(Icons.movie_outlined,
                                  size: 18, color: Colors.white38),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(13.5, w: FontWeight.w600, color: D.text)),
                      const SizedBox(height: 3),
                      Text(
                        durSec > 0 ? _fmt(durSec) : '时长未知',
                        style: t(11.5, w: FontWeight.w500, color: D.text2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () async {
                    final resp = await s.queueAdd([(f['id'] ?? '').toString()]);
                    if (!mounted) return;
                    if (resp['success'] == false) {
                      _toast((resp['error'] ?? '加入队列失败').toString());
                    }
                  },
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: D.card,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.add, size: 17, color: D.green),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  selected ? Icons.graphic_eq : Icons.play_circle_outline,
                  size: 22,
                  color: selected ? D.green : D.text3,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 反应表情（对照截图那 8 个，作为默认集合）
  ///
  /// 注意：不要用 ❤️（U+2764 U+FE0F）。subfont.ttf 自带 U+2764 的单色字形，
  /// Flutter 命中主字体后不会走 fontFamilyFallback，这个心就被当成文字按
  /// 当前 color 绘制——在深色圆底上等于一个隐形的心。
  /// 换成 U+1F496（💖）这类 astral 平面 emoji：subfont 没有这些码位，
  /// 必然回落到 Noto Color Emoji，稳定显示彩色字形。
  static const List<String> _reactions = [
    '💖', '😂', '👍', '🔥', '👏', '😮', '🎉', '😢',
  ];

  /// 实际生效的反应栏：默认 8 个；用户在设置里自定义后优先用自定义集。
  /// 注意：直接发送真实 emoji 字符（与 SyncWatch 协议一致，服务端原样广播）。
  List<String> _effectiveReactions() {
    final s = AppSession.I;
    final custom = s.customReactions;
    return custom.isEmpty ? _reactions : custom;
  }

  /// 聊天空态：轻毛玻璃引导卡，层次简洁不空洞
  Widget _chatEmpty(AppSession s) => const Center(child: Text('还没有消息，聊聊正在看的画面吧', style: TextStyle(color: Color(0xFF85889F), fontSize: 12)));
  Widget _chatEmptyChip(IconData icon, String label, VoidCallback onTap) =>
      TextButton.icon(onPressed: onTap, icon: Icon(icon, size: 16), label: Text(label));
  bool _chatToolsExpanded = false;

  Widget _chat(AppSession s) {
    final pt = PlayerTuning.I;
    final msgs = _mergedChatMessages(s).where(_chatDisplay.visible).toList();
    final softer = Colors.white.withValues(alpha: 0.055);
    final btnSize = (pt.inputH - 4).clamp(36.0, 40.0);
    final hasArchive = _activeMediaFileId(s).isNotEmpty;
    final showLiveBar = _isLivePlaying;
    final showLiveFeed = showLiveBar && _liveDanmakuTab;
    return Column(
      children: [

        if (showLiveBar) _liveDanmakuBar(),
        Expanded(
          child: ColoredBox(
            color: const Color(0xFF0B0C13),
            child: showLiveFeed
                ? _liveDanmakuListView()
                : (msgs.isEmpty
                    ? _chatEmpty(s)
                    : NotificationListener<ScrollMetricsNotification>(
                        onNotification: _onChatScrollMetrics,
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onChatScrollNotification,
                          child: ListView.builder(
                            controller: _chatScroll,
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                            itemCount: msgs.length,
                            itemBuilder: (_, i) {
                              final m = msgs[i];
                              final prevDay = i == 0 ? '' : _dayOf(msgs[i - 1]);
                              final day = _dayOf(m);
                              final showDay = day.isNotEmpty && day != prevDay;
                              return Column(
                                children: [
                                  if (showDay) _dayDivider(s, m),
                                  _chatRow(s, m),
                                ],
                              );
                            },
                          ),
                        ),
                      )),
          ),
        ),
        // 反应栏：带极细描边的轻玻璃圆球，触感统一
        if (_chatToolsExpanded) Padding(
          key: _layoutKeys['emoji'],
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final e in _effectiveReactions())
                Material(
                  color: softer,
                  shape: CircleBorder(
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _sendQuickChat(e),
                    child: Container(
                      width: (pt.emojiBall - 2).clamp(32.0, 38.0),
                      height: (pt.emojiBall - 2).clamp(32.0, 38.0),
                      alignment: Alignment.center,
                      child: Text(e,
                          style: tEmoji((pt.emojiFont - 1).clamp(16.0, 21.0),
                              w: FontWeight.w500)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_recordingVoice)
          Padding(
            padding: EdgeInsets.fromLTRB(pt.inputPadX, 0, pt.inputPadX, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: D.card2,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFF5252),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '正在录音 ${_recordSec}s（最长 60s）',
                      style: t(13, w: FontWeight.w600, color: D.text),
                    ),
                  ),
                  TextButton(
                    onPressed: _cancelVoiceRecord,
                    child: Text('取消', style: t(13, color: D.text3)),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _finishVoiceRecord,
                    style: FilledButton.styleFrom(
                      backgroundColor: D.green,
                      foregroundColor: D.onAccent,
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('发送'),
                  ),
                ],
              ),
            ),
          ),
        // 输入区：归档入口内嵌进输入框尾端，给文字输入让出充足宽度
        Padding(
          padding: EdgeInsets.fromLTRB(
              pt.inputPadX,
              0,
              pt.inputPadX,
              pt.inputPadBottom +
                  (MediaQuery.of(context).viewInsets.bottom >
                          MediaQuery.of(context).padding.bottom
                      ? MediaQuery.of(context).viewInsets.bottom
                      : MediaQuery.of(context).padding.bottom)),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  key: _layoutKeys['input'],
                  decoration: ShapeDecoration(
                    color: Colors.white.withValues(alpha: 0.065),
                    shape: P.squircle(P.rCta, side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.09),
                    )),
                  ),
                  padding: EdgeInsets.only(left: 14, right: hasArchive ? 4 : 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          style: t(14, w: FontWeight.w500, color: D.text),
                          cursorColor: D.green,
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 10.5),
                            hintText: '发聊天，也发弹幕…',
                            hintStyle:
                                t(13, w: FontWeight.w500, color: D.text3),
                          ),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                      if (hasArchive)
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _input,
                          builder: (_, val, _) => val.text.isNotEmpty
                              ? const SizedBox.shrink()
                              : IconButton(
                                  onPressed: () => showMediaArchiveSheet(
                                    context,
                                    fileId: _activeMediaFileId(s),
                                    title: s.currentTitle,
                                  ),
                                  tooltip: '本片弹幕存档',
                                  constraints: const BoxConstraints.tightFor(
                                      width: 32, height: 32),
                                  padding: EdgeInsets.zero,
                                  icon: Icon(Icons.forum_outlined,
                                      size: 16, color: D.text3),
                                ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_chatToolsExpanded) ...[
              const SizedBox(width: 6),
              Material(
                color: _recordingVoice
                    ? const Color(0xFFFF5252).withValues(alpha: 0.22)
                    : softer,
                shape: CircleBorder(
                  side: BorderSide(
                    color: _recordingVoice
                        ? const Color(0xFFFF5252).withValues(alpha: 0.5)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _sendingVoice ? null : _toggleVoiceRecord,
                  child: SizedBox(
                    width: btnSize,
                    height: btnSize,
                    child: _sendingVoice
                        ? Padding(
                            padding: const EdgeInsets.all(10),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: const Color(0xFF535CCB),
                            ),
                          )
                        : Icon(
                            _recordingVoice
                                ? Icons.stop_rounded
                                : Icons.mic_none_rounded,
                            size: 18,
                            color: _recordingVoice
                                ? const Color(0xFFFF5252)
                                : D.text2,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Material(
                key: _layoutKeys['inputemoji'],
                color: softer,
                shape: CircleBorder(
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _sendImage,
                  child: SizedBox(
                    width: btnSize,
                    height: btnSize,
                    child:
                        Icon(Icons.image_outlined, size: 18, color: D.text2),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ],
              IconButton(tooltip: _chatToolsExpanded ? '收起表情与附件' : '表情与附件',
                onPressed: () => setState(() => _chatToolsExpanded = !_chatToolsExpanded),
                icon: Icon(_chatToolsExpanded ? Icons.remove_circle_outline : Icons.add_circle_outline,
                    color: const Color(0xFFB1B4CA), size: 20), visualDensity: VisualDensity.compact),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _input,
                builder: (_, val, _) {

                  return Material(
                    key: _layoutKeys['send'],
                    color: D.green,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _send,
                      child: SizedBox(
                        width: btnSize,
                        height: btnSize,
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 19,
                          color: D.onAccent,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _liveDanmakuBar() {
    final enabled = LiveDanmakuPrefs.I.enabled;
    final fly = LiveDanmakuPrefs.I.flyOnScreen;
    final count = _liveDanmakuFeed.length;
    final plat = _liveRoom?.platform.label ?? '直播';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: D.bgSoft,
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          _liveSegChip(
            label: '房间聊天',
            selected: !_liveDanmakuTab,
            onTap: () => setState(() => _liveDanmakuTab = false),
          ),
          const SizedBox(width: 6),
          _liveSegChip(
            label: count > 0 ? '$plat弹幕 $count' : '$plat弹幕',
            selected: _liveDanmakuTab,
            onTap: () => setState(() => _liveDanmakuTab = true),
          ),
          const Spacer(),
          GestureDetector(
            onTap: () => unawaited(_toggleLiveDanmaku()),
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: enabled ? D.greenDim : Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: enabled
                      ? D.green.withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.10),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: enabled ? D.green : D.text3,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    enabled ? '接收开' : '接收关',
                    style: t(11,
                        w: FontWeight.w700, color: enabled ? D.green : D.text2),
                  ),
                ],
              ),
            ),
          ),
          if (enabled) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => unawaited(_toggleLiveDanmakuFly()),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: fly ? D.greenDim : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: fly
                        ? D.green.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Text(
                  fly ? '飘屏开' : '仅列表',
                  style: t(11,
                      w: FontWeight.w700, color: fly ? D.green : D.text2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _liveSegChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return AppGlassPill(
      onTap: onTap,
      preset: AppGlassPreset.tinted,
      tintColor: selected ? D.greenDim : D.card2,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(label, style: t(11.5,
          w: FontWeight.w700, color: selected ? D.green : D.text2)),
    );
  }

  Widget _liveDanmakuListView() {
    final enabled = LiveDanmakuPrefs.I.enabled;
    final plat = _liveRoom?.platform.label ?? '直播间';
    if (!enabled) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.subtitles_off_outlined, size: 32, color: D.text3),
            const SizedBox(height: 8),
            Text('直播间弹幕已关闭',
                style: t(13.5, w: FontWeight.w700, color: D.text2)),
            const SizedBox(height: 6),
            Text('开启后可实时接收 $plat 原直播间弹幕',
                style: t(11.5, color: D.text3)),
            const SizedBox(height: 12),
            _chatEmptyChip(
              Icons.forum_rounded,
              '立即开启直播间弹幕',
              () => unawaited(_toggleLiveDanmaku()),
            ),
          ],
        ),
      );
    }
    if (_liveDanmakuFeed.isEmpty) {
      final st = _liveDanmakuStatus.isNotEmpty ? _liveDanmakuStatus : '等待弹幕…';
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 28, color: D.green),
            const SizedBox(height: 8),
            Text('$plat 实时弹幕 · $st',
                style: t(13, w: FontWeight.w600, color: D.text2)),
            const SizedBox(height: 4),
            Text('新弹幕到达后会实时滚动显示在此处',
                style: t(11.5, color: D.text3)),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _liveDanmakuScroll,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      itemCount: _liveDanmakuFeed.length,
      itemBuilder: (_, i) {
        final item = _liveDanmakuFeed[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: item.isSuperChat
                  ? const Color(0x28FFD54F)
                  : Colors.white.withValues(alpha: 0.045),
              borderRadius: BorderRadius.circular(10),
              border: item.isSuperChat
                  ? Border.all(color: const Color(0x66FFD54F))
                  : null,
            ),
            child: RichText(
              text: TextSpan(
                children: [
                  if (item.sender.isNotEmpty)
                    TextSpan(
                      text: '${item.sender}：',
                      style: t(12.5, w: FontWeight.w700, color: D.green),
                    ),
                  TextSpan(
                    text: item.text,
                    style: tEmoji(
                      12.5,
                      w: FontWeight.w500,
                      color: item.color == Colors.white ? D.text : item.color,
                      height: 1.35,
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

  /// 消息日期（今天 / 昨天 / MM月dd日）
  String _dayOf(Map<String, dynamic> m) {
    final raw = (m['timestamp'] ?? m['createdAt'] ?? m['time'] ?? '').toString();
    if (raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(that).inDays;
    final hm =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    if (diff == 0) return '今天 $hm';
    if (diff == 1) return '昨天 $hm';
    return '${dt.month}月${dt.day}日 $hm';
  }

  Widget _dayDivider(AppSession s, Map<String, dynamic> m) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(_dayOf(m), style: t(11.5, w: FontWeight.w500, color: D.text3)),
      ),
    );
  }

  /// 单条消息：系统消息居中带图标，普通消息分左右气泡
  Widget _chatRow(AppSession s, Map<String, dynamic> m) {
    final text = (m['text'] ?? m['message'] ?? '').toString();
    final imageUrl = (m['imageUrl'] ?? '').toString();
    final type = (m['type'] ?? 'text').toString();
    final voiceUrl = (m['voiceUrl'] ?? '').toString();
    final isImage = type == 'image' || imageUrl.isNotEmpty;
    final isVoice = type == 'voice' || voiceUrl.isNotEmpty;
    if (text.isEmpty && !isImage && !isVoice) return const SizedBox.shrink();
    final from = (m['from'] ?? m['username'] ?? m['sender'] ?? '').toString();
    final fromName =
        (m['fromName'] ?? m['displayName'] ?? m['name'] ?? from).toString();
    final isSystem = ChatDisplayPreferences.isSystem(m);
    // 弹幕消息（全屏发的）镜像进聊天流后，加个小标区分普通聊天
    final isDanmaku = (m['type'] ?? '').toString() == 'danmaku' ||
        (m['channel'] ?? '').toString() == 'danmaku';
    final me = (s.me['username'] ?? '').toString();
    final self = !isSystem && from.isNotEmpty && from == me;

    // 对面成员头像：从会话 users 里按用户名匹配
    String otherAvatar = '';
    if (!self && from.isNotEmpty) {
      for (final u in s.users) {
        if ((u['username'] ?? u['name'] ?? '').toString() == from) {
          otherAvatar = s.avatarUrl(u['avatar'] ?? '');
          break;
        }
      }
    }

    if (isSystem) {
      final icon = text.contains('离开')
          ? Icons.logout
          : (text.contains('加入') || text.contains('进入'))
              ? Icons.person_outline
              : text.contains('切到') || text.contains('选片')
                  ? Icons.play_circle_outline
                  : Icons.info_outline;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: D.text3),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(12.5, w: FontWeight.w500, color: D.text3)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final bubble = Container(
      margin: const EdgeInsets.symmetric(vertical: 7), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.62),
      decoration: BoxDecoration(color: self ? const Color(0xFF485998) : const Color(0xFF171925),
        border: Border.all(color: const Color(0xFF3B3F54)),
        borderRadius: BorderRadius.only(topLeft: Radius.circular(self ? 15 : 5), topRight: Radius.circular(self ? 5 : 15), bottomLeft: const Radius.circular(15), bottomRight: const Radius.circular(15))),
      child: Column(
        crossAxisAlignment:
            self ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (_chatDisplay.nicknames && fromName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isDanmaku) ...[
                    Icon(Icons.subtitles_outlined, size: 11, color: D.green),
                    const SizedBox(width: 3),
                  ],
                  Text(fromName,
                      style: t(11, w: FontWeight.w700, color: D.green)),
                ],
              ),
            ),
          if (self && isDanmaku)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.subtitles_outlined, size: 11, color: D.green),
                  const SizedBox(width: 3),
                  Text('弹幕',
                      style: t(11, w: FontWeight.w700, color: D.green)),
                ],
              ),
            ),
          if (isVoice && voiceUrl.isNotEmpty)
            Builder(builder: (_) {
              final playingThis = VoiceNoteService.I.playingUrl.value == voiceUrl;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  final ok = await VoiceNoteService.I.togglePlay(voiceUrl);
                  if (!ok && mounted) _toast('语音播放失败');
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        playingThis
                            ? Icons.stop_circle_outlined
                            : Icons.play_arrow_rounded,
                        size: 22,
                        color: D.green,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        playingThis ? '正在播放…' : '语音消息',
                        style: t(14, w: FontWeight.w600, color: D.text),
                      ),
                      const SizedBox(width: 10),
                      Icon(
                        playingThis
                            ? Icons.graphic_eq_rounded
                            : Icons.volume_up_outlined,
                        size: 16,
                        color: D.text2,
                      ),
                    ],
                  ),
                ),
              );
            })
          else if (isImage && imageUrl.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.58,
                  maxHeight: 260,
                ),
                child: GestureDetector(
                  onTap: () => _viewChatImage(s.mediaUrlWithToken(imageUrl)),
                  child: Image.network(
                    s.mediaUrlWithToken(imageUrl),
                    fit: BoxFit.contain,
                    frameBuilder: (c, ch, frame, wasSync) {
                      if (frame == null) {
                        return Container(
                          height: 160,
                          width: 160,
                          alignment: Alignment.center,
                          color: D.card,
                          child: const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        );
                      }
                      if (!wasSync && _chatPinnedToBottom && !_userDraggingChat) {
                        _scheduleChatPinToBottom();
                      }
                      return ch;
                    },
                    loadingBuilder: (c, ch, p) => p == null
                        ? ch
                        : Container(
                            height: 160,
                            width: 160,
                            alignment: Alignment.center,
                            color: D.card,
                            child: const SizedBox(
                              width: 22,
                              height: 22,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                    errorBuilder: (c, e, st) => Container(
                      height: 90,
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_outlined,
                          size: 30, color: Colors.white54),
                    ),
                  ),
                ),
              ),
            ),
          if (isImage) ...[
            if (text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(text,
                    style:
                        tEmoji(13, w: FontWeight.w500, color: D.text, height: 1.35)),
              ),
          ] else
            Text(text,
                style:
                    tEmoji(14.5, w: FontWeight.w500, color: D.text, height: 1.35)),
        ],
      ),
    );

    final msgId = (m['id'] ?? '').toString();
    final canDelete = msgId.isNotEmpty && (self || s.isRoomOwner);
    final canCopy = !isImage && !isVoice && text.trim().isNotEmpty;

    // 长按操作：支持复制与撤回/删除
    final interactiveBubble = (canCopy || canDelete)
        ? GestureDetector(
            onLongPress: () => _onChatBubbleLongPress(
              msgId: msgId,
              text: text,
              canCopy: canCopy,
              canDelete: canDelete,
            ),
            child: bubble,
          )
        : bubble;

    // 自己靠右纯气泡；对面带头像靠左
    if (self) {
      return Align(alignment: Alignment.centerRight, child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: interactiveBubble), if (_chatDisplay.avatars) ...[const SizedBox(width: 8), UserAvatar(displayName: (s.me['displayName'] ?? me).toString(), avatarUrl: s.avatarUrl(s.me['avatar'] ?? ''), size: 31)]]));
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_chatDisplay.avatars) ...[
            UserAvatar(displayName: fromName, avatarUrl: otherAvatar, size: 32),
            const SizedBox(width: 8),
          ],
          Flexible(child: interactiveBubble),
        ],
      ),
    );
  }

  Future<void> _onChatBubbleLongPress({
    required String msgId,
    required String text,
    required bool canCopy,
    required bool canDelete,
  }) async {
    if (canCopy && !canDelete) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) _toast('已复制');
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: D.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canCopy)
                ListTile(
                  leading: Icon(Icons.copy_rounded, color: D.text),
                  title: Text('复制消息', style: t(14, color: D.text)),
                  onTap: () => Navigator.pop(ctx, 'copy'),
                ),
              if (canDelete)
                ListTile(
                  leading: const Icon(Icons.delete_outline,
                      color: Color(0xFFFF6B6B)),
                  title: Text('删除这条消息',
                      style: t(14,
                          w: FontWeight.w600,
                          color: const Color(0xFFFF6B6B))),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) _toast('已复制');
    } else if (action == 'delete') {
      final resp = await AppSession.I.deleteChatMessage(msgId);
      if (!mounted) return;
      if (resp['success'] != true) {
        _toast((resp['error'] ?? '删除失败').toString());
      }
    }
  }


  Widget _members(AppSession s) {
    final rows = s.memberRows;
    if (rows.isEmpty) {
      return Center(
        child: Text('还没有其他成员', style: t(12, w: FontWeight.w500, color: D.text2, height: 1.35)),
      );
    }
    final owner = (s.roomState['ownerUsername'] ?? '').toString();
    final me = (s.me['username'] ?? '').toString();
    final iAmOwner = (me.isNotEmpty && me == owner) ||
        s.me['superAdmin'] == true ||
        s.me['isSuperAdmin'] == true;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final m = rows[i];
        final name = m['username'] ?? '';
        final display = m['display'] ?? name;
        final isOwner = m['isOwner'] == 'true' || name == owner;
        final canControl = m['canControl'] == 'true';
        return AppSquircleCard(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          color: D.card2,
          child: Row(
            children: [
              UserAvatar(
                displayName: display,
                avatarUrl: (m['avatar'] ?? '').toString(),
                size: 36,
                background: isOwner ? D.green : D.greenDim,
                foreground: isOwner ? Colors.white : D.greenDeep,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(display,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(14, w: FontWeight.w700, color: D.text)),
                        ),
                        if (isOwner)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: D.green,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text('房主',
                                style: t(9.5, w: FontWeight.w700, color: Colors.white)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      canControl ? '有播放控制权' : '仅观看',
                      style: t(11.5, w: FontWeight.w500, color: D.text3),
                    ),
                  ],
                ),
              ),
              if (iAmOwner && !isOwner)
                GestureDetector(
                  onTap: () async {
                    final action = canControl ? 'revoke-control' : 'grant-control';
                    final resp = await s.ownerAction(action, username: name);
                    if (!mounted) return;
                    if (resp['success'] == false) {
                      _toast((resp['error'] ?? '操作失败').toString());
                    }
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: canControl ? D.card : D.greenDim,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      canControl ? '收回控制' : '授予控制',
                      style: t(11.5,
                          w: FontWeight.w700,
                          color: canControl ? D.text2 : D.greenDeep),
                    ),
                  ),
                ),
            ],
          ),
          );
      },
    );
  }

  Widget _interactionSlider(String label, double value, double min, double max,
      int divisions, PlayerInteractionOptions Function(double) update) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$label · ${value.toStringAsFixed(1)}', style: t(13, color: D.text)),
        Slider(value: value, min: min, max: max, divisions: divisions,
          onChanged: (v) async {
            try { await _gesturePreferences.save(update(v)); }
            catch (_) { if (mounted) _toast('手势设置未保存，请重试'); }
          }),
      ]),
    );
  }

  Widget _settings(AppSession s) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      children: [
        // ---- 返回聊天 ----
        Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onTap: () => setState(() => _tab = 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_ios_new_rounded,
                      size: 15, color: D.text3),
                  const SizedBox(width: 2),
                  Text('返回聊天',
                      style: t(13, color: D.text3, w: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        // ---- 同步与播放 ----
        _groupTitle('聊天显示'),
        Material(color: Colors.transparent,
          child: ChatDisplaySettings(preferences: _chatDisplay)),
        _groupTitle('播放手势'),
        _card([
          _interactionSlider('手势灵敏度', _interactionOptions.sensitivity, 0.5, 3, 5,
              (v) => PlayerInteractionOptions(sensitivity: v,
                doubleTapSeconds: _interactionOptions.doubleTapSeconds,
                holdRate: _interactionOptions.holdRate)),
          _interactionSlider('双击快进退（秒）', _interactionOptions.doubleTapSeconds, 5, 30, 5,
              (v) => PlayerInteractionOptions(sensitivity: _interactionOptions.sensitivity,
                doubleTapSeconds: v, holdRate: _interactionOptions.holdRate)),
          _interactionSlider('长按速率', _interactionOptions.holdRate, 1.5, 3, 3,
              (v) => PlayerInteractionOptions(sensitivity: _interactionOptions.sensitivity,
                doubleTapSeconds: _interactionOptions.doubleTapSeconds, holdRate: v)),
          Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: Text(roomPlaybackCapability(s.roomEventEnvelopeEnabled, s.roomState, 'temporaryRate')
                ? '长按临时倍速已获房间支持；仍受播放控制权限与直播限制。'
                : '当前房间未提供临时倍速能力，不会发送倍速指令。',
              style: t(12, color: D.text3))),
        ]),
        const SizedBox(height: 12),
        _groupTitle('同步与播放'),
        _card([
          _switchTile(
            icon: Icons.sync,
            title: '自动同步进度',
            sub: '跟随房主的播放进度自动纠偏',
            value: _autoSync,
            onChanged: (v) => setState(() => _autoSync = v),
          ),
          _divider(),
          _thresholdTile(),
          _divider(),
          _switchTile(
            icon: Icons.chat_bubble_outline,
            title: '聊天弹幕',
            sub: '聊天消息飘过画面',
            value: _danmakuOn,
            onChanged: (v) => unawaited(_setRoomDanmaku(v)),
          ),
          _divider(),
          _switchTile(
            icon: Icons.forum_outlined,
            title: '直播间弹幕',
            sub: '观看 B站 / 抖音直播时接收原直播间实时弹幕',
            value: LiveDanmakuPrefs.I.enabled,
            onChanged: (v) => unawaited(LiveDanmakuPrefs.I.setEnabled(v)),
          ),
          if (LiveDanmakuPrefs.I.enabled) ...[
            _divider(),
            _switchTile(
              icon: Icons.air_rounded,
              title: '直播弹幕飘屏',
              sub: '将收到的直播间弹幕同步飘过视频画面',
              value: LiveDanmakuPrefs.I.flyOnScreen,
              onChanged: (v) => unawaited(LiveDanmakuPrefs.I.setFlyOnScreen(v)),
            ),
            _divider(),
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              leading: Icon(Icons.block_rounded, size: 19, color: P.ink2),
              title: Text('直播弹幕屏蔽词', style: t(13.5, w: FontWeight.w600, color: P.ink)),
              subtitle: Text(
                '当前 ${LiveDanmakuPrefs.I.shieldCount} 条（支持 Simple Live 同步）',
                style: t(11, color: P.ink3),
              ),
              trailing: Icon(Icons.chevron_right_rounded, size: 18, color: P.ink3),
              onTap: () => unawaited(showLiveShieldWordsSheet(context)),
            ),
          ],
          _divider(),
          _switchTile(
            icon: Icons.headphones_rounded,
            title: '仅听声音',
            sub: '关闭画面解码，省电省流量听直播/剧集',
            value: _audioOnly,
            onChanged: (_) => unawaited(_toggleAudioOnly()),
          ),
          _divider(),
          _switchTile(
            icon: Icons.hearing_rounded,
            title: '听视频后台音频',
            sub: '切后台或息屏自动关画面仅播音频，回前台自动恢复',
            value: s.backgroundAudioOnly,
            onChanged: (v) {
              s.setBackgroundAudioOnly(v);
              _syncPlaybackServices();
              setState(() {});
            },
          ),
          _divider(),
          _switchTile(
            icon: Icons.play_circle_outline_rounded,
            title: '后台继续播放',
            sub: '切出应用或息屏时保持播放不中断',
            value: s.backgroundPlay,
            onChanged: (v) {
              s.setBackgroundPlay(v);
              _syncPlaybackServices();
              setState(() {});
            },
          ),
          _divider(),
          _switchTile(
            icon: Icons.picture_in_picture_alt_rounded,
            title: '退出前台自动小窗',
            sub: '返回桌面或切应用时自动缩成画中画（仅听声音时不弹）',
            value: s.autoPip,
            onChanged: (v) {
              s.setAutoPip(v);
              _syncPlaybackServices();
              setState(() {});
            },
          ),
        ]),

        // ---- 个性化 ----
        _groupTitle('个性化'),
        // 主题色（对照 SyncWe 的 10 色主题）
        _card([
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppThemeColor.accentDim,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.palette_outlined,
                      size: 17, color: AppThemeColor.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('主题颜色',
                      style: t(14, w: FontWeight.w600, color: D.text)),
                ),
                Text(AppThemeColor.paletteNames[AppThemeColor.index],
                    style: t(12, w: FontWeight.w600, color: D.text3)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 14),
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
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppThemeColor.palette[i],
                        shape: BoxShape.circle,
                        border: AppThemeColor.index == i
                            ? Border.all(color: D.text, width: 2.5)
                            : null,
                      ),
                      child: AppThemeColor.index == i
                          ? const Icon(Icons.check, size: 20, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 10),
        _card([
          _navTile(
            icon: Icons.image_outlined,
            title: '自定义背景',
            sub: '播放器背景',
            onTap: () => _toast('自定义背景接入中'),
          ),
          _divider(),
          _navTile(
            icon: Icons.bug_report_outlined,
            title: '播放页参数',
            sub: '生成模板 / 重载（改 JSON 不用重新编译）',
            onTap: _showPlayerTuning,
          ),
          _divider(),
          _navTile(
            icon: Icons.emoji_emotions_outlined,
            title: '反应表情',
            sub: '聊天下方的快捷反应',
            onTap: _editReactions,
          ),
        ]),

        // ---- 房间 ----
        _groupTitle('房间'),
        _card([
          // 房间码 + 复制
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('房间码', style: t(11.5, w: FontWeight.w500, color: D.text3)),
                      const SizedBox(height: 3),
                      Text(
                        (s.roomState['id'] ?? '----').toString(),
                        style: t(18, w: FontWeight.w800, color: D.text)
                            .copyWith(letterSpacing: 1.4),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(
                        text: (s.roomState['id'] ?? '').toString()));
                    if (mounted) _toast('房间码已复制');
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: D.green,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('复制',
                        style: t(13, w: FontWeight.w800, color: const Color(0xFF07240F))),
                  ),
                ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 10),
        _card([
          _navTile(
            icon: Icons.campaign_outlined,
            title: '公告',
            sub: '推送到所有在线设备',
            onTap: _openAnnounce,
          ),
          _divider(),
          _navTile(
            icon: Icons.tune,
            title: '房间设置',
            sub: '名称 / 人数 / 访问设置',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AdminScreen()),
            ),
          ),
        ]),

        // ---- 待接入 ----
        _groupTitle('待接入'),
        _card([
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Row(
              children: [
                _quickAction(Icons.cast, '投屏', () => _toast('投屏需要局域网 DLNA')),
                const SizedBox(width: 8),
                _quickAction(Icons.picture_in_picture_alt, '画中画',
                    () => _toast('画中画需 Android 系统支持，当前内核未启用')),
              ],
            ),
          ),
          _divider(),
          _navTile(
            icon: Icons.mic_none,
            title: '语音通话',
            sub: '和房间成员实时语音',
            onTap: () => _toast('语音通话需服务端开启实时语音频道，目前未开放'),
          ),
        ]),

        // ---- 服务器信息 ----
        _groupTitle('连接'),
        _card([
          _infoRow('服务器', s.baseUrl),
          _divider(),
          _infoRow('房间', (s.roomState['name'] ?? s.roomState['id'] ?? '--').toString()),
          _divider(),
          _infoRow('播放内核', 'libmpv (media_kit)'),
          _divider(),
          _infoRow('连接', s.connected ? '已连接' : '重连中'),
          _divider(),
          _infoRow('片库', '${s.playableFiles.length} 部（云端 ${s.remoteVideos.length}）'),
        ]),
      ],
    );
  }

  Widget _groupTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 6, 8),
      child: Text(text,
          style: t(12, w: FontWeight.w700, color: D.text3)
              .copyWith(letterSpacing: 0.6)),
    );
  }

  Widget _card(List<Widget> children) {
    return AppSquircleCard(
      color: D.card,
      child: Material(color: Colors.transparent, child: Column(children: children)),
    );
  }

  Widget _divider() => Divider(height: 1, thickness: 1, color: D.line);

  Widget _switchTile({
    required IconData icon,
    required String title,
    required String sub,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: D.greenDim,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: D.green),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t(14, w: FontWeight.w600, color: D.text)),
                const SizedBox(height: 2),
                Text(sub,
                    style: t(11, w: FontWeight.w500, color: D.text3, height: 1.3)),
              ],
            ),
          ),
          AppSwitch(value: value, onChanged: onChanged, semanticLabel: title),
        ],
      ),
    );
  }

  Widget _thresholdTile() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: D.greenDim,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.tune, size: 17, color: D.green),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('误差阈值 · ${_syncThreshold.round()} 秒',
                        style: t(14, w: FontWeight.w600, color: D.text)),
                    const SizedBox(height: 2),
                    Text('与房主进度相差超过该值才会同步',
                        style: t(11, w: FontWeight.w500, color: D.text3)),
                  ],
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: D.green,
              inactiveTrackColor: D.card2,
              thumbColor: D.green,
            ),
            child: Slider(
              value: _syncThreshold,
              min: 1,
              max: 10,
              divisions: 9,
              onChanged: (v) => setState(() => _syncThreshold = v),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navTile({
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: D.card2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 17, color: D.text2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t(14, w: FontWeight.w600, color: D.text)),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(sub, style: t(11, w: FontWeight.w500, color: D.text3)),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: D.text3),
          ],
        ),
      ),
    );
  }

  Widget _quickAction(IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: D.card,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Icon(icon, size: 20, color: D.text2),
              const SizedBox(height: 6),
              Text(label, style: t(11.5, w: FontWeight.w600, color: D.text2)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Text(k, style: t(13, w: FontWeight.w500, color: D.text3)),
          const Spacer(),
          Flexible(
            child: Text(v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: t(12.5, w: FontWeight.w600, color: D.text2)),
          ),
        ],
      ),
    );
  }

  void _openAnnounce() {
    final ctrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Container(
            decoration: BoxDecoration(
              color: D.card,
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text('推送公告', style: t(17, w: FontWeight.w800, color: D.text)),
              const SizedBox(height: 6),
              Text('所有在线设备都会看到滚动公告',
                  style: t(12, w: FontWeight.w500, color: D.text3)),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: D.card2,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: TextField(
                  controller: ctrl,
                  style: t(14, w: FontWeight.w500, color: D.text),
                  cursorColor: D.green,
                  maxLines: 3,
                  minLines: 2,
                  decoration: InputDecoration(
                    filled: false,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    hintText: '公告内容…',
                    hintStyle: t(13.5, w: FontWeight.w500, color: D.text3),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: GestureDetector(
                  onTap: () async {
                    final text = ctrl.text.trim();
                    if (text.isEmpty) return;
                    Navigator.pop(ctx);
                    final r = await AppSession.I
                        .setMarquee(enabled: true, text: text);
                    if (!mounted) return;
                    if (r['success'] != true) {
                      _toast('推送失败：${r['error'] ?? ''}');
                    }
                  },
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: D.green,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('推送',
                        style: t(15, w: FontWeight.w800, color: const Color(0xFF07240F))),
                  ),
                ),
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }




  /// 创建播放器并加载指定 URL。
  ///
  /// 从 _syncMedia 里抽出来的：原来加载逻辑内联在那儿，只有一条路径能用。
  /// 现在云端直链（服务端换好的）和房间文件（要拼 token）都走这里，
  /// 避免两套加载代码各自演化出 bug。
  Future<bool> _openPlayer(
    PlayableSource source,
    String sourceKey,
    int seq, {
    double? recoveryPosition,
    String? decoder,
  }) {
    final result = _playerOpenQueue.then<bool>((_) {
      if (!mounted || seq != _loadSeq) return false;
      return _openPlayerSerial(source, sourceKey, seq,
          recoveryPosition: recoveryPosition, decoder: decoder);
    });
    _playerOpenQueue = result.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return result;
  }

  Future<bool> _openPlayerSerial(
    PlayableSource source,
    String sourceKey,
    int seq, {
    double? recoveryPosition,
    String? decoder,
  }) async {
    final isLive = source.live;
    final s = AppSession.I;
    _playbackSeekTracker.reset();
    _showBufferRetry = false;
    final openingOperation = _playbackOperation(s);
    _Mp? openingPlayer;
    try {
      // 先取消订阅并让 Video widget 从树上卸载、释放 Surface，再销毁 libmpv，
      // 避免 libmpv 析构与渲染线程并发触发 pthread_mutex_lock destroyed SIGABRT
      for (final sub in _mpvSubs) {
        await sub.cancel();
      }
      _mpvSubs.clear();
      final old = _vc ?? _retainedSourcePlayer;
      _retainedSourcePlayer = null;
      final reuse = old != null && !old._disposed && old.decoder == decoder &&
          canReuseSourcePlayer(_loadedSourceKey, sourceKey);
      final oldIsLive = _loadedSourceKey.startsWith('live:');
      // 切集销毁旧播放器前，同步补报上一集的最终进度，避免不足 10 秒的观看进度丢失
      if (old != null &&
          old.value.isInitialized &&
          !oldIsLive &&
          old.value.duration > Duration.zero) {
        _reportNow(
          old,
          overrideFileId:
              _activeReportFileId.isNotEmpty ? _activeReportFileId : null,
          isLiveOverride: false,
        );
      }
      // 重置上一集的进度追踪态，避免跨集串用旧进度或旧续播保护
      _lastKnownPositionSec = 0.0;
      _activeResumeTargetSec = null;
      _activeResumeAt = null;
      _activeReportFileId = '';
      // 切集前先保留上一集的有效视频比例，防止 _vc=null 期间竖屏高度塌陷成 16:9 顶跳聊天栏
      if (old != null &&
          old.value.isInitialized &&
          old.value.size.width > 0 &&
          old.value.size.height > 0) {
        final oldAr = old.value.aspectRatio;
        if (oldAr > 0) {
          _lastVideoAspectRatio = oldAr;
          _lastVideoVertical = oldAr < 0.85;
        }
      } else if (_lastVideoAspectRatio == null &&
          sourceKey.startsWith('hongguo:')) {
        _lastVideoAspectRatio = 9 / 16;
        _lastVideoVertical = true;
      }
      _vc = null;
      if (old != null && !reuse) {
        if (mounted) setState(() {});
        await Future.delayed(const Duration(milliseconds: 32));
        await _safeDisposePlayer(old.player, old);
      }
      if (!mounted || seq != _loadSeq) {
        if (reuse) await _safeDisposePlayer(old.player, old);
        return false;
      }
      final isLocalFile = source.local;
      final player = reuse ? old.player : Player(
        configuration: PlayerConfiguration(
          title: '星辰',
          // 64MB：夸克直链吞吐不稳，32MB 时日志里反复「buffer 100% -> 0%」
          // 等 4~8 秒。1080p 高码率需要更大余量。
          bufferSize: (_lowMemory ? 32 : 64) * 1024 * 1024,
          // Android libmpv 未编入 Lua OSC，默认 osc:false 会让 media_kit 反复触发
          // property not found _setProperty(osc, 1)；Android 跳过 osc 设置并显式关 osd-level。
          osc: Platform.isAndroid,
          // 降级为 warn，消除半小时 32,000+ 行 verbose 日志高频写盘与 I/O 抖动
          logLevel: MPVLogLevel.warn,
        ),
      );
      final mp = reuse ? old : _Mp(player, decoder);
      mp.hlsVod = source.hlsVod;
      if (decoder != null) {
        Log.event(decoder == 'no' ? Diag.playerSoftware : Diag.playerCopy, id: seq);
      }
      openingPlayer = mp;
      // The controller's first-frame Future is per instance, not per open.
      if (!reuse && sourceKey.startsWith('source-v2:') && hasVerifiedPlayerFrameSignal(
          web: kIsWeb, android: defaultTargetPlatform == TargetPlatform.android)) {
        unawaited(mp.controller.waitUntilFirstFrameRendered.then<void>((_) {
          if (mounted && seq == _loadSeq && !mp._disposed) {
            Log.event(Diag.playerFirstFrame, id: seq);
          }
        }, onError: (Object _) {}));
        final ticket = _peerMeasurement();
        if (ticket != null) {
          unawaited(widget.localMeasurements!.firstRenderedFrame(
            ticket, mp.controller.waitUntilFirstFrameRendered,
            () => mounted && seq == _loadSeq,
          ));
        }
      }
      _mpvUnderrunHits.clear();
      _mpvImageReaderHits.clear();
      // 打开媒体前配置音频缓冲、内存缓存与音画同步参数，避免 OpenSL ES 频繁 underrun
      // 与 lavf 尝试建磁盘缓存报错（Failed to create file cache）
      final npInit = player.platform;
      if (npInit is NativePlayer) {
        final runtimeProps = buildMpvRuntimeProperties(
          isLive: isLive,
          isLocalFile: isLocalFile,
          isAndroid: Platform.isAndroid,
        );
        runtimeProps.addAll(source.cacheOptions(lowMemory: _lowMemory));
        for (final entry in runtimeProps.entries) {
          try {
            if (decoder != null && entry.key == 'vd-lavc-dr') continue;
            await npInit.setProperty(entry.key, entry.value);
          } catch (_) {}
        }
      }
      // 仅记录去噪且限频后的 warn/error 日志，并在持续 underrun / 音画漂移时触发自愈
      final subLog = player.stream.log.listen((l) {
        if (sourceKey.startsWith('source-v2:')) return;
        final t = l.text.trim();
        if (t.isEmpty) return;
        final now = DateTime.now();
        if (t.contains('Audio/Video desynchronisation detected')) {
          _schedulePlaybackSelfHeal(mp, reason: 'av-desync');
        } else if (t.contains('Audio device underrun detected')) {
          _mpvUnderrunHits
            ..removeWhere((ts) => now.difference(ts) > const Duration(seconds: 10))
            ..add(now);
          if (_mpvUnderrunHits.length >= 5) {
            _mpvUnderrunHits.clear();
            _schedulePlaybackSelfHeal(mp, reason: 'audio-underrun-storm');
          }
        } else if (t.contains('acquireLatestImage failed')) {
          _mpvImageReaderHits
            ..removeWhere((ts) => now.difference(ts) > const Duration(seconds: 10))
            ..add(now);
          if (_mpvImageReaderHits.length >= 6) {
            _mpvImageReaderHits.clear();
            _schedulePlaybackSelfHeal(mp, reason: 'aimagereader-timeout');
          }
        }
        if (!shouldLogMpvEntry(level: l.level, prefix: l.prefix, text: t)) {
          return;
        }
        final formatted = _mpvLogLimiter.formatIfAllowed(
          '${l.level}/${l.prefix}: $t',
          now: now,
        );
        if (formatted != null) {
          Log.i('mpv', formatted);
        }
      });
      final subErr = player.stream.error.listen((e) {
        if (seq == _loadSeq && mounted) Log.event(Diag.playerError, id: seq);
        if (sourceKey.startsWith('source-v2:')) {
          if (seq == _loadSeq && mounted && _sourcePlayback.ready) {
            final ranged = _ranges != null;
            if (ranged) Log.event(Diag.playerRangeFallback, id: seq);
            final fallback = !ranged &&
                _sourcePlayback.recovery() == PlaybackRecovery.fallback;
            unawaited(_syncNewServerMedia(recover: true, failed: fallback, retry: true));
          }
          return;
        }
        final formatted = _mpvLogLimiter.formatIfAllowed('ERROR: $e');
        if (formatted != null) {
          Log.i('mpv', formatted);
        }
      });
      bool waiting = false;
      final bufferTimer = Stopwatch();
      final subBuffer = player.stream.buffering.listen((buffering) {
        if (!sourceKey.startsWith('source-v2:') || !mounted || seq != _loadSeq ||
            buffering == waiting) {
          return;
        }
        waiting = buffering;
        if (identical(mp, _vc)) _checkStall(mp, buffering);
        if (seq != _loadSeq) return;
        if (waiting) {
          _sourcePlayback.interrupted();
          bufferTimer..reset()..start();
          _playbackSeekTracker.bufferingStarted();
          Log.event(Diag.bufferStart, id: seq);
        } else {
          Log.event(Diag.bufferEnd, id: seq, ms: bufferTimer.elapsedMilliseconds);
          _applyRemoteState();
        }
      });
      _mpvSubs
        ..clear()
        ..addAll([subLog, subErr, subBuffer]);
      if (sourceKey.startsWith('source-v2:')) {
        final progressLog = Stopwatch();
        Duration? previous;
        _mpvSubs.add(player.stream.position.listen((position) {
          if (!mounted || seq != _loadSeq) return;
          if (!player.state.playing || player.state.buffering) {
            _sourcePlayback.interrupted();
            return;
          }
          if (previous != null && position > previous! &&
              (!progressLog.isRunning || progressLog.elapsed >= const Duration(seconds: 10))) {
            progressLog..reset()..start();
            _sourcePlayback.noteProgress();
            Log.event(Diag.playerProgress, id: seq);
          }
          previous = position;
        }));
      }
      if (!mounted || seq != _loadSeq || !source.canOpen(DateTime.now())) {
        await _safeDisposePlayer(player, mp);
        if (mounted && seq == _loadSeq) {
          setState(() {
            _loadingKey = null;
            _busyMedia = false;
          });
        }
        return false;
      }
      Log.event(Diag.playerOpen, id: seq);
      final opening = player.open(
        Media(source.url, httpHeaders: source.headers,
            start: playbackStartOffset(recoveryPosition, live: isLive)),
        play: !s.localChatHistory || s.playback['isPlaying'] == true,
      );
      if (sourceKey.startsWith('source-v2:')) {
        await opening.timeout(const Duration(seconds: 20));
      } else {
        await opening;
      }
      // 等元数据就绪（最多 20 秒），避免黑屏卡住；直播流没有总时长，只要求视频宽高就绪。
      var lastWaitSig = '';
      for (var i = 0; i < 200; i++) {
        // 期间被新的加载取代，立刻放弃，绝不抢占 _vc
        if (seq != _loadSeq) {
          Log.i('player', 'abort seq=$seq (superseded by $_loadSeq)');
          await _safeDisposePlayer(player, mp);
          return false;
        }
        final hasVideo = (player.state.width ?? 0) > 0;
        if (isLive ? hasVideo : (player.state.duration > Duration.zero && hasVideo)) {
          break;
        }
        // 只在状态真的变化时打一条，别每 2 秒刷同样的内容
        final sig = '${player.state.duration.inMilliseconds}|'
            '${player.state.width}x${player.state.height}|'
            '${player.state.buffering}|${player.state.playing}|'
            '${player.state.position.inMilliseconds ~/ 1000}';
        if (sig != lastWaitSig) {
          lastWaitSig = sig;
          Log.i('player', 'waiting ${i * 100}ms '
              'dur=${player.state.duration.inMilliseconds} '
              'size=${player.state.width}x${player.state.height} '
              'buffering=${player.state.buffering} '
              'playing=${player.state.playing} '
              'pos=${player.state.position.inMilliseconds}');
        }
        await Future.delayed(const Duration(milliseconds: 100));
      }
      final st = player.state;
      Log.i('player',
          'initialized seq=$seq live=$isLive dur=${st.duration.inMilliseconds}ms '
          'size=${st.width}x${st.height} '
          'v=${st.volume} buffering=${st.buffering} playing=${st.playing} '
          'pos=${st.position.inMilliseconds}');
      // 代次已过期：这轮结果作废，销毁本实例
      if (seq != _loadSeq) {
        Log.i('player', 'discard seq=$seq result (superseded by $_loadSeq)');
        await _safeDisposePlayer(player, mp);
        return false;
      }
      final failed = isLive
          ? (st.width ?? 0) == 0
          : (st.duration == Duration.zero || (st.width ?? 0) == 0);
      Log.event(failed ? Diag.playerTimeout : Diag.playerReady, id: seq);
      if (!failed && sourceKey.startsWith('source-v2:')) {
        if (s.playback['isPlaying'] != true) {
          Log.event(Diag.playerPaused, id: seq);
        } else if (st.buffering) {
          Log.event(Diag.playerWaiting, id: seq);
        }
      }
      if (failed) {
        Log.i('player',
            'DIAG 元数据缺失（live=$isLive）。seq=$seq');
        await _safeDisposePlayer(player, mp);
        if (mounted) {
          setState(() {
            _busyMedia = false;
            _loadingKey = null;
          });
        }
        return false;
      }
      if (!mounted) {
        await _safeDisposePlayer(player, mp);
        return false;
      }
      if (!isLive) {
        _liveRoom = null;
        _livePlay = null;
        _liveQualityKey = '';
        _liveDanmakuTab = false;
        _liveDanmakuFeed.clear();
        _liveDanmakuStatus = '';
        unawaited(_liveDanmakuClient?.disconnect());
      }
      final initAr = mp.value.aspectRatio;
      if (mp.value.size.width > 0 && mp.value.size.height > 0 && initAr > 0) {
        _lastVideoAspectRatio = initAr;
        _lastVideoVertical = initAr < 0.85;
      }
      setState(() {
        _vc = mp;
        _busyMedia = false;
        _loadingKey = null;
        _loadedSourceKey = sourceKey; // 仅成功时提交，失败可重试
      });
      unawaited(mp.setVolume(_muted ? 0.0 : _volume));
      if (_audioOnly && !isLive) {
        try {
          final np = mp.player.platform;
          if (np is NativePlayer) {
            await np.setProperty('vid', 'no');
          }
        } catch (_) {}
      }
      _syncPlaybackServices(forceBgUpdate: true);
      // 新源加载成功：清掉自动连播的两个状态。
      //   · _autoNextFired：上一集结尾置了 true，不清的话新集播完不会再触发
      //   · _eofPosMs/_eofStillSinceMs：EOF 停滞判定的计时，必须从新源重新算
      _autoNextFired = false;
      _eofPosMs = -1;
      _eofStillSinceMs = 0;
      _archivedFileId = '';
      _watchSessionId = '${DateTime.now().millisecondsSinceEpoch}';
      _skippedIntroKey = '';
      _skippedOutroKey = '';
      _archiveReplayDanmaku = const [];
      _replayedArchiveIds.clear();
      _lastReplayPosSec = 0;
      // 按当前清晰度偏好限制解码输出高度（原画则清空滤镜）
      unawaited(mp.applyMaxHeight(s.playbackQualityHeight));
      _subDelay = 0.0;
      _abStart = null;
      _abEnd = null;
      _localPaused = false;
      _localPauseRev = -1;
      _localPauseGuardUntil = null;
      if (_audioDelay.abs() >= 0.05) {
        unawaited(mp.setAudioDelay(_audioDelay));
      }
      if (isLive) {
        _controlsVisible = true;
        _startControlsTimer();
        _dumpLayout();
        return true;
      }
      // 首页/历史续播：如果这次开播正是续播目标且片源匹配，先跳回上次进度再同步播放态，
      // 避免 _applyRemoteState(force: true) 用服务端初始的 0 秒覆盖本地续播进度。
      var didResumeSeek = false;
      double? resumedSeekSec;
      final seekSec = _pendingResumeSec;
      final resumeAt = _pendingResumeAt;
      if (seekSec != null &&
          resumeAt != null &&
          DateTime.now().difference(resumeAt) < const Duration(seconds: 25)) {
        final targetKey = _pendingResumeKey;
        final matched = targetKey.isNotEmpty &&
            (sourceKey == targetKey ||
                sourceKey.startsWith('$targetKey|') ||
                (sourceKey.startsWith('remote:') &&
                    targetKey.startsWith('remote:') &&
                    _sameQuarkPath(
                      sourceKey.substring('remote:'.length),
                      targetKey.substring('remote:'.length),
                    )));
        if (matched) {
          _pendingResumeSec = null;
          _pendingResumeKey = '';
          _pendingResumeAt = null;
          final durSec = st.duration.inMilliseconds / 1000.0;
          if (durSec <= 0 || seekSec < durSec - 3) {
            didResumeSeek = true;
            resumedSeekSec = seekSec;
            _activeResumeTargetSec = seekSec;
            _activeResumeAt = DateTime.now();
            _lastKnownPositionSec = seekSec;
            Log.i('resume', '自动恢复进度 seek=${seekSec.round()}s key=$sourceKey');
            _lastSeekAt = DateTime.now();
            s.playback['currentTime'] = seekSec;
            s.playback['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
            await mp.seekTo(Duration(milliseconds: (seekSec * 1000).round()));
            unawaited(
                AppSession.I.playbackCommand('seek', currentTime: seekSec));
          }
        }
      }
      // forcePlay: 新加载的片源一定要真的播起来；若刚做了续播定位，不再强制拉回服务端旧时间。
      if (recoveryPosition != null && !isLive) {
        if (openingOperation == _playbackOperation(s)) {
          // Duration was unknown when Media.start was set. Some decoders
          // land at EOF for an expired snapshot, others already start at zero.
          if (s.localChatHistory && !didResumeSeek &&
              shouldResetExpiredStart(recoveryPosition, st.duration,
                  st.position, completed: st.completed)) {
            await mp.seekTo(Duration.zero);
            if (!mounted || seq != _loadSeq || !identical(mp, _vc)) return false;
          }
          // Opening already applied this snapshot. Don't flush the new buffer
          // again for the same operation while the position stream catches up.
          _playbackSeekTracker.markAligned(openingOperation);
          _lastSeekAt = DateTime.now();
        }
        _applyRemoteState(force: false, forcePlay: false);
      } else {
        _applyRemoteState(force: !didResumeSeek, forcePlay: true);
      }
      // 开播后启动控件自动隐藏计时。
      //
      // 之前只在「点画面唤出」「点播放/暂停」「进出全屏」时启动，
      // 进房间自动开播这条路径完全没有计时器 → 控件一直挂着不消失。
      _controlsVisible = true;
      _startControlsTimer();
      // 打开即算看过：立刻写一条历史，不等 10 秒定时器。
      // 刚执行完 resume seek 时 mpv 的 position 异步流可能仍为 0s/0.08s，
      // 传入 overridePositionSec 防止把原本看过的进度洗白成 0s。
      _reportNow(
        mp,
        overridePositionSec: didResumeSeek ? resumedSeekSec : null,
      );
      _dumpLayout();
      // 字幕：播放器就绪后再挂载（内嵌轨要等媒体加载完才能读到）
      if (!s.localChatHistory) unawaited(_attachSubtitles(mp, s));
      // 二刷回放归档弹幕：加载同片历史归档弹幕随进度飘屏
      if (!s.localChatHistory) unawaited(_loadArchiveReplay(mp, s));
      return true;
    } catch (e, st) {
      Log.event(Diag.playerError, id: seq, error: e, stack: st);
      Log.e('player', 'init failed', st);
      if (openingPlayer != null) {
        if (identical(_vc, openingPlayer)) _vc = null;
        await _safeDisposePlayer(openingPlayer.player, openingPlayer);
      }
      if (mounted) {
        setState(() {
          _busyMedia = false;
          _loadingKey = null;
        });
      }
      return false;
    }
  }
}



/// media_kit 播放器适配层：保留原先 video_player 的调用形态，
/// 底层换成 libmpv（与 Kazumi 同内核），换来全格式/字幕/音轨能力。
class _MpValue {
  const _MpValue({
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.aspectRatio,
    required this.size,
    required this.isInitialized,
    required this.playbackSpeed,
    this.isBuffering = false,
  });

  final Duration position;
  final Duration duration;
  final bool isPlaying;
  final double aspectRatio;
  final Size size;
  final bool isInitialized;
  final double playbackSpeed;
  final bool isBuffering;
}

@visibleForTesting
VideoControllerConfiguration roomVideoConfiguration(String? decoder) {
  if (decoder == null) {
    return const VideoControllerConfiguration(hwdec: 'mediacodec');
  }
  return VideoControllerConfiguration(
    vo: 'gpu',
    hwdec: decoder,
    enableHardwareAcceleration: decoder != 'no',
    androidAttachSurfaceAfterVideoParameters: false,
  );
}

class _Mp {
  _Mp(this.player, this.decoder)
      : controller = VideoController(player,
            configuration: roomVideoConfiguration(decoder));

  final String? decoder;
  bool hlsVod = false;
  final Player player;
  final VideoController controller;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  _MpValue get value {
    final st = player.state;
    final w = (st.width ?? 0).toDouble();
    final h = (st.height ?? 0).toDouble();
    return _MpValue(
      position: st.position,
      duration: st.duration,
      isPlaying: st.playing,
      aspectRatio: (w > 0 && h > 0) ? w / h : 16 / 9,
      size: Size(w, h),
      isInitialized: st.duration > Duration.zero || w > 0,
      playbackSpeed: st.rate,
      isBuffering: st.buffering,
    );
  }

  Duration get position => player.state.position;
  Duration get duration => player.state.duration;
  bool get isPlaying => player.state.playing;
  bool get initialized => value.isInitialized;

  Future<void> seekTo(Duration d) => player.seek(d);
  Future<void> play() => player.play();
  Future<void> pause() => player.pause();
  Future<void> setPlaybackSpeed(double speed) => player.setRate(speed);
  Future<void> setVolume(double v) =>
      player.setVolume((v.clamp(0.0, 1.0)) * 100.0);
  Future<Uint8List?> screenshot() => player.screenshot();


  /// 清晰度功能已从产品里移除（这台设备的 libmpv 没有 scale 滤镜，
  /// 所有降档写法都无效，只会刷出 "No such filter: 'scale'" 之类错误）。
  /// 这里只保证原画状态：清掉历史遗留的滤镜，保留当前解码设置。
  Future<void> applyMaxHeight(int maxHeight) async {
    if (_disposed || maxHeight > 0) return;
    try {
      final p = player.platform;
      if (p is! NativePlayer) return;
      // 旧版本可能残留过 vf / skiploopfilter，加载时清一次即可
      await p.setProperty('vf', '');
      await p.setProperty('vd-lavc-skiploopfilter', 'default');
      // Decoder selection belongs to VideoController. Reapplying hwdec here can reset video output.
    } catch (_) {
      // 清属性失败不影响播放，静默
    }
  }

  /// 动态调整字幕时间偏移（秒）
  Future<void> setSubtitleDelay(double seconds) async {
    if (_disposed) return;
    try {
      final p = player.platform;
      if (p is! NativePlayer) return;
      await p.setProperty('sub-delay', seconds.toStringAsFixed(2));
    } catch (_) {}
  }

  /// 动态调整音频时间偏移（秒）
  Future<void> setAudioDelay(double seconds) async {
    if (_disposed) return;
    try {
      final p = player.platform;
      if (p is! NativePlayer) return;
      await p.setProperty('audio-delay', seconds.toStringAsFixed(2));
    } catch (_) {}
  }

  /// 音频输出自愈：通话/切前台/连续 underrun 后重载音频输出设备并恢复音量与偏移，
  /// 避免 Android OpenSL ES 陷入假播放无声状态。
  Future<void> reloadAudio({
    required bool muted,
    double volume = 1,
    double audioDelay = 0.0,
  }) async {
    if (_disposed) return;
    try {
      final p = player.platform;
      if (p is NativePlayer) {
        await p.command(['ao-reload']);
      }
      await setVolume(muted ? 0.0 : volume);
      if (audioDelay.abs() >= 0.05) {
        await setAudioDelay(audioDelay);
      }
    } catch (_) {}
  }

  Future<void> dispose() {
    if (_disposeFuture != null) return _disposeFuture!;
    _disposed = true;
    _disposeFuture = () async {
      try {
        await player.stop();
      } catch (_) {}
      try {
        await player.dispose();
      } catch (e) {
        Log.i('player', 'mpv dispose ignored: $e');
      }
    }();
    return _disposeFuture!;
  }
}

/// 发弹幕面板：输入框（不自动弹输入法）+ 实时颜色预览 + 快捷热词 + 图片表情包（紧凑单手设计）
class _DanmakuComposeSheet extends StatefulWidget {
  const _DanmakuComposeSheet({required this.initialColor});
  final Color initialColor;

  @override
  State<_DanmakuComposeSheet> createState() => _DanmakuComposeSheetState();
}

class _DanmakuComposeSheetState extends State<_DanmakuComposeSheet> {
  static const _quickPhrases = <String>[
    '哈哈哈',
    '名场面！',
    '好甜！',
    '前方高能',
    '神作！',
    '截屏当壁纸',
  ];

  late final TextEditingController _ctrl;
  late final FocusNode _focusNode;
  late Color _color;
  bool _sending = false;
  bool _showStickers = true;
  bool _pickingSticker = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController();
    _focusNode = FocusNode();
    _color = widget.initialColor;
    DanmakuStickerStore.I.addListener(_onStickersChanged);
    unawaited(DanmakuStickerStore.I.ensureLoaded());
  }

  @override
  void dispose() {
    DanmakuStickerStore.I.removeListener(_onStickersChanged);
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onStickersChanged() {
    if (mounted) setState(() {});
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    Navigator.pop(context, {'text': text, 'color': _color});
  }

  void _sendPhrase(String phrase) {
    if (_sending) return;
    setState(() => _sending = true);
    Navigator.pop(context, {'text': phrase, 'color': _color});
  }

  void _sendSavedSticker(File file) {
    if (_sending) return;
    setState(() => _sending = true);
    Navigator.pop(context, {
      'text': _ctrl.text.trim(),
      'color': _color,
      'imagePath': file.path,
      'imageName': file.path.split(RegExp(r'[\\/]')).last,
    });
  }

  Future<void> _pickAndSendImage() async {
    if (_sending || _pickingSticker) return;
    _focusNode.unfocus();
    setState(() => _pickingSticker = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (!mounted || picked == null || picked.files.isEmpty) return;
      final f = picked.files.first;
      final hasPath = (f.path ?? '').isNotEmpty;
      final hasBytes = f.bytes != null && f.bytes!.isNotEmpty;
      if (!hasPath && !hasBytes) return;
      // 顺手存一份到常用表情包库，方便下次一点即发
      final saved = await DanmakuStickerStore.I.saveSticker(
        sourcePath: hasPath ? f.path : null,
        bytes: f.bytes,
        filename: f.name,
      );
      if (!mounted) return;
      setState(() => _sending = true);
      Navigator.pop(context, {
        'text': _ctrl.text.trim(),
        'color': _color,
        'imagePath': saved?.path ?? (hasPath ? f.path! : ''),
        'imageBytes': saved == null ? f.bytes : null,
        'imageName': saved != null
            ? saved.path.split(RegExp(r'[\\/]')).last
            : f.name,
      });
    } finally {
      if (mounted) setState(() => _pickingSticker = false);
    }
  }

  Future<void> _addStickersToPack() async {
    if (_pickingSticker) return;
    _focusNode.unfocus();
    setState(() => _pickingSticker = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      for (final f in picked.files) {
        await DanmakuStickerStore.I.saveSticker(
          sourcePath: (f.path ?? '').isNotEmpty ? f.path : null,
          bytes: f.bytes,
          filename: f.name,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingSticker = false);
    }
  }

  Future<void> _confirmDeleteSticker(File file) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: D.card,
        title: Text('删除表情包', style: t(15, w: FontWeight.w700, color: D.text)),
        content: Text('确定从本地弹幕表情包中移除这张图片吗？',
            style: t(13, color: D.text2)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除', style: TextStyle(color: Color(0xFFFF6B6B))),
          ),
        ],
      ),
    );
    if (ok == true) {
      await DanmakuStickerStore.I.removeSticker(file.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final landscape = media.size.width > media.size.height;
    final maxH = (media.size.height - bottomInset - media.padding.top - 16)
        .clamp(120.0, media.size.height);
    final canSend = _ctrl.text.trim().isNotEmpty && !_sending;
    final stickers = DanmakuStickerStore.I.stickers;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxH,
            maxWidth: landscape ? 620.0 : media.size.width,
          ),
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            decoration: BoxDecoration(
              color: const Color(0xEC16141C),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 第 1 行：实时配色输入框（不自动弹输入法）+ 表情包切换 + 发送胶囊
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: _color.withValues(alpha: 0.45),
                                width: 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _ctrl,
                                    focusNode: _focusNode,
                                    autofocus: false,
                                    maxLength: 100,
                                    textInputAction: TextInputAction.send,
                                    onChanged: (_) => setState(() {}),
                                    onSubmitted: (_) => _submit(),
                                    cursorColor: _color == Colors.white
                                        ? D.green
                                        : _color,
                                    style: t(14.5, w: FontWeight.w600, color: _color)
                                        .copyWith(
                                      shadows: const [
                                        Shadow(
                                            blurRadius: 4,
                                            color: Colors.black54,
                                            offset: Offset(0, 1)),
                                      ],
                                    ),
                                    decoration: InputDecoration(
                                      filled: false,
                                      counterText: '',
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 7),
                                      hintText: '发一条弹幕一起看…',
                                      hintStyle: t(13.5,
                                          w: FontWeight.w500, color: D.text3),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${_ctrl.text.characters.length}/100',
                                  style: T2.tabular(t(10.5,
                                      w: FontWeight.w600, color: D.text3)),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () {
                            if (!_showStickers) _focusNode.unfocus();
                            setState(() => _showStickers = !_showStickers);
                          },
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _showStickers
                                  ? D.greenDim
                                  : Colors.white.withValues(alpha: 0.08),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _showStickers
                                    ? D.green.withValues(alpha: 0.5)
                                    : Colors.white.withValues(alpha: 0.14),
                              ),
                            ),
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 19,
                              color: _showStickers ? D.green : D.text2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: canSend ? _submit : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: D.green,
                            foregroundColor: D.onAccent,
                            disabledBackgroundColor:
                                Colors.white.withValues(alpha: 0.10),
                            disabledForegroundColor: D.text3,
                            minimumSize: const Size(60, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('发送'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // 第 2 行：紧凑色板选择
                    Row(
                      children: [
                        Icon(Icons.palette_outlined,
                            size: 16, color: D.text3),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 34,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _danmakuColors.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, i) {
                                final c = _danmakuColors[i];
                                final on = c.toARGB32() == _color.toARGB32();
                                return GestureDetector(
                                  onTap: () => setState(() => _color = c),
                                  behavior: HitTestBehavior.opaque,
                                  child: SizedBox(
                                    width: 34,
                                    height: 34,
                                    child: Center(
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 140),
                                        width: on ? 28 : 22,
                                        height: on ? 28 : 22,
                                        decoration: BoxDecoration(
                                          color: c,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: on ? Colors.white : D.line,
                                            width: on ? 2.2 : 1,
                                          ),
                                          boxShadow: on
                                              ? [
                                                  BoxShadow(
                                                    color: c.withValues(
                                                        alpha: 0.5),
                                                    blurRadius: 8,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                        child: on
                                            ? Icon(
                                                Icons.check_rounded,
                                                size: 14,
                                                color:
                                                    c.computeLuminance() > 0.6
                                                        ? Colors.black87
                                                        : Colors.white,
                                              )
                                            : null,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 第 3 行：一点即发快捷热词
                    SizedBox(
                      height: 30,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _quickPhrases.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final phrase = _quickPhrases[i];
                          return GestureDetector(
                            onTap: () => _sendPhrase(phrase),
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.12)),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                phrase,
                                style: t(11.5,
                                    w: FontWeight.w600, color: D.text2),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    // 第 4 行：图片表情包区（点开即选，支持相册直发与本地收藏，长按删除）
                    if (_showStickers) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(Icons.image_outlined, size: 15, color: D.text3),
                          const SizedBox(width: 6),
                          Text(
                            stickers.isEmpty
                                ? '图片表情包'
                                : '图片表情包 (${stickers.length})',
                            style: t(11.5, w: FontWeight.w700, color: D.text2),
                          ),
                          const Spacer(),
                          GestureDetector(
                            onTap: _pickingSticker ? null : _pickAndSendImage,
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: D.greenDim,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color: D.green.withValues(alpha: 0.45)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.photo_library_outlined,
                                      size: 13, color: D.green),
                                  const SizedBox(width: 4),
                                  Text('相册直发',
                                      style: t(11,
                                          w: FontWeight.w700, color: D.green)),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: _pickingSticker ? null : _addStickersToPack,
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.14)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_rounded,
                                      size: 14, color: D.text2),
                                  const SizedBox(width: 2),
                                  Text('添加',
                                      style: t(11,
                                          w: FontWeight.w700, color: D.text2)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (stickers.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.045),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08)),
                          ),
                          child: Text(
                            '支持 PNG / JPG / WEBP / GIF 动图，发送时按画面自适应比例，不裁切拉伸；点右上「添加」可批量收藏常用表情包。',
                            style: t(11, color: D.text3, height: 1.4),
                          ),
                        )
                      else
                        SizedBox(
                          height: 68,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: stickers.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (_, i) {
                              final f = stickers[i];
                              return GestureDetector(
                                onTap: () => _sendSavedSticker(f),
                                onLongPress: () => _confirmDeleteSticker(f),
                                behavior: HitTestBehavior.opaque,
                                child: Container(
                                  width: 68,
                                  height: 68,
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.12),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      f,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, _, _) => Icon(
                                        Icons.broken_image_outlined,
                                        size: 22,
                                        color: D.text3,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一条「自己刚发的」弹幕记录，用于抑制服务端回推造成的重复飘屏。
class _LocalEcho {
  _LocalEcho(this.text, this.at);
  final String text;
  final DateTime at;
}

class _Flying {
  _Flying({
    required this.text,
    required this.lane,
    required this.duration,
    required this.width,
    this.spanLanes = 1,
    this.fontSize = 14,
    this.opacity = 1.0,
    this.color = Colors.white,
    this.imageUrl,
    this.localImagePath,
    this.localImageBytes,
  })  : id = '${_flyingSeq++}',
        startedAt = DateTime.now();

  /// 全局自增序号：同一微秒内连发两条相同文本也必须拿到不同的 key，
  /// 否则同一个 Stack 里出现重复 ValueKey，Flutter 会当成同一个 widget 或直接报错。
  static int _flyingSeq = 0;

  final String id;
  final String text;
  final int lane;
  final int spanLanes;
  final Duration duration;

  /// 估算的像素宽度，用于轨道碰撞检测。
  final double width;

  /// 入场时刻，用来算「已经飞了多久」。
  final DateTime startedAt;

  final double fontSize;
  final double opacity;
  final Color color;
  final String? imageUrl;
  final String? localImagePath;
  final Uint8List? localImageBytes;

  bool get hasImage =>
      (imageUrl != null && imageUrl!.isNotEmpty) ||
      (localImagePath != null && localImagePath!.isNotEmpty) ||
      (localImageBytes != null && localImageBytes!.isNotEmpty);
}

/// 弹幕可选颜色（对齐哔哩哔哩的 8 色 + 白色）
const List<Color> _danmakuColors = [
  Color(0xFFFFFFFF), // 白
  Color(0xFFFF5252), // 红
  Color(0xFFFF9800), // 橙
  Color(0xFFFFEB3B), // 黄
  Color(0xFF69F0AE), // 绿
  Color(0xFF40C4FF), // 蓝
  Color(0xFFB388FF), // 紫
  Color(0xFFFF80AB), // 粉
  Color(0xFF9E9E9E), // 灰
];

/// 颜色名 → 颜色，服务端若下发名字也能识别
const Map<String, Color> _danmakuColorPresets = {
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFFF5252),
  'orange': Color(0xFFFF9800),
  'yellow': Color(0xFFFFEB3B),
  'green': Color(0xFF69F0AE),
  'blue': Color(0xFF40C4FF),
  'purple': Color(0xFFB388FF),
  'pink': Color(0xFFFF80AB),
  'gray': Color(0xFF9E9E9E),
};

/// Color → 服务端可存字符串
String danmakuColorToHex(Color c) {
  final v = c.toARGB32() & 0xFFFFFF;
  return '#${v.toRadixString(16).padLeft(6, '0')}';
}

/// 单条弹幕（支持纯文字与自适应尺寸图片表情包）：从右向左匀速飞过，结束后回调移除
class _FlyingText extends StatefulWidget {
  const _FlyingText({
    super.key,
    required this.text,
    required this.lane,
    required this.duration,
    required this.width,
    required this.height,
    required this.onDone,
    this.topOffset = 0,
    this.fontSize = 14,
    this.opacity = 1.0,
    this.color = Colors.white,
    this.imageUrl,
    this.localImagePath,
    this.localImageBytes,
  });

  final String text;
  final int lane;
  final Duration duration;
  final double width;
  final double height;
  /// 可见画面在容器内的纵向起点（letterbox 黑边高度）。
  /// 弹幕只在这个矩形内排 lane，否则会飘进黑边里看不见。
  final double topOffset;
  final VoidCallback onDone;
  final double fontSize;
  final double opacity;
  final Color color;
  final String? imageUrl;
  final String? localImagePath;
  final Uint8List? localImageBytes;

  bool get hasImage =>
      (imageUrl != null && imageUrl!.isNotEmpty) ||
      (localImagePath != null && localImagePath!.isNotEmpty) ||
      (localImageBytes != null && localImageBytes!.isNotEmpty);

  @override
  State<_FlyingText> createState() => _FlyingTextState();
}

class _FlyingTextState extends State<_FlyingText> {
  /// 锁定入场时的可用高度。
  late double _frozenH;

  @override
  void initState() {
    super.initState();
    _frozenH = widget.height;
  }

  @override
  void didUpdateWidget(covariant _FlyingText old) {
    super.didUpdateWidget(old);
    if ((widget.height - _frozenH).abs() > _frozenH * 0.15) {
      _frozenH = widget.height;
    }
  }

  Widget _buildStickerImage(AdaptiveStickerBox box) {
    Widget img;
    if (widget.localImageBytes != null && widget.localImageBytes!.isNotEmpty) {
      img = Image.memory(
        widget.localImageBytes!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (widget.localImagePath != null &&
        widget.localImagePath!.isNotEmpty) {
      img = Image.file(
        File(widget.localImagePath!),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      img = Image.network(
        widget.imageUrl!,
        headers: AppSession.I.mediaHeaders,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: box.maxHeight,
        maxWidth: box.maxWidth,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: img,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = _frozenH;
    final fs = widget.fontSize;
    final laneH = fs * 1.4;
    final stickerBox = widget.hasImage
        ? computeAdaptiveStickerBox(
            viewportWidth: widget.width,
            viewportHeight: h,
            fontSize: fs,
          )
        : null;
    final itemH = stickerBox != null ? (stickerBox.maxHeight + 6) : laneH;
    final maxTop = (h - itemH).clamp(0.0, h);
    final top = (widget.lane * laneH + 6).clamp(0.0, maxTop) + widget.topOffset;

    Widget content;
    if (stickerBox != null) {
      content = Opacity(
        opacity: widget.opacity.clamp(0.0, 1.0),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.text.isNotEmpty) ...[
                Text(
                  widget.text,
                  maxLines: 1,
                  style: tEmoji(fs, w: FontWeight.w700, color: widget.color)
                      .copyWith(
                    shadows: const [
                      Shadow(
                          blurRadius: 4,
                          color: Colors.black87,
                          offset: Offset(0, 1)),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              _buildStickerImage(stickerBox),
            ],
          ),
        ),
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          widget.text,
          maxLines: 1,
          style: tEmoji(fs, w: FontWeight.w700, color: widget.color).copyWith(
            color: widget.color.withValues(alpha: widget.opacity),
            shadows: const [
              Shadow(
                  blurRadius: 4, color: Colors.black87, offset: Offset(0, 1)),
            ],
          ),
        ),
      );
    }

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: -1.0),
      duration: widget.duration,
      curve: Curves.linear,
      onEnd: widget.onDone,
      builder: (context, v, child) {
        return Positioned(
          top: top,
          left: 0,
          right: 0,
          child: Transform.translate(
            offset: Offset(v * widget.width, 0),
            child: Align(alignment: Alignment.centerLeft, child: child),
          ),
        );
      },
      child: content,
    );
  }
}

/// 生成 libmpv 运行时音视频同步与缓冲配置：
/// - 显式关闭 `osd-level`（替代 Android 下报错的 `osc`）与 `cache-on-disk`（消除 lavf 磁盘缓存报错）；
/// - 本地缓存文件关闭网络 stream cache；
/// - Android 提高 `audio-buffer` 至 0.5s 并固定 `video-sync=audio` + `framedrop=vo` + `audio-fallback-to-null=yes`，
///   抑制 OpenSL ES 频繁 underrun 与音画漂移。
@visibleForTesting
Map<String, String> buildMpvRuntimeProperties({
  required bool isLive,
  required bool isLocalFile,
  required bool isAndroid,
}) {
  return <String, String>{
    'osd-level': '0',
    'cache-on-disk': 'no',
    'cache': isLocalFile ? 'no' : 'yes',
    'demuxer-readahead-secs': isLive ? '3' : '20',
    'video-sync': 'audio',
    'framedrop': 'vo',
    'hr-seek-framedrop': 'yes',
    'initial-audio-sync': 'yes',
    'audio-fallback-to-null': 'yes',
    if (isAndroid) ...{
      'audio-buffer': '0.5',
      'vd-lavc-dr': 'yes',
    },
  };
}

/// 判断一条 libmpv 日志是否需要落盘：仅放行 warn/error/fatal，并过滤已知无害噪音。
@visibleForTesting
bool shouldLogMpvEntry({
  required String level,
  required String prefix,
  required String text,
}) {
  final lv = level.trim().toLowerCase();
  if (lv != 'warn' && lv != 'error' && lv != 'fatal') return false;
  final body = text.trim();
  if (body.isEmpty) return false;
  if (body.contains('_setProperty(osc')) return false;
  if (prefix == 'playlist' && body.contains('Reading plaintext playlist')) {
    return false;
  }
  return true;
}

/// mpv 高频同类日志指纹限频器，避免瞬时 underrun/aimagereader 风暴高频写盘拖慢播放。
@visibleForTesting
class MpvLogRateLimiter {
  MpvLogRateLimiter({this.window = const Duration(seconds: 10)});

  final Duration window;
  final Map<String, DateTime> _lastLoggedAt = {};
  final Map<String, int> _suppressed = {};

  String? formatIfAllowed(String message, {DateTime? now}) {
    final ts = now ?? DateTime.now();
    final last = _lastLoggedAt[message];
    if (last != null && ts.difference(last) < window) {
      _suppressed[message] = (_suppressed[message] ?? 0) + 1;
      return null;
    }
    final skipped = _suppressed.remove(message) ?? 0;
    _lastLoggedAt[message] = ts;
    if (_lastLoggedAt.length > 64) {
      _lastLoggedAt.removeWhere((_, v) => ts.difference(v) > window * 3);
    }
    return skipped > 0 ? '$message (suppressed x$skipped)' : message;
  }
}

/// 解析当前生效的竖屏视频状态：切集/加载过渡期间沿用上一次有效视频方向，
/// 避免红果短剧下一集瞬间塌陷成 16:9 矮高度导致下方聊天栏上跳。
@visibleForTesting
bool resolveEffectiveVideoVertical({
  required bool initialized,
  required double currentAspectRatio,
  required double? lastValidAspectRatio,
  required bool lastValidVertical,
  required bool isSwitchingOrLoading,
  String pendingSourceKey = '',
}) {
  if (initialized && currentAspectRatio > 0) {
    return currentAspectRatio < 0.85;
  }
  if (isSwitchingOrLoading) {
    if (lastValidAspectRatio != null && lastValidAspectRatio > 0) {
      return lastValidVertical;
    }
    if (pendingSourceKey.startsWith('hongguo:')) {
      return true;
    }
  }
  return false;
}

/// 解析当前生效的视频宽高比：切集加载期间沿用上一次有效宽高比占位。
@visibleForTesting
double resolveEffectiveAspectRatio({
  required bool initialized,
  required double currentAspectRatio,
  required double? lastValidAspectRatio,
  required bool isSwitchingOrLoading,
  String pendingSourceKey = '',
}) {
  if (initialized && currentAspectRatio > 0) {
    return currentAspectRatio;
  }
  if (isSwitchingOrLoading) {
    if (lastValidAspectRatio != null && lastValidAspectRatio > 0) {
      return lastValidAspectRatio;
    }
    if (pendingSourceKey.startsWith('hongguo:')) {
      return 9 / 16;
    }
  }
  return 16 / 9;
}

bool _isSystemMessageRecord(Map<String, dynamic> m) {
  final kind = (m['type'] ?? m['channel'] ?? '').toString().toLowerCase();
  if (kind == 'announcement' || kind == 'system' || kind == 'notice') {
    return true;
  }
  if (m['channel'] == 'chat-message' || m['channel'] == 'danmaku') return false;
  final from = (m['from'] ?? m['username'] ?? m['sender'] ?? '')
      .toString()
      .toLowerCase();
  if (from == 'system' || from == 'server') return true;
  final text = (m['text'] ?? '').toString();
  return text.contains('已进入当前房间') || text.contains('已离开当前房间');
}

DateTime? _parseMessageTime(Map<String, dynamic> m) {
  final raw = (m['timestamp'] ?? m['createdAt'] ?? m['time'] ?? '').toString();
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

/// 合并聊天流与全屏弹幕流，保证全屏发送与接收的弹幕都稳定同步进聊天栏（不重、不漏）：
/// - 按 id 严格去重，连发两条相同内容/表情（不同 id）不会被误吞；
/// - 仅在匹配到未配对的普通聊天消息（竖屏双发 chat-message + danmaku，4 秒内同人同内容）时去重；
/// - 过滤系统进出房/超管公告，不污染聊天记录。
@visibleForTesting
List<Map<String, dynamic>> mergeChatAndDanmakuMessages({
  required List<Map<String, dynamic>> chatMessages,
  required List<Map<String, dynamic>> danmakuMessages,
  List<Map<String, dynamic>> localSyncedDanmaku = const [],
}) {
  final merged = <Map<String, dynamic>>[];
  final seenIds = <String>{};

  for (final c in chatMessages) {
    final id = (c['id'] ?? c['messageId'] ?? c['msgId'] ?? '').toString();
    if (id.isNotEmpty && !seenIds.add(id)) continue;
    merged.add(c);
  }

  // 记录已与某条弹幕配对过的普通 chat 索引（竖屏双发一对一消重，防止误吞连发）
  final matchedNonDanmakuChatIndices = <int>{};
  final candidates = <Map<String, dynamic>>[
    ...danmakuMessages,
    ...localSyncedDanmaku,
  ];
  final extraDanmaku = <Map<String, dynamic>>[];

  for (final d in candidates) {
    if (_isSystemMessageRecord(d)) continue;
    final text = (d['text'] ?? '').toString().trim();
    final imageUrl = (d['imageUrl'] ?? '').toString().trim();
    if (text.isEmpty && imageUrl.isEmpty) continue;

    final id = (d['id'] ?? d['messageId'] ?? d['msgId'] ?? '').toString();
    if (id.isNotEmpty && seenIds.contains(id)) continue;

    final from = (d['from'] ?? d['username'] ?? d['sender'] ?? '').toString();
    final dTime = _parseMessageTime(d);

    // 仅与尚未配对的普通聊天消息（非 danmaku 通道）做双发消重
    var matchedDualSend = false;
    for (var i = 0; i < merged.length; i++) {
      if (matchedNonDanmakuChatIndices.contains(i)) continue;
      final c = merged[i];
      final cKind = (c['type'] ?? '').toString().toLowerCase();
      final cChan = (c['channel'] ?? '').toString().toLowerCase();
      if (cKind == 'danmaku' || cChan == 'danmaku') continue;

      final cText = (c['text'] ?? '').toString().trim();
      final cImg = (c['imageUrl'] ?? '').toString().trim();
      final cFrom = (c['from'] ?? c['username'] ?? c['sender'] ?? '').toString();
      if (cText != text || cImg != imageUrl || cFrom != from) continue;

      final cTime = _parseMessageTime(c);
      if (dTime != null && cTime != null) {
        if (dTime.difference(cTime).inSeconds.abs() <= 4) {
          matchedNonDanmakuChatIndices.add(i);
          matchedDualSend = true;
          break;
        }
      } else if (id.isEmpty) {
        // 无时间戳且无 id 时按同内容双发处理，防止本地回退重复
        matchedNonDanmakuChatIndices.add(i);
        matchedDualSend = true;
        break;
      }
    }
    if (matchedDualSend) continue;

    // 避免同一条无 id 的本地回退重复加入
    if (id.isEmpty) {
      final dupExtra = extraDanmaku.any((e) {
        final eText = (e['text'] ?? '').toString().trim();
        final eImg = (e['imageUrl'] ?? '').toString().trim();
        final eFrom =
            (e['from'] ?? e['username'] ?? e['sender'] ?? '').toString();
        if (eText != text || eImg != imageUrl || eFrom != from) return false;
        final eTime = _parseMessageTime(e);
        if (dTime == null || eTime == null) return true;
        return dTime.difference(eTime).inSeconds.abs() <= 2;
      });
      if (dupExtra) continue;
    } else {
      seenIds.add(id);
    }

    extraDanmaku.add({
      ...d,
      'channel': 'danmaku',
    });
  }

  if (extraDanmaku.isEmpty) return merged;

  final result = List<Map<String, dynamic>>.from(merged);
  for (final item in extraDanmaku) {
    final t = _parseMessageTime(item);
    if (t == null) {
      result.add(item);
      continue;
    }
    var insertAt = result.length;
    for (var i = result.length - 1; i >= 0; i--) {
      final ct = _parseMessageTime(result[i]);
      if (ct == null || !t.isBefore(ct)) {
        insertAt = i + 1;
        break;
      }
      insertAt = i;
    }
    result.insert(insertAt, item);
  }
  return result;
}

/// 解析本次应上报的观看进度（秒）：
/// 1) 刚完成续播 seek（带 overridePositionSec 或处于 resumeGuardWindow 保护期内）且播放器
///    position 异步流尚未追上目标时，采用续播目标秒数，防止 0s / 0.08s 洗白原进度；
/// 2) 正常播放推进后直接采用真实 position；
/// 3) 播放器销毁/缓冲瞬间读到 0s 但存在有效 lastKnownPositionSec 时回退到最近有效进度；
/// 4) 新集从头播放（无 resume seek 且无历史进度）正常上报 0s。
@visibleForTesting
double resolveReportedPositionSec({
  required double playerPositionSec,
  double? overridePositionSec,
  double? activeResumeTargetSec,
  DateTime? activeResumeAt,
  double? lastKnownPositionSec,
  double durationSec = 0,
  DateTime? now,
  Duration resumeGuardWindow = const Duration(seconds: 6),
}) {
  final raw = playerPositionSec.isFinite && playerPositionSec > 0
      ? playerPositionSec
      : 0.0;
  double chosen = raw;

  if (overridePositionSec != null &&
      overridePositionSec.isFinite &&
      overridePositionSec > 0) {
    chosen = raw >= overridePositionSec - 1.0 ? raw : overridePositionSec;
  } else if (activeResumeTargetSec != null &&
      activeResumeTargetSec.isFinite &&
      activeResumeTargetSec > 0 &&
      activeResumeAt != null) {
    final ts = now ?? DateTime.now();
    if (ts.difference(activeResumeAt) <= resumeGuardWindow &&
        raw < activeResumeTargetSec - 2.0 &&
        raw < 5.0) {
      chosen = activeResumeTargetSec;
    }
  } else if (raw <= 0 &&
      lastKnownPositionSec != null &&
      lastKnownPositionSec.isFinite &&
      lastKnownPositionSec > 0) {
    chosen = lastKnownPositionSec;
  }

  if (durationSec > 0) {
    return chosen.clamp(0.0, durationSec);
  }
  return chosen < 0 ? 0.0 : chosen;
}

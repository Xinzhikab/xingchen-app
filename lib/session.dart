import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:prism_ui/color.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'app_theme_color.dart';
import 'live_service.dart';
import 'local_room_chat.dart';
import 'log.dart';
import 'session_admin.dart';
import 'smoke_config.dart';
import 'player/video_scale_mode.dart';
import 'player/source_request.dart';
import 'scraper.dart';
import 'update_service.dart';

/// 片库反查结果：剧名 + 集号
typedef LibraryLookup = ({String seriesTitle, int episode})? Function(
    String quarkPath);

/// 片库全量反查：供「我们的记录」/进度上报拿海报、seriesKey、整季集列表。
/// 返回值用 Map 是为了避免 session.dart 反向 import library_meta.dart（循环依赖）。
typedef LibraryDetailLookup = Map<String, dynamic>? Function(String quarkPath);

String _normalize(String input) {
    var u = input.trim();
    if (u.isEmpty) return '';
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

List<String> buildConnectCandidates(String primaryUrl, List<String> recents) {
  final primary = _normalize(primaryUrl);
  final uri = Uri.tryParse(primary);
  final seen = {Uri.tryParse(primary)?.originSafe};
  final preferred = <String>[];
  final others = <String>[];
  for (final raw in recents) {
    final url = _normalize(raw);
    final u = Uri.tryParse(url);
    final origin = u?.originSafe;
    if (origin == null || !seen.add(origin)) continue;
    final prioritize = uri?.scheme == 'http' || uri?.hasPort == true;
    (prioritize && u!.scheme == 'https' ? preferred : others).add(url);
  }
  return [primary, ...[...preferred, ...others].take(2)];
}

extension on Uri {
  String? get originSafe => host.isNotEmpty && (scheme == 'http' || scheme == 'https') ? origin : null;
}

// 异常原文可能带 URL 或凭据，仅输出类型、已知原因与系统错误码。
String formatConnectError(Object? error) {
  final message = error.toString().toLowerCase();
  final reason = ['failed host lookup', 'connection refused', 'connection reset',
    'connection closed', 'certificate_verify_failed', 'timed out', 'proxy', 'websocket']
      .where(message.contains).firstOrNull;
  final code = error is SocketException ? error.osError?.errorCode : null;
  return '${error.runtimeType}${reason == null ? "" : " ($reason)"}'
      '${code == null ? "" : " errno=$code"}';
}

/// 与 SyncWatch 服务端的会话：HTTP(session cookie) + socket.io
class AppSession extends ChangeNotifier {
  AppSession._();
  static final AppSession I = AppSession._();

  @visibleForTesting
  AppSession.forTesting();

  late final SessionAdmin adminSession = SessionAdmin(() => baseUrl, onChanged: notifyListeners);
  String siteNotice = '';
  bool maintenance = false;
  int _siteEpoch = 0;
  int _siteRevision = 0;
  int _siteRequest = 0;
  bool get roomModerationEnabled => _roomEventEnvelope &&
      roomState['capabilities'] is Map && roomState['capabilities']['roomModeration'] == true;
  bool get growthEnabled => _roomEventEnvelope &&
      roomState['capabilities'] is Map && roomState['capabilities']['growth'] == true;

  Future<Map<String, dynamic>> _quickRoomRequest(String event, Map<String, dynamic> payload) async {
    final result = await _ack(event, {...payload, 'operationId': newOperationId()});
    if (result['success'] != true) {
      return {'success': false,
        'code': result['_stale'] == true ? 'STALE_REQUEST' : 'ROOM_REQUEST_REJECTED'};
    }
    return {'success': true, if (result['profile'] is Map) 'profile': result['profile'],
      if (result['ranking'] is List) 'ranking': result['ranking']};
  }

  Future<Map<String, dynamic>> moderateRoom(String action, {String? username, String? text}) async {
    if (!roomModerationEnabled || !const {'announce', 'mute', 'unmute', 'kick', 'grant', 'revoke'}.contains(action)) {
      return {'success': false, 'code': 'UNSUPPORTED_EVENT'};
    }
    return _quickRoomRequest('room-moderate', {'action': action,
      'username': ?username, 'text': ?text});
  }

  Future<Map<String, dynamic>> growth(String action) async {
    if (!growthEnabled || !const {'get', 'check-in', 'ranking'}.contains(action)) {
      return {'success': false, 'code': 'UNSUPPORTED_EVENT'};
    }
    return _quickRoomRequest('growth', {'action': action});
  }

  Future<Map<String, dynamic>> requestPasswordReset({required String username, required String email}) async {
    final result = await _ack('password-reset-request', {'username': username, 'email': email});
    return {'success': result['success'] == true,
      if (result['success'] != true) 'code': 'RESET_REQUEST_REJECTED'};
  }

  Future<Map<String, dynamic>> confirmPasswordReset({required String username, required String email,
      required String emailVerificationCode, required String password}) async {
    final result = await _ack('password-reset-confirm', {'username': username, 'email': email,
      'emailVerificationCode': emailVerificationCode, 'password': password});
    return {'success': result['success'] == true,
      if (result['success'] != true) 'code': 'RESET_CONFIRM_REJECTED'};
  }

  Future<Map<String, dynamic>> fetchPublicConfig() async {
    final base = baseUrl;
    if (!SessionAdmin.trusted(base)) return {'success': false, 'code': 'UNTRUSTED_SERVER'};
    final epoch = _siteEpoch, revision = _siteRevision, request = ++_siteRequest;
    final source = socket, socketId = socket?.id;
    final client = Dio(BaseOptions(baseUrl: base, followRedirects: false,
      connectTimeout: const Duration(seconds: 8), receiveTimeout: const Duration(seconds: 10)));
    try {
      final response = await client.get('/api/public-config');
      if (baseUrl != base || epoch != _siteEpoch || revision != _siteRevision ||
          request != _siteRequest || !identical(source, socket) || socketId != socket?.id) {
        return {'success': false, 'code': 'STALE_REQUEST'};
      }
      final data = _asMap(response.data);
      siteNotice = data['siteNotice'] is String ? data['siteNotice'] as String : '';
      maintenance = data['maintenance'] == true;
      notifyListeners();
      return {'success': true, 'siteNotice': siteNotice, 'maintenance': maintenance};
    } catch (_) {
      return {'success': false, 'code': 'PUBLIC_CONFIG_UNAVAILABLE'};
    } finally { client.close(force: true); }
  }

  bool get localChatHistory => _localChatHistory;
  bool _singleServerOnly = false;
  bool get singleServerOnly => _singleServerOnly;

  Future<bool> connectTrustedServer(String rawUrl, {bool allowLanHttp = false}) async {
    final url = normalize(rawUrl);
    if (kSmokeBuild && url != normalize(kSmokeServerUrl)) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment ||
        (uri.scheme != 'https' && !(allowLanHttp && uri.scheme == 'http' && _localDebugHost(uri.host)))) {
      lastError = '请使用 HTTPS 地址，调试 HTTP 仅允许显式局域网或回环地址';
      notifyListeners();
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('single_server_only', true);
    await prefs.setString('baseUrl', url);
    await prefs.setString('server_url', url);
    _singleServerOnly = true;
    if (baseUrl != url) {
      _cookie = null;
      _clearRoomSession(clearIdentity: true);
    }
    baseUrl = url;
    return connectServer(url, allowFallback: false);
  }

  static bool _localDebugHost(String host) {
    if (host == 'localhost' || host == '::1') return true;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv6) return bytes[0] & 0xfe == 0xfc;
    return bytes[0] == 127 || bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }
  bool _localChatHistory = false;
  String? _resumeToken;
  String? _resumeServer;
  Future<void>? _restoringSession;
  Future<void>? _foregroundCheck;
  int _missedProbes = 0;
  bool _serverDisconnected = false;
  bool _sessionExpired = false;
  bool get serverDisconnected => _serverDisconnected;
  bool get sessionExpired => _sessionExpired;
  bool get _canResumeByToken => _resumeToken?.isNotEmpty == true &&
      _resumeToken == sessionToken && _resumeServer == baseUrl;
  bool get recoveringRoom => !_serverDisconnected && !_sessionExpired &&
      _canResumeByToken && me.isNotEmpty && _activeRoom.isEmpty &&
      (!connected || !identical(socket, _authenticatedRoomSocket) ||
          socket?.id != _authenticatedSocketId);
  int? _roomGeneration;
  int? get roomGeneration => _roomGeneration;
  int? get selectionVersion {
    final live = playback['selectionVersion'];
    final snapshot = roomState['selectionVersion'];
    if (live is int && live >= 0 && snapshot is int && snapshot >= 0) {
      return max(live, snapshot);
    }
    if (live is int && live >= 0) return live;
    return snapshot is int && snapshot >= 0 ? snapshot : null;
  }
  bool get roomEventEnvelope => _roomEventEnvelope;
  bool get roomEventEnvelopeEnabled => _roomEventEnvelope;
  bool get roomAccessEnabled => _roomEventEnvelope &&
      roomState['capabilities'] is Map && roomState['capabilities']['roomAccess'] == true;
  bool get sourceV2Enabled => _roomEventEnvelope &&
      roomState['capabilities'] is Map && roomState['capabilities']['sourceV2'] == true;

  String newOperationId() {
    final random = Random.secure();
    return List.generate(16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Map<String, dynamic>> mediaTicket(String fileId) async {
    final origin = Uri.tryParse(baseUrl);
    final local = const {'127.0.0.1', '::1', 'localhost'}.contains(origin?.host);
    if (!_roomEventEnvelope || _joining || _roomGeneration == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fileId) || origin == null ||
        origin.userInfo.isNotEmpty || origin.hasQuery || origin.hasFragment ||
        (origin.scheme != 'https' && !(origin.scheme == 'http' && local)) ||
        socket?.connected != true || !identical(socket, _authenticatedRoomSocket) ||
        socket?.id != _authenticatedSocketId || baseUrl != _authenticatedBaseUrl ||
        _activeRoom.isEmpty || sessionToken == null || sessionToken!.isEmpty) {
      return {'success': false, 'code': 'FORBIDDEN'};
    }
    final epoch = _roomEpoch, memberGeneration = _roomGeneration;
    final memberRoom = _activeRoom, currentBase = baseUrl, token = sessionToken;
    final currentSocket = socket, currentId = socket?.id;
    final client = Dio(BaseOptions(baseUrl: currentBase, followRedirects: false,
      validateStatus: (_) => true, connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10)));
    try {
      final response = await client.post('/api/media-ticket',
        data: {'roomId': memberRoom, 'generation': memberGeneration, 'fileId': fileId},
        options: Options(headers: {'Authorization': 'Bearer $token'}));
      if (epoch != _roomEpoch || currentBase != baseUrl || token != sessionToken ||
          !identical(socket, currentSocket) || socket?.id != currentId || socket?.connected != true) {
        return {'success': false, 'code': 'STALE_REQUEST'};
      }
      final data = _asMap(response.data);
      final url = data['url'] is String ? Uri.tryParse(data['url'] as String) : null;
      final expires = data['expiresAt'];
      final methods = data['methods'];
      if (response.statusCode != 200 || data['success'] != true ||
          data['mode'] != 'same-origin-ticket' || data['fileId'] != fileId ||
          data['roomId'] != memberRoom || data['generation'] is! int || data['generation'] != memberGeneration ||
          expires is! int || expires <= DateTime.now().millisecondsSinceEpoch ||
          expires > DateTime.now().millisecondsSinceEpoch + 120000 ||
          methods is! List || methods.length != 2 || !methods.contains('GET') || !methods.contains('HEAD') ||
          url == null || url.hasScheme || url.hasAuthority || url.hasFragment ||
          url.path != '/api/files/$fileId/download' || url.queryParametersAll.length != 1 ||
          url.queryParametersAll['media_ticket']?.length != 1 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(url.queryParameters['media_ticket'] ?? '')) {
        return {'success': false, 'code': 'INVALID_MEDIA_TICKET'};
      }
      return {'success': true, 'mode': 'same-origin-ticket', 'fileId': fileId,
        'roomId': memberRoom, 'generation': memberGeneration,
        'url': origin.resolveUri(url).toString(), 'expiresAt': expires, 'methods': ['GET', 'HEAD']};
    } catch (_) {
      return {'success': false, 'code': 'MEDIA_TICKET_FAILED'};
    } finally { client.close(force: true); }
  }

  /// Bind the form to the membership that opened it, including A → B → A.
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) tmdbKeyAccess() {
    final epoch = _roomEpoch;
    return (body) async {
      if (epoch != _roomEpoch || !isRoomOwner) {
        return {'success': false, 'code': 'STALE_REQUEST'};
      }
      return sourceV2Post('tmdb-key', body: body);
    };
  }

  /// Only the current authenticated server receives the session token.
  Future<Map<String, dynamic>> sourceV2Post(String action,
      {Map<String, dynamic> body = const {}}) async {
    final id = kSmokeBuild ? Log.nextId() : 0;
    final timer = kSmokeBuild ? (Stopwatch()..start()) : null;
    final op = body['action'] ?? body['op'];
    Log.event(Diag.request, id: id, action: action, op: op);
    Map<String, dynamic> finish(Map<String, dynamic> value,
        {int? status, Object? code, Object? error}) {
      Log.event(Diag.response, id: id, action: action, op: op, status: status,
          ms: timer?.elapsedMilliseconds, error: error,
          code: code ?? (value['success'] == true ? 'OK' : value['code'] ?? 'INVALID_RESPONSE'));
      return value;
    }

    final origin = Uri.tryParse(baseUrl);
    final loopback = const {'127.0.0.1', '::1', 'localhost'}.contains(origin?.host);
    if (socket?.connected != true || !identical(socket, _authenticatedRoomSocket) ||
        socket?.id != _authenticatedSocketId || baseUrl != _authenticatedBaseUrl ||
        _activeRoom.isEmpty || origin == null || origin.userInfo.isNotEmpty ||
        (origin.scheme != 'https' && !(origin.scheme == 'http' && loopback))) {
      return finish({'success': false, 'code': 'FORBIDDEN'});
    }
    if (!sourceV2Enabled || _joining || _roomGeneration == null ||
        const {'metadata','library','resolve-version','playlists','tmdb-key', 'kazumi-plus', 'room-drive', 'providers', 'configure', 'browse', 'catalog', 'content', 'import', 'probe', 'list', 'resolve'}.contains(action) == false) {
      return finish({'success': false, 'code': 'SOURCE_NOT_CONFIGURED'});
    }
    if ((action == 'configure' || action == 'tmdb-key') && !isRoomOwner) {
      return finish({'success': false, 'code': 'FORBIDDEN'});
    }
    const fields = {
      'metadata': {'op','work','slot'},
      'library': {'op','id','name','items','changes','add','remove','works','notices','work','after','query','genre','year','country','type','season','episodeId','enabled','notice','resourceId','revision','scope'},
      'playlists': {'op','id','title','works','revision'},
      'resolve-version': {'fileId','resourceId','selectionVersion','fallback','smart'},
      'tmdb-key': {'op', 'key', 'type', 'id', 'query'},
      'providers': <String>{},
      'kazumi-plus': {'query', 'series'},
      'room-drive': {'action', 'drive', 'flow', 'folder', 'page', 'name', 'scan', 'items', 'metadata', 'rule', 'ruleId', 'expectedVersion','enabled', 'candidate','query','season','episode','offset','work','after','priority','delayMs','resourceId','mode'},
      'configure': {'providerId', 'platform', 'credentials'},
      'content': {'providerId', 'contentId', 'title'},
      'import': {'entryIds'},
      'browse': {'entryId', 'page', 'perPage'},
      'catalog': {'providerId', 'query'},
      'probe': <String>{}, 'list': <String>{}, 'resolve': {'resourceId'},
    };
    if (body.keys.any((key) => !fields[action]!.contains(key))) {
      return finish({'success': false, 'code': 'FORBIDDEN'});
    }
    final token = sessionToken;
    if (token == null || token.isEmpty) return finish({'success': false, 'code': 'FORBIDDEN'});
    final epoch = _roomEpoch;
    final currentSocket = socket;
    final currentId = socket?.id;
    final currentBase = baseUrl;
    final selection = selectionVersion;
    final payload = {...body, 'roomId': _activeRoom, 'generation': _roomGeneration};
    bool current() => epoch == _roomEpoch && identical(socket, currentSocket) &&
        socket?.id == currentId && socket?.connected == true && token == sessionToken &&
        currentBase == baseUrl && (action != 'resolve' || selection == selectionVersion);
    final client = Dio(BaseOptions(baseUrl: currentBase,
      connectTimeout: Duration(seconds: action == 'resolve' ? 5 : 20),
      receiveTimeout: Duration(seconds: action=='metadata'||action=='resolve-version'?65:25),
      followRedirects: false, validateStatus: (_) => true));
    try {
      var attempts = 0;
      final result = await sendSourceRequest(action, current, () {
        if (++attempts > 1) Log.event(Diag.resolveRetry, id: id);
        return client.post('/api/source-v2/$action', data: payload,
            options: Options(headers: {'Authorization': 'Bearer $token'}));
      });
      if (!current()) {
        return finish({'success': false, 'code': 'STALE_REQUEST'}, status: result.statusCode);
      }
      if (action == 'tmdb-key' && !isRoomOwner) {
        return finish({'success': false, 'code': 'STALE_REQUEST'}, status: result.statusCode);
      }
      if (result.statusCode == 200) return finish(_asMap(result.data), status: result.statusCode);
      final code = _asMap(result.data)['code'];
      const allowed = {'FORBIDDEN', 'STALE_REQUEST', 'STALE_SOURCE', 'NOT_FOUND',
        'TMDB_ACCESS_DENIED','IMAGE_UNAVAILABLE','IMAGE_RETRY_LATER','IMAGE_BUSY','REVISION_CONFLICT','TITLE_EXISTS','PROBE_BUSY','STALE_SELECTION','TMDB_CREDENTIALS', 'TMDB_MISSING', 'TMDB_LIMITED', 'TMDB_BUSY', 'TMDB_INVALID', 'TMDB_NETWORK',
        'BUSY', 'DUPLICATE_NAME', 'INVALID_INPUT', 'QR_UNAVAILABLE', 'QUARK_DEVICE_LIMIT',
        'OPENLIST_SIGNING_NOT_CONFIGURED', 'OPENLIST_PLAYBACK_NOT_CONFIGURED',
        'OPENLIST_DIRECT_UNAVAILABLE', 'OPENLIST_DIRECT_UNVERIFIED', 'OPENLIST_MEDIA_UNSUPPORTED',
        'OPENLIST_SIGN_INVALID', 'OPENLIST_SIGN_EXPIRED',
        'CREDENTIAL_STORE_UNAVAILABLE', 'SOURCE_CREDENTIALS_REQUIRED', 'SOURCE_NOT_CONFIGURED', 'OPENLIST_NOT_CONFIGURED',
        'SOURCE_UPSTREAM_FAILED', 'DIRECT_PLAYBACK_UNAVAILABLE', 'LIMIT_REACHED'};
      return finish({'success': false, 'code': allowed.contains(code) ? code : 'SOURCE_UPSTREAM_FAILED'},
          status: result.statusCode, code: code);
    } catch (e) {
      return finish({'success': false, 'code': 'SOURCE_UPSTREAM_FAILED'},
          code: e is DioException ? e.type.name : null, error: e);
    } finally { client.close(force: true); }
  }

  Future<Map<String, dynamic>> proposeSelection(String candidateId,
      {required int selectionVersion, required String operationId}) =>
      _ack('selection-vote-start', {'candidateId': candidateId,
        'selectionVersion': selectionVersion, 'operationId': operationId});

  Future<Map<String, dynamic>> castSelectionVote(String voteId,
      {required int selectionVersion, required String operationId, required bool agree}) =>
      _ack('selection-vote-cast', {'voteId': voteId, 'selectionVersion': selectionVersion,
        'operationId': operationId, 'choice': agree ? 'agree' : 'reject'});

  Future<Map<String, dynamic>> startTemporaryRate(double rate, {required String operationId}) =>
      playbackCommand('rate-start', rate: rate, operationId: operationId);

  Future<Map<String, dynamic>> restoreTemporaryRate(String startOperationId,
      {required String operationId}) => playbackCommand('rate-end',
        operationId: operationId, startOperationId: startOperationId);
  bool _roomEventEnvelope = false;
  io.Socket? _authenticatedRoomSocket;
  String? _authenticatedSocketId;
  String? _authenticatedBaseUrl;

  /// Returns null when a room event belongs to a retired membership.
  /// Legacy peers retain their original payload shape until negotiation succeeds.
  dynamic decodeRoomEvent(io.Socket source, dynamic data) {
    if (!identical(source, socket) || !source.connected || _joining) return null;
    if (!_roomEventEnvelope) return data;
    if (!identical(source, _authenticatedRoomSocket) ||
        source.id != _authenticatedSocketId || _activeRoom.isEmpty ||
        data is! Map || data['roomId'] != _activeRoom ||
        data['generation'] is! int || data['generation'] != _roomGeneration ||
        !data.containsKey('payload')) {
      return null;
    }
    return data['payload'];
  }
  int _roomEpoch = 0;
  int get roomMembershipEpoch => _roomEpoch;
  int _transition = 0;
  bool _joining = false;
  String _account = '';
  String _activeHistoryKey = '';
  String _activeRoom = '';
  List<Map<String, dynamic>>? _loadingChat;
  final _historyMerges = <String, Future<void>>{};

  @visibleForTesting
  Future<void> get currentHistoryReady =>
      _historyMerges[_activeHistoryKey] ?? Future<void>.value();
  final _chatStore = LocalRoomChat(() async {
    try {
      return await const MethodChannel('top.syncwe.sw_app/device')
          .invokeMethod<String>('getChatNoBackupDir');
    } catch (_) { return null; }
  });

  String _roomId(Map<String, dynamic> room) =>
      (room['id'] ?? room['roomId'] ?? '').toString().toUpperCase();
  String _lastRoomKey(String account) =>
      'last_room_v2:${LocalRoomChat.identity(_normalize(baseUrl), account)}';

  void _clearRoomSession({bool clearIdentity = false}) {
    Log.event(Diag.roomClear, id: _roomEpoch);
    _roomEpoch++;
    history.removeWhere((row)=>row['libraryEpisode'] == true);
    _foregroundCheck = null;
    _missedProbes = 0;
    _activeRoom = '';
    _loadingChat = null;
    _activeHistoryKey = '';
    _roomGeneration = null;
    roomState = {};
    chat = [];
    danmaku = [];
    users = [];
    files = [];
    playback = {};
    remotePlayback = {};
    queue = [];
    queueMode = 'sequential';
    myPermissions = {};
    lastUndoablePlaybackChange = null;
    _lastLocalPlaybackCmdAt = null;
    skipSettings = {'enabled': false, 'introSeconds': 0, 'outroSeconds': 0};
    if (clearIdentity) {
      _serverDisconnected = false;
      _sessionExpired = false;
      _restoringSession = null;
      unawaited(_syncRoomProtection(false));
      adminSession.clear();
      _resumeToken = null;
      _resumeServer = null;
      _account = '';
      _localChatHistory = false;
      _roomEventEnvelope = false;
      _authenticatedRoomSocket = null;
      _authenticatedSocketId = null;
      _authenticatedBaseUrl = null;
      me = {};
      sessionToken = null;
      lastRoomId = '';
      couplePartner = '';
      couplePartnerProfile = {};
      coupleRoomId = '';
      coupleBindRequests = [];
      coupleStats = {};
      history = [];
    }
  }

  void _saveLocalChat() {
    if (_localChatHistory && _activeHistoryKey.isNotEmpty && _loadingChat == null) {
      unawaited(_chatStore.write(_activeHistoryKey, chat));
    }
  }

  void _acceptRoomAck(Map<String, dynamic> response, String? account) {
    _serverDisconnected = false;
    _sessionExpired = false;
    _missedProbes = 0;
    if (account != null) _account = account;
    if (account != null || response.containsKey('chatHistoryMode')) {
      _localChatHistory = response['chatHistoryMode'] == 'local';
    }
    final raw = response['roomState'] ?? response['room'];
    if (raw is! Map) return;
    final room = _asMap(raw);
    final id = _roomId(room);
    final generation = response['generation'] ?? room['generation'];
    final key = LocalRoomChat.identity(_normalize(baseUrl), _account, id);
    if (key != _activeHistoryKey || generation != _roomGeneration ||
        _loadingChat != null) {
      _clearRoomSession();
      _activeRoom = id;
      _activeHistoryKey = key;
      Log.event(Diag.roomReady, id: _roomEpoch);
      _roomGeneration = generation is int ? generation : null;
      if (_localChatHistory && id.isNotEmpty && _account.isNotEmpty) {
        final live = <Map<String, dynamic>>[];
        _loadingChat = live;
        // A rapid return to the same room must see its previous live buffer.
        // Other rooms and identities can still restore independently.
        final previous = _historyMerges[key];
        Future<void> restore() async {
          if (previous != null) await previous;
          final history = await _chatStore.read(key);
          final liveIds = live.map(_chatMessageId).where((s) => s.isNotEmpty).toSet();
          final merged = [...history.where((m) => !liveIds.contains(_chatMessageId(m))), ...live];
          // Persist the captured membership's messages even if another room is now active.
          unawaited(_chatStore.write(key, merged));
          if (key != _activeHistoryKey || !identical(_loadingChat, live)) return;
          _loadingChat = null;
          chat = merged;
          notifyListeners();
        }
        final merge = restore();
        _historyMerges[key] = merge;
        unawaited(merge.whenComplete(() {
          if (identical(_historyMerges[key], merge)) _historyMerges.remove(key);
        }));
      }
    }
    roomState = room;
    if (response.containsKey('roomEventEnvelope')) {
      _roomEventEnvelope = response['roomEventEnvelope'] == 1;
    } else if (!identical(socket, _authenticatedRoomSocket) ||
        socket?.id != _authenticatedSocketId || baseUrl != _authenticatedBaseUrl) {
      _roomEventEnvelope = false;
    }
    _authenticatedRoomSocket = socket;
    _authenticatedSocketId = socket?.id;
    _authenticatedBaseUrl = baseUrl;
    unawaited(_syncRoomProtection(backgroundConnectionProtection));
    _pullFromRoomState();
    _syncMyPermissionsFromUsers();
    if (response['permissions'] is Map) {
      myPermissions = _asMap(response['permissions']);
    }
    unawaited(_rememberLastRoom());
  }

  bool _acceptRoomEvent(io.Socket source, dynamic data, {bool global = false}) {
    if (!identical(source, socket) || !source.connected) return false;
    if (global) return true;
    if (_joining) return false; // room-state may arrive before the ACK.
    if (!_localChatHistory) return true;
    if (_activeRoom.isEmpty) return false;
    if (data is Map && data['roomId'] != null &&
        data['roomId'].toString().toUpperCase() != _activeRoom) {
      return false;
    }
    return true;
  }

  dynamic _roomPayload(String event, dynamic payload) {
    if (_roomEventEnvelope && _roomGeneration != null &&
        const {'room-switch', 'room-create'}.contains(event)) {
      return {
        if (payload is Map) ...Map<String, dynamic>.from(payload),
        if (event == 'room-create') 'roomId': _activeRoom,
        'generation': _roomGeneration,
      };
    }
    if (_roomGeneration == null || const {
      'user-login', 'guest-login', 'room-switch', 'room-create',
      'session-resume', 'admin-action', 'login-limit-clear-request',
    }.contains(event)) {
      return payload;
    }
    return {
      if (payload is Map) ...Map<String, dynamic>.from(payload)
      else if (event == 'toggle-lights') 'on': payload,
      'roomId': _activeRoom,
      'generation': _roomGeneration,
    };
  }

  void _emitRoom(String event, Map<String, dynamic> payload) {
    final s = socket;
    if (s == null || !s.connected || _joining) return;
    s.emit(event, _roomPayload(event, payload));
  }

  void reportPlaybackDuration(String fileId, int revision, int selected, double duration) {
    if (!localChatHistory || !connected || isLivePlayback ||
        myPermissions['control'] != true || playback['fileId'] != fileId ||
        playback['revision'] != revision || selectionVersion != selected ||
        !duration.isFinite || duration <= 0 || duration > 2592000) return;
    _emitRoom('playback-progress', {
      'fileId': fileId,
      'revision': revision,
      'selectionVersion': selected,
      'duration': duration,
    });
  }

  int _connectGen = 0;
  String? _connectingUrl;
  Future<bool>? _connecting;

  String _baseUrl = '';
  String get baseUrl => _baseUrl;
  set baseUrl(String value) {
    if (value == _baseUrl) return;
    _baseUrl = value;
    _siteEpoch++;
    siteNotice = '';
    maintenance = false;
    notifyListeners();
  }
  String? _cookie;
  Dio? dio;
  io.Socket? socket;

  /// 每次 `_openSocket()` 重建连接时递增，供 `VoiceService` 准确识别新连接并重绑事件。
  int socketGeneration = 0;

  /// 服务端会话令牌：user-login 的 ack 里返回，HTTP 接口用
  /// `Authorization: Bearer <token>` 认证（requireSession 优先读它）
  String? sessionToken;

  bool get connected => socket?.connected ?? false;
  bool get hasServer => baseUrl.isNotEmpty;

  String serverName = '';
  Map<String, dynamic> me = {};
  Map<String, dynamic> roomState = {};
  Map<String, dynamic> playback = {};
  List<Map<String, dynamic>> users = [];
  List<Map<String, dynamic>> files = [];
  List<Map<String, dynamic>> chat = [];
  List<Map<String, dynamic>> onlineRooms = [];
  List<String> recents = [];

  /// 播放队列（fileId 列表）与播放模式
  List<String> queue = [];
  String queueMode = 'sequential';

  /// 最近一次 GET /api/files 的结果摘要，显示在片库页便于排查
  String filesDebug = '';

  /// 最近一次取直链失败的原因（OpenList 返回的 message 原文）
  String quarkLastError = '';

  /// 上次所在的房间（登录后自动切回去，避免每次都落进新的临时房间）
  String lastRoomId = '';

  String? lastError;
  bool busy = false;
  String status = '';

  /// 最近一次登录失败的机器码（如 LOGIN_RATE_LIMITED）与建议等待秒数
  String lastLoginCode = '';
  int lastRetryAfterSeconds = 0;

  /// 待管理员处理的「解除登录限制」申请（管理员视角）
  List<Map<String, dynamic>> loginLimitRequests = [];

  /// 最近一次收到的解除申请审批结果
  Map<String, dynamic> lastLimitResolved = {};

  /// 当前账号在当前房间的最新权限（登录 / users-list / permissions-changed 同步）
  Map<String, dynamic> myPermissions = {};
  String lastPermissionNotice = '';
  int permissionNoticeSeq = 0;

  /// 播放清晰度：original 原画 / smooth 流畅（480p 兼容版）/ auto 自动
  String playbackQuality = 'auto';

  // ---- 夸克片库 / OpenList 连接（独立于 SyncWatch 会话） ----

  /// OpenList 基地址（https，如 https://dav.xxx.fnos.net），不含结尾斜杠
  String quarkBase = '';
  /// OpenList 登录账号
  String quarkUser = '';
  /// OpenList 登录密码（单独持久化，不复用 SyncWatch 密码）
  String quarkPass = '';
  /// 最近连接成功的 OpenList 地址（去重，最新的在前，最多 5 个）
  List<String> quarkHistory = [];
  /// OpenList 已登录的 token（JWT，bearer）
  String? quarkToken;
  /// 独立的 Dio，只连 OpenList（不带 SyncWatch cookie/session）
  Dio? quarkDio;
  /// 当前浏览的夸克路径（/dav 树）
  String quarkPath = '/';
  /// 启动目录：登录后直接定位到这个 OpenList 路径（省去一层层点进）
  String quarkStartPath = '';
  /// 夸克连不上的原因（界面展示）
  String quarkError = '';
  /// 是否已连上 OpenList（要求 token 与网络会话都真实建立）
  bool get quarkConnected =>
      quarkToken != null &&
      quarkToken!.isNotEmpty &&
      quarkDio != null;

  // ---- 弹幕偏好（本地持久化） ----
  double danmakuFontSize = 14;
  double danmakuOpacity = 1.0;
  double danmakuSpeed = 1.0;
  bool danmakuBottomArea = true;
  bool danmakuReplayArchive = true;

  // ---- 字幕样式偏好（本地持久化） ----
  double subFontSize = 32.0;
  double subBottomPadding = 24.0;
  int subColorArgb = 0xFFFFFFFF;
  double subBgOpacity = 0.45;

  /// 跳过片头片尾配置（与服务端 roomState.skipSettings 同步）
  Map<String, dynamic> skipSettings = {
    'enabled': false,
    'introSeconds': 0,
    'outroSeconds': 0,
  };
  bool get skipEnabled => skipSettings['enabled'] == true;
  int get skipIntroSeconds =>
      (num.tryParse('${skipSettings['introSeconds'] ?? 0}') ?? 0)
          .round()
          .clamp(0, 3600);
  int get skipOutroSeconds =>
      (num.tryParse('${skipSettings['outroSeconds'] ?? 0}') ?? 0)
          .round()
          .clamp(0, 3600);

  /// 当前影片最近一次可撤回的播放改动（来自服务端 playback-change 广播）
  Map<String, dynamic>? lastUndoablePlaybackChange;
  DateTime? _lastLocalPlaybackCmdAt;

  /// 收到的弹幕（type=danmaku），房间页据此飘屏
  List<Map<String, dynamic>> danmaku = [];

  // ---- 新增：夜间模式 / 弹窗通知 / 自定义表情 / 弹幕颜色 / 标记点 ----

  /// 夜间模式（全局深色 + 降蓝光）
  bool nightMode = false;

  /// 配色风格（prism_ui HCT：vivid / tinted / soft / monochrome，默认 vivid）
  prism.ColorStyle colorStyle = prism.ColorStyle.vivid;

  /// 深色纯黑模式（OLED 纯黑，默认关）
  bool pureBlack = false;

  /// 液态玻璃档位（none / standard / ultra，默认 standard）
  AppLiquidGlassMode liquidGlassMode = AppLiquidGlassMode.standard;

  /// 新消息/新弹幕弹窗通知开关
  bool notifyPopups = true;

  bool backgroundConnectionProtection = true;
  bool _persistentRoomConnection = false;
  bool get persistentRoomConnection =>
      kSmokeBuild && backgroundConnectionProtection && _persistentRoomConnection;
  static const _persistentRoomKey = 'smoke_persistent_room_connection';
  static const _deviceChannel = MethodChannel('top.syncwe.sw_app/device');
  // Keep the original boolean protocol for short protection and disarming.
  Object _protectionMode = false;

  Future<void> _syncRoomProtection(bool enabled) async {
    final Object mode = enabled && persistentRoomConnection ? 'persistent' : enabled;
    if (defaultTargetPlatform != TargetPlatform.android || _protectionMode == mode) return;
    _protectionMode = mode;
    try {
      await _deviceChannel.invokeMethod<void>('setRoomProtection', mode);
    } on MissingPluginException {
      if (_protectionMode == mode) _protectionMode = false;
      // Older Android hosts still recover the socket on resume.
    } on PlatformException {
      if (_protectionMode == mode) _protectionMode = false;
      Log.i('resume', '系统未启用后台连接保护');
    }
  }

  void setPersistentRoomConnection(bool enabled) {
    if (!kSmokeBuild || !backgroundConnectionProtection ||
        defaultTargetPlatform != TargetPlatform.android ||
        _persistentRoomConnection == enabled) {
      return;
    }
    _persistentRoomConnection = enabled;
    _prefs?.setBool(_persistentRoomKey, enabled);
    unawaited(_syncRoomProtection(connected && _activeRoom.isNotEmpty));
    if (enabled) unawaited(_requestRoomNotifications());
    notifyListeners();
  }

  Future<void> _requestRoomNotifications() async {
    try {
      await _deviceChannel.invokeMethod<void>('requestRoomNotifications');
    } on MissingPluginException {
      return;
    } on PlatformException {
      Log.i('resume', '无法请求房间连接通知权限');
    }
  }

  void setBackgroundConnectionProtection(bool enabled) {
    backgroundConnectionProtection = enabled;
    _prefs?.setBool('background_connection_protection', enabled);
    if (!enabled && kSmokeBuild) {
      _persistentRoomConnection = false;
      _prefs?.remove(_persistentRoomKey);
    }
    unawaited(_syncRoomProtection(enabled && connected && _activeRoom.isNotEmpty));
    notifyListeners();
  }

  /// 后台继续播放（息屏/切后台时保活播放，默认开启）
  bool backgroundPlay = true;

  /// 听视频后台音频（切后台/息屏时自动关闭视频解码、仅播音频，回前台自动恢复画面）
  bool backgroundAudioOnly = false;

  /// 退出前台自动进入小窗画中画（仅听声音或听视频后台音频模式下不弹出视频小窗）
  bool autoPip = true;

  /// 自定义表情集（聊天反应栏，可配置，默认 8 个）
  /// 自定义反应栏。注意不要用 ❤️（U+2764）：subfont.ttf 自带该码位的
  /// 单色字形，会按文字色绘制，在深色底上看不见。用 astral 平面的 💖。
  List<String> customReactions = ['💖', '😂', '👍', '😮', '😢', '😡', '🎉', '🔥'];

  /// 弹幕高亮只看 TA 的（本地）＋显示来源用户名
  bool danmakuHighlightOnly = false;
  String? danmakuHighlightUser;
  bool danmakuShowSender = false;

  /// 播放标记点（本地持久化）：{ time, label, fileId }
  List<Map<String, dynamic>> markers = [];

  void setNightMode(bool v) {
    if (nightMode == v) return;
    nightMode = v;
    _prefs?.setBool('night_mode', v);
    // 同步到主题层：P.scheme 靠这个标志决定用 light 还是 dark ColorScheme，
    // 只改 session 里的值不会让配色变。
    AppThemeColor.nightMode = v;
    AppThemeColor.nightRevision.value = AppThemeColor.nightRevision.value + 1;
    notifyListeners();
  }

  /// 切换配色风格并持久化
  Future<void> setColorStyle(prism.ColorStyle style) async {
    if (colorStyle == style && AppThemeColor.colorStyle == style) return;
    colorStyle = style;
    AppThemeColor.setColorStyle(style);
    await _prefs?.setString('color_style', style.name);
    Log.i('theme', 'color_style → ${style.name}');
    notifyListeners();
  }

  /// 切换深色纯黑模式并持久化
  Future<void> setPureBlack(bool v) async {
    if (pureBlack == v && AppThemeColor.pureBlack == v) return;
    pureBlack = v;
    AppThemeColor.setPureBlack(v);
    await _prefs?.setBool('pure_black', v);
    Log.i('theme', 'pure_black → $v');
    notifyListeners();
  }

  /// 切换液态玻璃档位并持久化
  Future<void> setLiquidGlassMode(AppLiquidGlassMode mode) async {
    if (liquidGlassMode == mode && AppThemeColor.liquidGlassMode == mode) return;
    liquidGlassMode = mode;
    AppThemeColor.setLiquidGlassMode(mode);
    await _prefs?.setString('liquid_glass_mode', mode.name);
    Log.i('theme', 'liquid_glass_mode → ${mode.name}');
    notifyListeners();
  }

  void setNotifyPopups(bool v) {
    if (notifyPopups == v) return;
    notifyPopups = v;
    _prefs?.setBool('notify_popups', v);
    notifyListeners();
  }

  void setBackgroundPlay(bool v) {
    if (backgroundPlay == v) return;
    backgroundPlay = v;
    _prefs?.setBool('bg_play', v);
    notifyListeners();
  }

  void setBackgroundAudioOnly(bool v) {
    if (backgroundAudioOnly == v) return;
    backgroundAudioOnly = v;
    _prefs?.setBool('bg_audio_only', v);
    notifyListeners();
  }

  void setAutoPip(bool v) {
    if (autoPip == v) return;
    autoPip = v;
    _prefs?.setBool('auto_pip', v);
    notifyListeners();
  }

  void setCustomReactions(List<String> list) {
    final clean = list.where((e) => e.trim().isNotEmpty).toList();
    if (clean.isEmpty) return;
    customReactions = clean.take(12).toList();
    _prefs?.setStringList('custom_reactions', customReactions);
    notifyListeners();
  }

  void setDanmakuHighlight({bool? only, String? user, bool? showSender}) {
    if (only != null) danmakuHighlightOnly = only;
    if (user != null) danmakuHighlightUser = user.isEmpty ? null : user;
    if (showSender != null) danmakuShowSender = showSender;
    _prefs?.setBool('danmaku_hl_only', danmakuHighlightOnly);
    _prefs?.setString('danmaku_hl_user', danmakuHighlightUser ?? '');
    _prefs?.setBool('danmaku_show_sender', danmakuShowSender);
    notifyListeners();
  }

  bool get lightsOn => roomState['lightsOn'] != false;

  void addMarker(double time, {String? label, String? fileId}) {
    final f = (fileId != null && fileId.trim().isNotEmpty)
        ? fileId.trim()
        : (playback['fileId'] ?? '').toString();
    markers.add({
      'time': time.roundToDouble(),
      'label': (label ?? '').trim(),
      'fileId': f,
      'at': DateTime.now().toIso8601String(),
    });
    if (markers.length > 100) markers.removeAt(0);
    _prefs?.setString('play_markers', jsonEncode(markers));
    notifyListeners();
  }

  void removeMarker(Map<String, dynamic> target) {
    final at = (target['at'] ?? '').toString();
    final fid = (target['fileId'] ?? '').toString();
    final time = (target['time'] as num?)?.toDouble() ?? -1;
    markers.removeWhere((m) {
      if (at.isNotEmpty && (m['at'] ?? '').toString() == at) return true;
      return at.isEmpty &&
          (m['fileId'] ?? '').toString() == fid &&
          ((m['time'] as num?)?.toDouble() ?? -2) == time;
    });
    _prefs?.setString('play_markers', jsonEncode(markers));
    notifyListeners();
  }

  void clearMarkersForFile(String fileId) {
    markers.removeWhere((m) => (m['fileId'] ?? '').toString() == fileId);
    _prefs?.setString('play_markers', jsonEncode(markers));
    notifyListeners();
  }

  void clearMarkers() {
    markers.clear();
    _prefs?.remove('play_markers');
    notifyListeners();
  }

  Future<void> setDanmakuPrefs({
    double? fontSize,
    double? opacity,
    double? speed,
    bool? bottomArea,
  }) async {
    if (fontSize != null) danmakuFontSize = fontSize.clamp(10, 22).toDouble();
    if (opacity != null) danmakuOpacity = opacity.clamp(0.3, 1.0).toDouble();
    if (speed != null) danmakuSpeed = speed.clamp(0.5, 3.0).toDouble();
    if (bottomArea != null) danmakuBottomArea = bottomArea;
    await _prefs?.setDouble('danmaku_font_size', danmakuFontSize);
    await _prefs?.setDouble('danmaku_opacity', danmakuOpacity);
    await _prefs?.setDouble('danmaku_speed', danmakuSpeed);
    await _prefs?.setBool('danmaku_bottom_area', danmakuBottomArea);
    notifyListeners();
  }

  Future<void> setDanmakuReplayArchive(bool v) async {
    danmakuReplayArchive = v;
    await _prefs?.setBool('danmaku_replay_archive', v);
    notifyListeners();
  }

  Future<void> setSubtitlePrefs({
    double? fontSize,
    double? bottomPadding,
    int? colorArgb,
    double? bgOpacity,
  }) async {
    if (fontSize != null) subFontSize = fontSize.clamp(18.0, 52.0).toDouble();
    if (bottomPadding != null) {
      subBottomPadding = bottomPadding.clamp(8.0, 96.0).toDouble();
    }
    if (colorArgb != null) subColorArgb = colorArgb;
    if (bgOpacity != null) subBgOpacity = bgOpacity.clamp(0.0, 0.85).toDouble();
    await _prefs?.setDouble('sub_font_size', subFontSize);
    await _prefs?.setDouble('sub_bottom_padding', subBottomPadding);
    await _prefs?.setInt('sub_color_argb', subColorArgb);
    await _prefs?.setDouble('sub_bg_opacity', subBgOpacity);
    notifyListeners();
  }

  Future<void> resetSubtitlePrefs() => setSubtitlePrefs(
        fontSize: 32.0,
        bottomPadding: 24.0,
        colorArgb: 0xFFFFFFFF,
        bgOpacity: 0.45,
      );

  /// 记住账号：登录成功后把账号密码留在本机（Android 应用私有目录）
  SharedPreferences? _prefs;
  String savedUsername = '';
  String savedPassword = '';
  bool rememberAccount = true;

  /// 客户端稳定设备标识与名称（避免每次重连都被服务端记为一条新「浏览器设备」）
  String clientDeviceId = '';
  String clientDeviceName = '';
  String clientPlatform = 'Android';
  String _nativeDeviceName = '';

  String get effectiveDeviceName {
    final custom = clientDeviceName.trim();
    if (custom.isNotEmpty) return custom;
    if (_nativeDeviceName.isNotEmpty) return _nativeDeviceName;
    return 'Android 客户端';
  }

  Map<String, dynamic> get _deviceLoginPayload => {
        'deviceId': clientDeviceId,
        'deviceName': effectiveDeviceName,
        'platform': clientPlatform,
        'browser': '星辰 App',
        'client': 'SyncWatchApp',
        'device': 'android-flutter',
      };

  int get deviceCount =>
      (me['devices'] is List) ? (me['devices'] as List).length : 0;

  Future<void> _loadNativeDeviceInfo() async {
    try {
      const ch = MethodChannel('top.syncwe.sw_app/device');
      final info = await ch.invokeMapMethod<String, dynamic>('getInfo');
      if (info == null) return;
      final brand = (info['brand'] ?? '').toString().trim();
      final model = (info['model'] ?? '').toString().trim();
      final rel = (info['release'] ?? '').toString().trim();
      if (rel.isNotEmpty) clientPlatform = 'Android $rel';
      if (model.isNotEmpty) {
        if (brand.isNotEmpty &&
            !model.toLowerCase().startsWith(brand.toLowerCase())) {
          final capBrand =
              brand[0].toUpperCase() + (brand.length > 1 ? brand.substring(1) : '');
          _nativeDeviceName = '$capBrand $model';
        } else {
          _nativeDeviceName = model;
        }
      } else if (brand.isNotEmpty) {
        _nativeDeviceName = brand;
      }
    } catch (_) {}
  }

  Future<void> setCustomDeviceName(String name) async {
    final trimmed = name.trim();
    clientDeviceName = trimmed;
    if (trimmed.isEmpty) {
      await _prefs?.remove('client_device_name');
    } else {
      await _prefs?.setString('client_device_name', trimmed);
    }
    notifyListeners();
    if (connected && (kRemoteSmoke ? me.isNotEmpty :
        savedUsername.isNotEmpty && savedPassword.isNotEmpty)) {
      await refreshPartnerPresence();
      await refreshProfile();
    }
  }

  Future<Map<String, dynamic>> refreshProfile() async {
    final resp = await _ack('account-action', {'action': 'get-profile'});
    if (resp['success'] == true && resp['profile'] is Map) {
      final p = _asMap(resp['profile']);
      me = {...me, ...p};
      if (p['coupleStats'] is Map) {
        coupleStats = _asMap(p['coupleStats']);
      }
      _applyCoupleFields(p);
      notifyListeners();
    }
    return resp;
  }

  Map<String, dynamic> _asMap(dynamic d) {
    if (d is Map) return d.map((k, v) => MapEntry(k.toString(), v));
    if (d is String && d.isNotEmpty) {
      try {
        final v = jsonDecode(d);
        if (v is Map) return v.map((k, v2) => MapEntry(k.toString(), v2));
      } catch (_) {}
    }
    return {};
  }

  List<Map<String, dynamic>> _asList(dynamic d) {
    final out = <Map<String, dynamic>>[];
    if (d is List) {
      for (final e in d) {
        final m = _asMap(e);
        if (m.isNotEmpty) out.add(m);
      }
    } else {
      final m = _asMap(d);
      if (m['items'] is List) return _asList(m['items']);
      if (m['list'] is List) return _asList(m['list']);
    }
    return out;
  }

  /// 消息唯一 id。服务端 createMessage 每条都带 crypto.randomUUID()，
  /// 所以 id 是判重的唯一可靠依据；文本相同不代表同一条消息
  /// （连点两次同一个表情就是两条）。
  String _chatMessageId(Map<String, dynamic> m) =>
      (m['id'] ?? m['messageId'] ?? m['msgId'] ?? '').toString();

  /// 判断一条 chat-message 是否是「系统进出房提示」。
  ///
  /// 服务端在用户进入/离开房间时会广播 chat-message，内容形如
  /// 「Xin 进入了房间」「某某 离开了房间」。这类消息在聊天栏里
  /// 既不是对话也不可回复，堆起来会把真正的聊天顶走，所以直接丢弃。
  ///
  /// 判定依据（任一命中即算系统消息）：
  ///   ① 消息类型字段标记为 system / announcement / notice / join / leave
  ///   ② 发送者是 system / server / bot
  ///   ③ 文本命中进出房模板（兜底：老服务端不带 type 字段）
  ///
  /// 注意只挡「进出房」这一类，用户发的正常文字一律保留。
  static bool _isSystemChatMessage(Map<String, dynamic> m) {
    final kind = (m['type'] ?? m['kind'] ?? m['channel'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    if (kind == 'system' ||
        kind == 'announcement' ||
        kind == 'notice' ||
        kind == 'join' ||
        kind == 'leave' ||
        kind == 'presence') {
      return true;
    }
    final from = (m['from'] ?? m['username'] ?? m['sender'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    if (from == 'system' || from == 'server' || from == 'bot') return true;

    // 文本兜底：进出房模板
    final text = (m['text'] ?? m['content'] ?? '').toString();
    if (text.isEmpty) return false;
    return RegExp(
      r'(进入了?房间|加入了?房间|离开了?房间|退出了?房间|'
      r'上线了?|下线了?|已?进入|已?离开)',
    ).hasMatch(text);
  }

  Future<void> loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    _prefs = p;
    recents = p.getStringList('recents') ?? [];
    baseUrl = p.getString('server_url') ?? p.getString('baseUrl') ?? '';
    _singleServerOnly = p.getBool('single_server_only') ?? false;
    savedUsername = p.getString('login_user') ?? '';
    savedPassword = p.getString('login_pass') ?? '';
    rememberAccount = p.getBool('remember_account') ?? true;
    sessionToken = p.getString('session_token');
    lastRoomId = p.getString(_lastRoomKey(savedUsername)) ?? '';
    clientDeviceId = p.getString('client_device_id') ?? '';
    if (clientDeviceId.isEmpty) {
      clientDeviceId =
          'android-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-${Random().nextInt(0x7fffffff).toRadixString(36)}';
      await p.setString('client_device_id', clientDeviceId);
    }
    clientDeviceName = p.getString('client_device_name') ?? '';
    unawaited(_loadNativeDeviceInfo());
    // 夸克片库 / OpenList
    quarkBase = p.getString('quark_base') ?? '';
    quarkUser = p.getString('quark_user') ?? '';
    quarkPass = p.getString('quark_pass') ?? '';
    quarkToken = p.getString('quark_token');
    quarkMountRoot = p.getString('quark_mount_root') ?? '';
    quarkMediaPrefix = p.getString('quark_media_prefix') ?? '';
    quarkStartPath = p.getString('quark_start_path') ?? '';
    // 旧版本可能存下夸克网页地址当路径（/https://pan.quark.cn/list#/…），
    // 这种值不能用，直接丢弃
    final savedQp = p.getString('quark_path') ?? '/';
    quarkPath = _isOpenListPath(savedQp) ? savedQp : '/';
    final qh = p.getStringList('quark_history') ?? [];
    quarkHistory = qh.where((e) => e.trim().isNotEmpty).toList();
    // 清晰度已废弃：旧版本存下的 1080p/720p/360p 会让媒体 URL 带上
    // 夸克无权访问的 sp 参数（403），这里直接丢弃并清掉，恒为 auto。
    if (p.getString('playback_quality') != null) {
      await p.remove('playback_quality');
    }
    playbackQuality = 'auto';
    // 画面尺寸模式（适应/拉伸/铺满/16:9/4:3）
    videoScaleMode = VideoScaleMode.fromKey(p.getString('video_scale_mode'));
    // 弹幕偏好
    danmakuFontSize = (p.getDouble('danmaku_font_size') ?? 14).clamp(10, 22);
    danmakuOpacity = (p.getDouble('danmaku_opacity') ?? 1.0).clamp(0.3, 1.0);
    danmakuSpeed = (p.getDouble('danmaku_speed') ?? 1.0).clamp(0.5, 3.0);
    danmakuBottomArea = p.getBool('danmaku_bottom_area') ?? true;
    danmakuReplayArchive = p.getBool('danmaku_replay_archive') ?? true;
    // 字幕样式偏好
    subFontSize = (p.getDouble('sub_font_size') ?? 32.0).clamp(18.0, 52.0);
    subBottomPadding =
        (p.getDouble('sub_bottom_padding') ?? 24.0).clamp(8.0, 96.0);
    subColorArgb = p.getInt('sub_color_argb') ?? 0xFFFFFFFF;
    subBgOpacity = (p.getDouble('sub_bg_opacity') ?? 0.45).clamp(0.0, 0.85);
    // 主题色（8 色 iOS 种子色，一次性兼容迁移旧 10 色 theme_index）
    final paletteMigrated = p.getBool('theme_palette_v2') ?? false;
    final themeIdx = p.getInt('theme_index');
    if (themeIdx != null) {
      final resolved = AppThemeColor.selectLegacyOrIndex(
        themeIdx,
        migrated: paletteMigrated,
      );
      if (!paletteMigrated) {
        await p.setInt('theme_index', resolved);
        await p.setBool('theme_palette_v2', true);
      }
    } else if (!paletteMigrated) {
      AppThemeColor.select(AppThemeColor.defaultIndex);
      await p.setBool('theme_palette_v2', true);
    }
    // 配色风格 / 纯黑模式 / 液态玻璃档位
    colorStyle = AppThemeColor.parseColorStyle(p.getString('color_style'));
    AppThemeColor.setColorStyle(colorStyle);
    pureBlack = p.getBool('pure_black') ?? false;
    AppThemeColor.setPureBlack(pureBlack);
    liquidGlassMode = AppLiquidGlassMode.fromName(
      p.getString('liquid_glass_mode'),
    );
    AppThemeColor.setLiquidGlassMode(liquidGlassMode);
    // 新增偏好：夜间模式 / 弹窗通知 / 自定义表情 / 弹幕高亮 / 标记点
    nightMode = p.getBool('night_mode') ?? true;
    // 启动时也要同步到主题层，否则冷启动会是浅色、进设置再开关一次才变深色
    AppThemeColor.nightMode = nightMode;
    notifyPopups = p.getBool('notify_popups') ?? true;
    backgroundConnectionProtection = p.getBool('background_connection_protection') ?? true;
    _persistentRoomConnection = kSmokeBuild && backgroundConnectionProtection &&
        (p.getBool(_persistentRoomKey) ?? false);
    backgroundPlay = p.getBool('bg_play') ?? true;
    backgroundAudioOnly = p.getBool('bg_audio_only') ?? false;
    autoPip = p.getBool('auto_pip') ?? true;
    // TMDB API Key（片库刮削）
    final tk = p.getString('tmdb_api_key') ?? '';
    if (tk.trim().isNotEmpty) Scraper.tmdbApiKey = tk.trim();
    final cr = p.getStringList('custom_reactions');
    if (cr != null && cr.where((e) => e.trim().isNotEmpty).length >= 3) {
      customReactions = cr.take(12).toList();
    }
    danmakuHighlightOnly = p.getBool('danmaku_hl_only') ?? false;
    danmakuHighlightUser = p.getString('danmaku_hl_user');
    if (danmakuHighlightUser?.isEmpty ?? true) danmakuHighlightUser = null;
    danmakuShowSender = p.getBool('danmaku_show_sender') ?? false;
    try {
      final mk = p.getString('play_markers');
      if (mk != null && mk.isNotEmpty) {
        final dec = jsonDecode(mk);
        if (dec is List) {
          markers = dec
              .whereType<Map>()
              .map((e) => e.map((k, v) => MapEntry('$k', v)))
              .toList();
        }
      }
    } catch (_) {}
    try {
      final raw = p.getString('file_names');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          fileNameCache = decoded.map((k, v) => MapEntry('$k', '$v'));
        }
      }
    } catch (_) {}
    _resetSmokeIdentity();
    notifyListeners();
  }

  void _resetSmokeIdentity() {
    if (!kSmokeBuild) return;
    _singleServerOnly = true;
    // 只恢复本次远程小测明确选过的地址。通用登录信息没有来源标记。
    final trusted = kRemoteSmoke && baseUrl == kSmokeServerUrl &&
        _prefs?.getString('baseUrl') == kSmokeServerUrl &&
        _prefs?.getString('server_url') == kSmokeServerUrl;
    baseUrl = trusted ? kSmokeServerUrl : '';
    recents = [];
    _cookie = null;
    savedUsername = '';
    savedPassword = '';
    quarkBase = ''; quarkUser = ''; quarkPass = ''; quarkToken = null;
    _clearRoomSession(clearIdentity: true);
  }

  static const _remoteSessionKey = 'smoke_resume_v1:$kSmokeServerUrl';

  String? get _rememberedToken => kRemoteSmoke && rememberAccount &&
      baseUrl == kSmokeServerUrl ? _prefs?.getString(_remoteSessionKey) : null;

  bool get hasRememberedSession => _rememberedToken?.isNotEmpty == true;

  Future<void> _saveRemoteSession() async {
    final prefs = _prefs;
    if (!kRemoteSmoke || prefs == null || baseUrl != kSmokeServerUrl) return;
    final token = sessionToken;
    if (rememberAccount && token != null && token.isNotEmpty &&
        token == _resumeToken && _resumeServer == baseUrl) {
      await prefs.setString(_remoteSessionKey, token);
    } else {
      await prefs.remove(_remoteSessionKey);
    }
  }

  // 首次连接完成后才发送令牌，不给探测请求附加旧身份。
  Future<bool> resumeRememberedSession() async {
    final token = _rememberedToken;
    if (token == null || token.isEmpty || !connected || _joining) return false;
    return _resumeByToken(token, cold: true);
  }

  Future<void> saveCredentials(String username, String password) async {
    if (!rememberAccount) {
      await clearCredentials();
      return;
    }
    savedUsername = username;
    if (kRemoteSmoke) {
      savedPassword = '';
      // 开关也会调用此方法。只有登录成功后才能写入可恢复的会话。
      return;
    }
    savedPassword = password;
    await _prefs?.setString('login_user', username);
    await _prefs?.setString('login_pass', password);
  }

  Future<void> clearCredentials() async {
    savedUsername = '';
    savedPassword = '';
    if (kRemoteSmoke) await _prefs?.remove(_remoteSessionKey);
    await _prefs?.remove('login_user');
    await _prefs?.remove('login_pass');
  }

  Future<void> setRememberAccount(bool value) async {
    rememberAccount = value;
    await _prefs?.setBool('remember_account', value);
    if (!value) await clearCredentials();
    notifyListeners();
  }

  Future<void> rememberServer(String url, {String? primary, int? generation}) async {
    final p = await SharedPreferences.getInstance();
    if (generation != null && generation != _connectGen) return;
    final preferred = primary ?? url;
    final list = {preferred, url, ...recents.map(normalize)}.take(6).toList();
    recents = list;
    baseUrl = url;
    await Future.wait([
      p.setStringList('recents', list),
      p.setString('server_url', preferred),
      p.setString('baseUrl', preferred),
    ]);
    notifyListeners();
  }

  String normalize(String input) => _normalize(input);

  /// 建立 HTTP 会话（拿 connect.sid）并连上 socket.io
  Future<bool> connectServer(String rawUrl, {bool allowFallback = true}) {
    final url = normalize(rawUrl);
    if (kSmokeBuild && url != normalize(kSmokeServerUrl)) return Future.value(false);
    if (_connectingUrl == url && _connecting != null) return _connecting!;
    if (url.isEmpty) {
      if (_connecting == null) {
        lastError = '请输入服务器地址';
        notifyListeners();
      }
      return Future.value(false);
    }
    if (_connecting == null && url == baseUrl && connected) return Future.value(true);
    final done = Completer<bool>();
    final gen = ++_connectGen;
    _connectingUrl = url;
    _connecting = done.future;
    done.complete(_connectRoutes(url, gen, allowFallback));
    return done.future;
  }

  Future<bool> _connectRoutes(String primary, int gen, bool allowFallback) async {
    final elapsed = Stopwatch()..start();
    busy = true;
    lastError = null;
    status = '正在连接服务器…';
    try {
    final routes = allowFallback && !_singleServerOnly ? buildConnectCandidates(primary, recents) : [primary];
      for (final url in routes) {
        if (url != primary) {
          status = '主地址不通，正在尝试备用线路…';
          Log.i('conn', 'primary failed, fallback requested');
        }
        notifyListeners();
        if (gen != _connectGen) return false;
        final probe = routes.length > 1 && url == primary && url.startsWith('http://');
        final result = await _tryConnectOnce(url, gen, probe);
        if (gen != _connectGen) return false;
        if (result == null) break;
        if (result) {
          lastError = null;
          await rememberServer(url, primary: primary, generation: gen);
          if (gen != _connectGen) return false;
          await loadOnlineRooms();
          return gen == _connectGen;
        }
      }
      return false;
    } catch (e) {
      Log.e('conn', 'gen=$gen cause=${formatConnectError(e)}');
      if (gen == _connectGen) lastError = '连不上服务器，检查地址与网络。';
      return false;
    } finally {
      Log.i('conn', 'finished gen=$gen elapsedMs=${elapsed.elapsedMilliseconds}');
      if (gen == _connectGen) {
        _connecting = null;
        _connectingUrl = null;
        busy = false;
        status = '';
        notifyListeners();
      }
    }
  }

  // false 表示线路故障，可尝试下一条。null 表示停止回退。
  Future<bool?> _tryConnectOnce(String url, int gen, bool probe) async {
    final elapsed = Stopwatch()..start();
    int? http;
    void fail(String reason) => Log.e('conn', 'gen=$gen server=<redacted> '
        'elapsedMs=${elapsed.elapsedMilliseconds} http=$http $reason');
    try {
      dio?.close(force: true);
      socket?.dispose();
      socket = null;
      if (url != baseUrl) _cookie = null;
      final sendSavedToken = url == baseUrl;
      final previousToken = sessionToken;
      _transition++;
      _joining = false;
      final retainedToken = sendSavedToken ? sessionToken : null;
      _clearRoomSession(clearIdentity: true);
      sessionToken = retainedToken;
      dio = Dio(BaseOptions(
        baseUrl: url,
        connectTimeout: Duration(seconds: probe ? 3 : 20),
        receiveTimeout: Duration(seconds: probe ? 5 : 25),
        validateStatus: (_) => true,
        headers: {'User-Agent': 'SyncWatchApp/1.0 (Android)'},
      ));
      dio!.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_cookie != null) options.headers['Cookie'] = _cookie;
          final tok = sessionToken;
          if ((sendSavedToken || tok != previousToken) && tok != null && tok.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $tok';
          }
          handler.next(options);
        },
        onResponse: (resp, handler) {
          final raw = resp.headers['set-cookie'];
          if (raw != null && raw.isNotEmpty) {
            final parts = raw.map((e) => e.split(';').first).where((e) => e.contains('='));
            if (gen == _connectGen && parts.isNotEmpty) _cookie = parts.join('; ');
          }
          handler.next(resp);
        },
      ));

      final client = dio!;
      final timer = Stopwatch()..start();
      http = (await client.head<void>('/')).statusCode;
      Log.i('conn', 'HEAD / → HTTP $http (${timer.elapsedMilliseconds}ms) gen=$gen');
      if (gen != _connectGen) return null;
      if (http == 405 || http == 501) {
        timer.reset();
        http = (await client.get('/')).statusCode;
        Log.i('conn', 'GET / → HTTP $http (${timer.elapsedMilliseconds}ms) gen=$gen');
        if (gen != _connectGen) return null;
      }
      if (http != null && http >= 400) {
        fail('reason=http_status');
        lastError = '服务器返回 $http';
        return null;
      }
      baseUrl = url;
      status = '正在建立实时通道…';
      notifyListeners();
      if (gen != _connectGen) return null;
      var reason = 'disconnected';
      final ok = await _openSocket(onFailure: (value) => reason = value);
      if (gen != _connectGen) return null;
      if (!ok) {
        fail('socketOk=false reason=$reason');
        socket?.dispose();
        socket = null;
        lastError = '服务器有响应，但实时通道没连上。请检查隧道和 WebSocket 连接。';
      }
      return ok;
    } on DioException catch (e) {
      http = e.response?.statusCode;
      fail('dio=${e.type.name} cause=${formatConnectError(e.error)}');
      if (gen != _connectGen) return null;
      lastError = _friendlyNetworkError(e);
      return {DioExceptionType.connectionTimeout, DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout, DioExceptionType.connectionError,
        DioExceptionType.unknown}.contains(e.type) ? false : null;
    } catch (e) {
      fail('cause=${formatConnectError(e)}');
      if (gen == _connectGen) lastError = '连不上服务器，检查地址与网络。';
      return null;
    }
  }

  /// 把 DioException 翻译成人话，界面上不出现英文堆栈
  String _friendlyNetworkError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
        return '连接超时：地址不通，或隧道/服务端没在运行。\n· 在家请连同一 Wi-Fi 用 192.168.5.20:20311\n· 纯 IPv4 或外出网络请使用 HTTPS 隧道地址';
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return '服务器响应太慢，可能是隧道带宽不足，稍后重试。';
      case DioExceptionType.connectionError:
        return '连接被拒绝：端口没开、地址写错，或服务端容器已停止。';
      case DioExceptionType.badCertificate:
        return '证书校验失败：自签证书的 HTTPS 地址暂时连不上，改用 http:// 或正常证书的域名。';
      case DioExceptionType.badResponse:
        return '服务器返回异常状态 ${e.response?.statusCode ?? ''}，确认这是 SyncWatch 服务端。';
      case DioExceptionType.cancel:
        return '请求已取消。';
      case DioExceptionType.unknown:
      default:
        final msg = e.message ?? '';
        if (msg.contains('SocketException') || msg.contains('Failed host lookup')) {
          return '域名解析失败或网络不通，检查地址拼写与手机网络。';
        }
        return '连不上服务器，检查地址与网络。';
    }
  }

  /// 连接 socket.io，并**等它真正连上**再返回。
  /// 之前只等 300ms 就返回 true，导致界面显示"已连接"而实际通道没通。
  /// 切换主题色并持久化
  Future<void> setThemeIndex(int index) async {
    if (index < 0 || index >= AppThemeColor.palette.length) return;
    AppThemeColor.select(index);
    await _prefs?.setInt('theme_index', index);
    await _prefs?.setBool('theme_palette_v2', true);
    Log.i('theme', 'select $index → ${AppThemeColor.paletteNames[index]}');
    notifyListeners();
  }

  /// 重连后用保存的账号静默重新登录（保持房间不变）
  Future<void> _relogin() {
    if (_sessionExpired || _serverDisconnected) return Future.value();
    final pending = _restoringSession;
    if (pending != null) return pending;
    final future = _restoreSession();
    _restoringSession = future;
    return future.whenComplete(() {
      if (identical(_restoringSession, future)) _restoringSession = null;
    });
  }

  Future<bool> _resumeByToken(String token, {bool cold = false}) async {
    final server = baseUrl;
    final pending = _ack('session-resume', {
      'token': token, ..._deviceLoginPayload,
      'foreground': _foreground, 'inRoom': _inRoom,
    });
    final transition = _transition;
    final response = await pending;
    if (response['_stale'] == true || transition != _transition ||
        server != baseUrl || (cold && token != _rememberedToken)) return false;
    if (response['success'] != true) {
      final expired = response['error'] == '登录已失效' ||
          response['code'] == 'SESSION_EXPIRED';
      lastError = expired ? '登录已失效，请重新登录' : '暂时无法恢复登录，请稍后重试';
      if (expired) {
        if (!cold) {
          _sessionExpired = true;
          _clearRoomSession();
        }
        unawaited(_syncRoomProtection(false));
      }
      if (expired && token == _rememberedToken) {
        await _prefs?.remove(_remoteSessionKey);
      }
      notifyListeners();
      return false;
    }
    if (_resumeToken == null || _resumeServer != server) return false;
    final user = response['user'] ?? response['account'];
    if (user is Map) me = _asMap(user);
    if (cold) savedUsername = _account;
    sessionToken = (response['token'] is String) ? response['token'] as String : token;
    _resumeToken = sessionToken;
    if (kRemoteSmoke && sessionToken != token) unawaited(_saveRemoteSession());
    _applyCoupleFields(response);
    lastError = null;
    _emitForeground();
    notifyListeners();
    await loadFiles();
    return transition == _transition && server == baseUrl && me.isNotEmpty;
  }

  Future<void> _restoreSession() async {
    final token = _resumeToken;
    if (token != null && token.isNotEmpty && _resumeServer == baseUrl && token == sessionToken) {
      await _resumeByToken(token);
      return;
    }
    if (_localChatHistory || _resumeToken != null) return;
    if (savedUsername.isEmpty || savedPassword.isEmpty) return;
    // 两个键都要看：服务端不同接口返回的字段名不一致（id / roomId）
    final room = (roomState['id'] ?? roomState['roomId'] ??
        _prefs?.getString(_lastRoomKey(savedUsername)) ?? '')
        .toString()
        .toUpperCase();
    var resp = await _ack('user-login', {
      'username': savedUsername,
      'password': savedPassword,
      'roomId': room,
      'roomPassword': '',
      ..._deviceLoginPayload,
      'foreground': _foreground,
      'inRoom': _inRoom,
    });
    Log.i('socket', 'relogin success=${resp['success']} err=${resp['error'] ?? ''}');

    // 房间已不存在时**必须**退掉房间号再登一次。
    //
    // 之前这里失败就直接 return，roomState 里那个已删除的房间一直留着，
    // 于是每次重连都带着这个死房间号去登录、每次都失败——重连永远好不了。
    // 日志里连续出现 relogin success=false err=房间号不存在 就是这个原因。
    if (resp['success'] != true && room.isNotEmpty) {
      final err = (resp['error'] ?? resp['message'] ?? '').toString();
      if (_roomGoneError(err)) {
        Log.i('socket', 'relogin 失败（$err），清掉失效房间 $room 后重试');
        _clearRoomSession();
        await clearLastRoom();
        resp = await _ack('user-login', {
          'username': savedUsername,
          'password': savedPassword,
          'roomId': '',
          'roomPassword': '',
          ..._deviceLoginPayload,
          'foreground': _foreground,
          'inRoom': _inRoom,
        });
        Log.i('socket', 'relogin(retry) success=${resp['success']} '
            'err=${resp['error'] ?? ''}');
        if (resp['success'] == true) {
          // 重新进一个可用房间，否则界面停在「未选片 + 片库 0 项」
          await loadOnlineRooms();
          final fallback = pickFallbackRoom(preferUsername: savedUsername);
          if (fallback.isNotEmpty) {
            final r = await switchRoom(fallback);
            Log.i('socket', 'relogin 自动进房 $fallback success=${r['success']}');
          }
        }
      }
    }

    if (resp['success'] == true) {
      final tok = resp['token'];
      if (tok is String && tok.isNotEmpty) {
        sessionToken = tok;
        unawaited(_prefs?.setString('session_token', tok));
      }
      final rs = resp['roomState'] ?? resp['room'];
      if (rs is Map) {
        roomState = _asMap(rs);
        _pullFromRoomState();
      }
      // 断线重连后历史/情侣统计也要刷新，否则「我们的记录」页停在旧数据
      if (resp['resumeHistory'] is List) {
        history = _asList(resp['resumeHistory']);
      }
      if (resp['coupleStats'] is Map) {
        coupleStats = _asMap(resp['coupleStats']);
      }
      _applyCoupleFields(resp);
      _emitForeground();
      notifyListeners();
      unawaited(refreshProfile());
    }
  }

  /// 从登录/资料响应里解析伴侣绑定相关字段。
  ///
  /// 三处响应（登录、探活、重连）都要调这个：抽出来是为了避免
  /// 以后加字段时漏掉某一处——之前 coupleStats 就漏过探活那条。
  void _applyCoupleFields(Map<String, dynamic> resp) {
    // 诊断日志：把服务端实际返回的伴侣字段打出来。
    // 「每次都要重新绑定」这类问题，只有看到原始响应才能判断是
    // 服务端没返回、还是客户端解析错了。
    final hasPartnerKey = resp.containsKey('couplePartner');
    final rawPartner = resp['couplePartner'];
    final rawProfile = resp['couplePartnerProfile'];
    Log.i('couple',
        'profile 解析 hasPartnerKey=$hasPartnerKey rawPartner=$rawPartner '
        'hasProfile=${rawProfile is Map} '
        'rawRequests=${(resp['coupleBindRequests'] is List) ? (resp['coupleBindRequests'] as List).length : "null"} '
        'rawRoomId=${resp['coupleRoomId']}');

    if (resp.containsKey('couplePartner')) {
      couplePartner = (resp['couplePartner'] ?? '').toString();
    }
    if (resp['couplePartnerProfile'] is Map) {
      couplePartnerProfile = _asMap(resp['couplePartnerProfile']);
    } else if (couplePartner.isEmpty) {
      couplePartnerProfile = {};
    }
    // 兜底同步 friends 里的在线与所在房间（兼容部分接口只更新了 friends 字段的场景）
    if (couplePartner.isNotEmpty && resp['friends'] is List) {
      final target = couplePartner.trim().toLowerCase();
      for (final raw in resp['friends'] as List) {
        final f = _asMap(raw);
        if ((f['username'] ?? '').toString().trim().toLowerCase() == target) {
          final friendOnline = f['online'] == true;
          final roomObj = _asMap(f['room']);
          final friendRoom = (roomObj['roomId'] ?? roomObj['id'] ?? '').toString();
          couplePartnerProfile = {
            ...couplePartnerProfile,
            'username': couplePartner,
            if ((couplePartnerProfile['displayName'] ?? '').toString().isEmpty &&
                (f['displayName'] ?? '').toString().isNotEmpty)
              'displayName': f['displayName'],
            if (!couplePartnerProfile.containsKey('online'))
              'online': friendOnline,
            if ((couplePartnerProfile['roomId'] ?? '').toString().isEmpty &&
                friendRoom.isNotEmpty)
              'roomId': friendRoom,
          };
          break;
        }
      }
    }
    if (resp['coupleBindRequests'] is List) {
      // 过滤掉 from 等于自己的脏数据：
      // 老版本服务端把请求写进了发送者自己的账号，导致首页出现
      // 「自己请求和自己绑定」，点同意就绑成「Xin ♡ Xin」。
      // 服务端已修，这里兜底挡掉历史数据。
      final me = (this.me['username'] ?? savedUsername).toString();
      coupleBindRequests = _asList(resp['coupleBindRequests'])
          .where((e) => (e['from'] ?? '').toString() != me)
          .where((e) => (e['from'] ?? '').toString().isNotEmpty)
          .toList();
    }
    if (resp.containsKey('coupleRoomId')) {
      coupleRoomId = (resp['coupleRoomId'] ?? '').toString();
    }
    // 自绑保护：老数据可能已经把 couplePartner 写成了自己，
    // 这种情况当作没绑定，让用户重新走一次流程。
    final me2 = (this.me['username'] ?? savedUsername).toString();
    if (couplePartner.isNotEmpty && couplePartner == me2) {
      Log.i('couple', '检测到自绑脏数据 couplePartner=$couplePartner，已清除');
      couplePartner = '';
      couplePartnerProfile = {};
    }
    Log.i('couple',
        '解析结果 couplePartner="$couplePartner" 请求=${coupleBindRequests.length} '
        'online=${couplePartnerProfile['online']} '
        'roomId=${couplePartnerProfile['roomId']} '
        'inRoom=${couplePartnerProfile['inRoom']}');
  }

  Future<bool> _openSocket({
    void Function(String)? onFailure,
    bool resumeOnConnect = false,
  }) async {
    _transition++;
    _restoringSession = null;
    _joining = false;
    _clearRoomSession();
    // Replacing a stalled socket must not stop Android's running protection.
    // Detach it before dispose emits "io client disconnect" synchronously.
    final previous = socket;
    socket = null;
    previous?.dispose();
    // 启动时由登录流程接管。前台重建则由这个 socket 的首次成功连接恢复，
    // 即使第一次握手已报错或超时，后续自动重试也不能丢掉恢复意图。
    final openingTransition = _transition;
    final openingServer = baseUrl;
    var firstConnect = true;
    socketGeneration++;
    final opts = io.OptionBuilder()
        .setTransports(['websocket', 'polling'])
        .setExtraHeaders({'Cookie': _cookie ?? ''})
        .enableForceNew()
        .enableForceNewConnection()
        .enableReconnection()
        .setReconnectionDelay(600)
        .setReconnectionDelayMax(6000)
        .build();
    final s = io.io(baseUrl, opts);
    socket = s;

    final settled = Completer<bool>();
    void settle(bool v) {
      if (!settled.isCompleted) settled.complete(v);
    }

    s.onConnect((_) {
      if (!identical(s, socket)) return;
      Log.event(Diag.connected, id: socketGeneration);
      Log.i('socket', 'connected gen=$socketGeneration');
      final restore = !firstConnect ||
          (resumeOnConnect && openingTransition == _transition);
      firstConnect = false;
      if (restore && openingServer == baseUrl && !_joining && me.isNotEmpty) {
        Log.event(Diag.restoring);
        Log.i('socket', 'reconnected, restoring session');
        unawaited(_relogin());
      }
      settle(true);
      notifyListeners();
    });
    // 服务端判定会话失效/未登录时（session 被踢、服务器重启等）会发 auth-error，
    // 但 socket 本身不一定会断开。收到它就补登一次，避免一直卡在「伪登录」。
    s.on('auth-error', (_) async {
      if (!identical(s, socket)) return;
      Log.event(Diag.authError);
      Log.i('socket', 'auth-error, re-login with saved account');
      await _relogin();
    });
    s.onDisconnect((reason) {
      if (!identical(s, socket)) return;
      // Another device signing in can deliberately end this socket.
      if (reason == 'io server disconnect') _serverDisconnected = true;
      // Explicit disconnects do not trigger Socket.IO's transport retries.
      if (reason == 'io server disconnect' || reason == 'io client disconnect') {
        unawaited(_syncRoomProtection(false));
      }
      _restoringSession = null;
      _transition++;
      _joining = false;
      _clearRoomSession();
      Log.event(Diag.disconnected, code: reason);
      Log.i('socket', 'disconnected');
      notifyListeners();
    });
    s.onConnectError((e) {
      if (!identical(s, socket)) return;
      Log.event(Diag.connectError, error: e);
      onFailure?.call('connect_error ${formatConnectError(e)}');
      settle(false);
      notifyListeners();
    });
    s.onError((e) {
      if (kSmokeBuild) {
        Log.event(Diag.socketError, error: e);
      } else {
        debugPrint('[socket] error ${formatConnectError(e)}');
      }
    });

    _bindRoomEvents(s);
    notifyListeners();

    return settled.future.timeout(const Duration(seconds: 15), onTimeout: () {
      onFailure?.call('handshake_timeout');
      return false;
    });
  }

  /// 刷新伴侣在线状态（首页 15 秒轮询 / 手动刷新调用）。
  ///
  /// 注意：**绝对不能**在这里调 `user-login`：
  /// 服务端 `user-login` 会签发新 token 并调用 `removeOnlineUser` 清理旧会话，
  /// 把正在首页/房间通视频的用户直接踢出语音（`leaveLiveVoice`）并闪断在线状态。
  /// 改为 `account-action('get-profile')` 只读拉取实时在线状态，完全不打断通话。
  Future<bool> refreshPartnerPresence() async {
    _ensureActiveForeground();
    if (baseUrl.isEmpty) return false;
    if (kRemoteSmoke ? me.isEmpty : savedUsername.isEmpty || savedPassword.isEmpty) return false;
    final s = socket;
    if (s == null || !s.connected) return false;
    try {
      final resp = await refreshProfile().timeout(
        const Duration(seconds: 8),
        onTimeout: () => <String, dynamic>{'success': false, '_timeout': true},
      );
      if (resp['success'] == true) {
        Log.i('couple',
            '刷新伴侣状态 online=${couplePartnerProfile['online']} '
            'roomId=${couplePartnerProfile['roomId']}');
        return true;
      }
      return false;
    } catch (e) {
      Log.i('couple', '刷新伴侣状态失败 $e');
      return false;
    }
  }

  // Reuse the home timer and the profile read. Only token sessions can be
  // repaired automatically without reissuing credentials or picking a room.
  Future<void> maintainConnection() async {
    if (!_foreground && !persistentRoomConnection) return;
    if (me.isEmpty || _joining || _serverDisconnected || _sessionExpired) return;
    if (!_canResumeByToken) {
      if (_foreground && connected && couplePartner.isNotEmpty) {
        await refreshProfile();
      }
      return;
    }
    final manager = socket?.io;
    if (!connected && manager != null &&
        (manager.reconnecting || manager.readyState == 'opening')) {
      return;
    }
    await _runConnectionCheck(periodic: true);
  }

  Future<void> reconnectManually() {
    _serverDisconnected = false;
    return ensureConnected();
  }

  Future<void> ensureConnected() {
    if (_sessionExpired || _serverDisconnected) return Future.value();
    return _runConnectionCheck(periodic: false);
  }

  Future<void> _runConnectionCheck({required bool periodic}) {
    final pending = _foregroundCheck ?? _restoringSession;
    if (pending != null) return pending;
    final check = _checkConnection(periodic: periodic);
    _foregroundCheck = check;
    return check.whenComplete(() {
      if (identical(_foregroundCheck, check)) _foregroundCheck = null;
    });
  }

  Future<void> _checkConnection({required bool periodic}) async {
    if (baseUrl.isEmpty || _joining || me.isEmpty) return;
    final canResume = _canResumeByToken;
    if (!canResume && (savedUsername.isEmpty || savedPassword.isEmpty)) return;
    final s = socket, server = baseUrl, transition = _transition;
    if (s == null || !s.connected) {
      await _reconnectForResume(server);
      return;
    }
    if (canResume && _activeRoom.isEmpty) {
      // Retry only after transport replacement. A removed room on an
      // otherwise authenticated socket must not trigger repeated joins.
      if (recoveringRoom) {
        await _relogin();
      }
      return;
    }

    // 用轻量的 get-profile 探活，避免系统权限框/切前台触发 `user-login`
    // 导致服务端重建会话并把当前进行中的语音/视频通话强行踢断。
    Map<String, dynamic>? probe;
    try {
      final first = refreshProfile();
      probe = await first.timeout(
        Duration(seconds: periodic ? 6 : 3),
        onTimeout: () => <String, dynamic>{'success': false, '_timeout': true},
      );
      if (!periodic && probe['_timeout'] == true && _foreground &&
          identical(s, socket) && s.connected && transition == _transition &&
          server == baseUrl && !_joining) {
        // A short pause can delay a healthy response. Keep the existing
        // membership if either read succeeds during this second window.
        Log.event(Diag.probeTimeout, id: socketGeneration, ms: 3000);
        probe = await Future.any([first, refreshProfile()]).timeout(
          const Duration(seconds: 4),
          onTimeout: () => <String, dynamic>{'success': false, '_timeout': true},
        );
      }
    } catch (e) {
      Log.i('resume', 'probe 异常 $e');
    }

    if (!identical(s, socket) || transition != _transition || server != baseUrl ||
        _joining || probe?['_stale'] == true ||
        (!_foreground && !(periodic && persistentRoomConnection))) {
      return;
    }
    if (probe == null || probe['_timeout'] == true || !s.connected) {
      Log.event(Diag.probeTimeout, id: socketGeneration, ms: periodic ? 6000 : 7000);
      // One delayed profile response should not interrupt a call or playback.
      if (periodic && s.connected && ++_missedProbes < 2) return;
      Log.i('resume', '探活超时，视为僵尸连接，重建 socket');
      await _reconnectForResume(server);
      return;
    }

    _missedProbes = 0;
    if (periodic) {
      if (probe['error'] == '请先登录' || probe['code'] == 'STALE_REQUEST' ||
          probe['code'] == 'SESSION_EXPIRED') {
        await _relogin();
      }
      return;
    }
    if (probe['success'] == true) {
      _emitForeground();
      Log.i('resume', '探活成功，在线会话保持正常');
      if (roomState.isEmpty && canResume) {
        await _relogin();
      } else if (roomState.isEmpty) {
        await loadOnlineRooms();
        final fallback = pickFallbackRoom(preferUsername: savedUsername);
        if (fallback.isNotEmpty) {
          final r = await switchRoom(fallback);
          Log.i('resume', '回前台补进房间 $fallback success=${r['success']}');
        }
      }
      return;
    }

    // 会话已过期（例如服务端重启或被清掉）才重新走一次 _relogin。
    final err = (probe['error'] ?? probe['message'] ?? '').toString();
    Log.i('resume', '探活未通过($err)，尝试补登录');
    await _relogin();
    return;
  }

  Future<void> _reconnectForResume(String server) async {
    final opening = _openSocket(resumeOnConnect: true);
    final opened = socket;
    if (await opening && identical(socket, opened) && opened?.connected == true &&
        server == baseUrl) {
      await _restoringSession;
    }
  }

  void _syncMyPermissionsFromUsers() {
    final myName = (me['username'] ?? savedUsername).toString().trim();
    if (myName.isEmpty) return;
    for (final u in users) {
      final uname = (u['username'] ?? u['name'] ?? '').toString().trim();
      if (uname == myName && u['permissions'] is Map) {
        myPermissions = _asMap(u['permissions']);
        return;
      }
    }
  }

  void _receiveLocalMessage(Map<String, dynamic> message) {
    if (message.isEmpty || _isSystemChatMessage(message)) return;
    if ((message['roomId'] ?? '').toString().toUpperCase() != _activeRoom) return;
    final generation = message['generation'];
    if (generation != null && generation != _roomGeneration) return;
    final id = _chatMessageId(message);
    if (id.isNotEmpty && chat.any((m) => _chatMessageId(m) == id)) return;
    chat = [...chat, message];
    _loadingChat?.add(message);
    if ((message['text'] ?? '').toString().trim().isNotEmpty ||
        (message['imageUrl'] ?? '').toString().isNotEmpty) {
      danmaku = [...danmaku, message];
    }
    _saveLocalChat();
    notifyListeners();
  }

  @visibleForTesting
  void bindSocketForTesting(io.Socket s) {
    socket = s;
    _bindRoomEvents(s);
  }

  bool _acceptPlaybackRevision(Map<String, dynamic> incoming) {
    if (!_roomEventEnvelope) return true;
    final next = incoming['revision'];
    final current = playback['revision'];
    return next is int && (current is! int || next >= current);
  }

  void _bindRoomEvents(io.Socket s) {
    final siteEpoch = ++_siteEpoch;
    final siteBase = baseUrl;
    s.on('site-settings', (raw) {
      if (!identical(s, socket) || !s.connected || siteEpoch != _siteEpoch || baseUrl != siteBase) return;
      final data = _asMap(raw);
      if (data['siteNotice'] is! String || data['maintenance'] is! bool) return;
      _siteRevision++;
      siteNotice = data['siteNotice'] as String;
      maintenance = data['maintenance'] as bool;
      notifyListeners();
    });
    void onRoom(String event, void Function(dynamic) handler) {
      s.on(event, (raw) {
        final data = decodeRoomEvent(s, raw);
        if (data == null) return;
        handler(data);
      });
    }
    onRoom('library-updates-changed', (_) => libraryUpdates.value++);
    onRoom('playlists-changed', (_) => playlistChanges.value++);
    onRoom('selection-vote', (d) {
      final event = _asMap(d);
      if (event['voteId'] is! String) return;
      if (event['type'] == 'vote-decided') {
        final current = roomState['activeVote'];
        if (current is Map && current['voteId'] != event['voteId']) return;
        roomState = {...roomState, 'activeVote': null};
      } else if (const {'vote-started', 'vote-updated'}.contains(event['type'])) {
        roomState = {...roomState, 'activeVote': event};
      } else {
        return;
      }
      notifyListeners();
    });
    onRoom('room-state', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final incoming = _asMap(d);
      if (_localChatHistory && (_roomId(incoming) != _activeRoom ||
          (incoming['generation'] != null &&
              incoming['generation'] != _roomGeneration))) {
        return;
      }
      roomState = incoming;
      _pullFromRoomState();
      _syncMyPermissionsFromUsers();
      notifyListeners();
    });
    onRoom('users-list', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      users = _asList(d is Map ? d['users'] : d);
      _syncMyPermissionsFromUsers();
      notifyListeners();
    });
    onRoom('permissions-changed', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      final perms = m['permissions'];
      if (perms is Map) {
        myPermissions = {...myPermissions, ..._asMap(perms)};
      }
      final msg = (m['message'] ?? '').toString().trim();
      if (msg.isNotEmpty) {
        lastPermissionNotice = msg;
        permissionNoticeSeq++;
      }
      Log.i('perm',
          'permissions-changed control=${myPermissions['control']} msg=$msg');
      notifyListeners();
    });
    onRoom('chat-message', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (_localChatHistory) {
        _receiveLocalMessage(m);
        return;
      }
      if (m.isNotEmpty) {
        // 系统消息（「XX 进入了房间」「XX 离开了房间」）不进聊天流。
        //
        // 服务端在用户进出房间时会广播这类 chat-message，聊天栏里会堆成
        // 一长串无意义提示，把真正的对话顶走。
        // 注意：只挡「进出房间」这类系统消息，用户自己发的正常消息一律保留。
        if (_isSystemChatMessage(m)) {
          notifyListeners();
          return;
        }
        // 去重：竖屏聊天栏发送会同时走 chat-message 和 danmaku 两条通道，
        // 若 danmaku 先到并已镜像进 chat，这里不能再加一遍。
        //
        // 只按消息 id 判重，绝不按文本内容：连点两次同一个表情（😡😡）
        // 是两条独立消息，按文本判重会把第二条直接吞掉。
        final id = _chatMessageId(m);
        final dup = id.isNotEmpty && chat.any((c) => _chatMessageId(c) == id);
        if (!dup) chat = [...chat, m];
        notifyListeners();
      }
    });
    // 弹幕：收到即追加，供房间页飘屏。
    //
    // 同时镜像一份进 chat：竖屏聊天栏只渲染 chat，而服务端的 danmaku 事件
    // 从不写 chat（sendDanmaku → 'danmaku'，sendChat → 'chat-message'，
    // 两条通道完全独立）。不镜像的话，全屏发的弹幕在竖屏聊天栏里永远不出现。
    onRoom('danmaku', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (_localChatHistory) {
        _receiveLocalMessage(m);
        return;
      }
      if (m.isNotEmpty) {
        danmaku = [...danmaku, m];
        final text = (m['text'] ?? '').toString().trim();
        final imageUrl = (m['imageUrl'] ?? '').toString().trim();
        if (text.isNotEmpty || imageUrl.isNotEmpty) {
          // 系统公告（如「超级管理员已进入当前房间」）不进聊天流：
          // 服务端每次重连都重发，会在聊天栏里堆一堆重复提示。
          final kind = (m['type'] ?? m['channel'] ?? '').toString().toLowerCase();
          final isSystem = kind == 'announcement' ||
              kind == 'system' ||
              kind == 'notice' ||
              (m['from'] ?? '').toString().toLowerCase() == 'system' ||
              (m['from'] ?? '').toString().toLowerCase() == 'server';
          if (!isSystem) {
            // 镜像去重：竖屏聊天栏发送会同时走 chat-message 和 danmaku，
            // 服务端给两条消息各生成一个 UUID，所以 id 判重挡不住。
            // 这里按「文本 + 图片 + 发送者 + 3 秒内」判重：
            //   - 竖屏双发：chat-message 先到并已入列 → 跳过镜像，不重复
            //   - 全屏单发弹幕：chat 里没有对应项 → 正常镜像
            // 3 秒窗口足够窄，不会误吞用户正常重复发送的内容。
            final from = (m['from'] ?? m['username'] ?? '').toString();
            final now = DateTime.now();
            final dup = chat.any((c) {
              final cText = (c['text'] ?? '').toString().trim();
              final cImg = (c['imageUrl'] ?? '').toString().trim();
              final cFrom = (c['from'] ?? c['username'] ?? '').toString();
              if (cText != text || cImg != imageUrl || cFrom != from) {
                return false;
              }
              final at = DateTime.tryParse(
                  (c['timestamp'] ?? c['createdAt'] ?? '').toString());
              if (at == null) return true; // 无时间戳，按重复处理
              return now.difference(at).inSeconds.abs() <= 3;
            });
            if (!dup) {
              chat = [
                ...chat,
                {
                  ...m,
                  'channel': 'danmaku',
                },
              ];
            }
          }
        }
        notifyListeners();
      }
    });
    onRoom('chat-history', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      if (_localChatHistory) return;
      final list = _asList(d);
      if (list.isNotEmpty) {
        chat = list;
        notifyListeners();
      }
    });
    // 房间目录变更：别人建房/删房/改名时服务端会推这个事件。
    // 收到就重拉一次列表，首页卡片立刻更新，不用等 15 秒轮询。
    s.on('room-directory-updated', (_) {
      if (!_acceptRoomEvent(s, null, global: true)) return;
      Log.i('room', 'room-directory-updated，重拉房间列表');
      unawaited(loadOnlineRooms());
    });
    // 共享片库变更：另一台手机改了片库（导入/编辑/刮削/看进度）时服务端推这个。
    // 收到就重拉，两个人看到的片库永远一致。
    //
    // 注意：这里不能直接 import LibraryStore —— library_meta.dart 已经
    // import 了 session.dart，反向再 import 会成环。改用回调注册：
    // LibraryStore 自己把「重载」方法挂到 libraryReloader 上。
    onRoom('library-updated', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = d is Map ? d : const {};
      Log.i('library',
          'library-updated rev=${m['revision']} '
          'series=${m['seriesCount']} episodes=${m['episodeCount']}');
      final reloader = libraryReloader;
      if (reloader != null) unawaited(reloader());
    });
    // 云端直链播放：服务端换好链后广播，客户端直接拿来播。
    // 关键：url 是服务端换的，客户端不需要（也无法）自己连 OpenList。
    onRoom('remote-playback', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};

      // 保留上一次的 playlist。
      //
      // 切集时服务端可能只广播 {name, index, total} 而不带 playlist
      // （比如 remote-next 触发的切集），直接覆盖会让播放页的集数面板
      // 瞬间变空——用户看到的就是「切到下一集后片库消失了」。
      final incoming = m['playlist'];
      final hasPlaylist = incoming is List && incoming.isNotEmpty;
      if (!hasPlaylist) {
        final old = remotePlayback['playlist'];
        if (old is List && old.isNotEmpty) {
          m['playlist'] = old;
        }
      }

      remotePlayback = m;
      final rqp = (m['quarkPath'] ?? '').toString().trim();
      if (rqp.isNotEmpty) {
        learnMountAndPrefixFromPath(rqp);
      }
      Log.i('remote',
          'remote-playback name=${m['name']} index=${m['index']}/${m['total']} '
          'playlist=${(m['playlist'] is List) ? (m['playlist'] as List).length : 0} '
          'openlist=${m['viaOpenlist']} urlLen=${(m['url'] ?? '').toString().length}');
      notifyListeners();
    });
    onRoom('playback-state', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      if (!_acceptPlaybackRevision(_asMap(d))) return;
      playback = _asMap(d);
      final curFid = (playback['fileId'] ?? '').toString();
      if (lastUndoablePlaybackChange != null &&
          (lastUndoablePlaybackChange!['fileId'] ?? '').toString() != curFid) {
        lastUndoablePlaybackChange = null;
      }
      notifyListeners();
    });
    onRoom('playback-command', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      if (!_acceptPlaybackRevision(m)) return;
      playback = {...playback, ...m};
      final curFid = (playback['fileId'] ?? '').toString();
      if (lastUndoablePlaybackChange != null &&
          (lastUndoablePlaybackChange!['fileId'] ?? '').toString() != curFid) {
        lastUndoablePlaybackChange = null;
      }
      notifyListeners();
    });
    onRoom('playback-change', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      final act = (m['action'] ?? '').toString();
      if (act == 'undo') {
        if (lastUndoablePlaybackChange != null &&
            (lastUndoablePlaybackChange!['id'] ?? '').toString() ==
                (m['undoOf'] ?? '').toString()) {
          lastUndoablePlaybackChange = null;
          notifyListeners();
        }
      } else if (m['undone'] != true &&
          (m['id'] ?? '').toString().isNotEmpty) {
        lastUndoablePlaybackChange = m;
        notifyListeners();
      }
    });
    onRoom('access-password-changed', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m.containsKey('required')) {
        roomState = {...roomState, 'passwordRequired': m['required'] == true};
        notifyListeners();
      }
    });
    onRoom('lights-status', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      roomState = {...roomState, 'lightsOn': d is Map ? d['lightsOn'] == true : d == true};
      notifyListeners();
    });
    onRoom('queue-state', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      if (d is List) {
        queue = d.map((e) => e.toString()).toList();
      } else {
        final m = _asMap(d);
        if (m['queue'] is List) {
          queue = (m['queue'] as List).map((e) => e.toString()).toList();
        }
      }
      notifyListeners();
    });
    onRoom('playback-sync', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      if (!_acceptPlaybackRevision(m)) return;
      if (!_roomEventEnvelope && _lastLocalPlaybackCmdAt != null &&
          DateTime.now().difference(_lastLocalPlaybackCmdAt!) <
              const Duration(seconds: 3)) {
        return;
      }
      final rev = (m['revision'] as num?)?.toInt();
      final curRev = (playback['revision'] as num?)?.toInt();
      if (rev != null && curRev != null && rev < curRev) return;
      playback = {...playback, ...m};
      notifyListeners();
    });
    // 解除登录限制：管理员收到申请
    s.on('login-limit-clear-requested', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      final id = (m['id'] ?? '').toString();
      final rest = loginLimitRequests.where((e) => (e['id'] ?? '').toString() != id);
      loginLimitRequests = [...rest, m];
      notifyListeners();
    });
    // 解除登录限制：申请方收到审批结果
    s.on('login-limit-clear-resolved', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      lastLimitResolved = m;
      if (m['approved'] == true) {
        // 已解除，清掉本地限流状态
        lastLoginCode = '';
        lastRetryAfterSeconds = 0;
      }
      notifyListeners();
    });

    // ---- 伴侣绑定 / 在线状态 ----

    // 对方把我们绑上了（对方发起的手动改绑）
    onRoom('couple-bound', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      Log.i('couple', '被对方绑定 partner=${m['partner']}');
      // 服务端已经写好了双向关系，这里拉一次 profile 同步过来
      unawaited(_relogin());
    });

    // 对方解除了绑定
    onRoom('couple-unbound', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = _asMap(d);
      Log.i('couple', '对方解除绑定 by=${m['by']}');
      couplePartner = '';
      couplePartnerProfile = {};
      coupleRoomId = '';
      notifyListeners();
    });

    // 伴侣在线状态变化
    //
    // 服务端只在「是好友或管理员」时才推这个事件（隐私设计）。
    // 绑定伴侣时会把双方写进 friends，所以这里能收到。
    onRoom('account-presence-changed', (d) {
      if (!_acceptRoomEvent(s, d, global: true)) return;
      final m = _asMap(d);
      if (m.isEmpty) return;
      final who = (m['username'] ?? '').toString();
      if (who.isEmpty || who != couplePartner) return;
      couplePartnerProfile = {
        ...couplePartnerProfile,
        'username': who,
        'displayName': (m['displayName'] ?? '').toString(),
        'avatar': (m['avatar'] ?? '').toString(),
        'online': m['online'] == true,
        'roomId': (m['roomId'] ?? '').toString(),
        if (m.containsKey('inRoom')) 'inRoom': m['inRoom'] == true,
      };
      Log.i('couple',
          '伴侣在线状态 online=${m['online']} roomId=${m['roomId']} inRoom=${m['inRoom']}');
      notifyListeners();
    });

    // 跳过片头片尾设置更新
    onRoom('room-skip-settings-updated', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      final ss = m['skipSettings'];
      if (ss is Map) {
        skipSettings = _asMap(ss);
        notifyListeners();
      }
    });

    // 聊天记录被删除时同步清理本地列表
    onRoom('chat-records-changed', (d) {
      if (!_acceptRoomEvent(s, d, global: false)) return;
      final m = _asMap(d);
      if (m['action'] == 'delete' && m['ids'] is List) {
        final ids = (m['ids'] as List).map((e) => e.toString()).toSet();
        chat = chat
            .where((c) => !ids.contains((c['id'] ?? '').toString()))
            .toList();
        _saveLocalChat();
        danmaku = danmaku
            .where((c) => !ids.contains((c['id'] ?? '').toString()))
            .toList();
        notifyListeners();
      }
    });
  }

  /// 被登录限流时申请管理员解除限制
  Future<Map<String, dynamic>> requestLoginLimitClear(
    String username, {
    String reason = '',
  }) async {
    final resp = await _ack('login-limit-clear-request', {
      'username': username,
      if (reason.isNotEmpty) 'reason': reason,
      'deviceName': effectiveDeviceName,
    });
    Log.i('login', '申请解除登录限制 success=${resp['success']} ${resp['message'] ?? resp['error'] ?? ''}');
    return resp;
  }

  /// 管理员审批解除登录限制申请
  Future<Map<String, dynamic>> resolveLoginLimitRequest(
    String requestId, {
    required bool approved,
  }) async {
    final resp = await adminAction('resolve-login-limit-request', {
      'requestId': requestId,
      'approved': approved,
    });
    if (resp['success'] == true) {
      loginLimitRequests = loginLimitRequests
          .where((e) => (e['id'] ?? '').toString() != requestId)
          .toList();
      notifyListeners();
    }
    return resp;
  }

  void _pullFromRoomState() {
    final rs = roomState;
    final f = rs['files'] ?? rs['media'] ?? rs['fileList'];
    if (f is List) files = _asList(f);
    final u = rs['users'] ?? rs['members'];
    if (u is List) users = _asList(u);
    final c = rs['chat'] ?? rs['messages'];
    if (!_localChatHistory && c is List) chat = _asList(c);
    final pb = rs['playback'] ?? rs['player'];
    if (pb is Map && _acceptPlaybackRevision(_asMap(pb))) playback = _asMap(pb);
    final name = rs['name'] ?? rs['roomName'];
    if (name is String) serverName = name;
    final ss = rs['skipSettings'];
    if (ss is Map) skipSettings = _asMap(ss);

    // ---- 用房间快照补全 remote-playback ----
    //
    // 服务端 roomSnapshot 里的 playback.remote 只有 {name, quarkPath, index, total}，
    // **没有 url**；而 remote-playback 广播只在 play-remote 那一次推给房间。
    // 后进房的人只能拿到快照，remotePlayback 一直是空的 → room.dart 的
    // _syncMedia 看到 remotePlayback 为空什么都不做 → 一人播放中，
    // 另一人进房间不播。
    //
    // 所以这里用快照合成一份 remotePlayback：url 留空，
    // _syncMedia 的「remote 缺直链」分支会按 fileId（remote:<quarkPath>）
    // 主动补换一次新鲜直链（有 _relinkAt 10 分钟防重入，不会打风暴）。
    final pbFileId = playback['fileId'];
    final pbRemote = playback['remote'];
    if (pbFileId is String && pbFileId.startsWith('remote:') && pbRemote is Map) {
      final snapQp = (pbRemote['quarkPath'] ?? '').toString();
      final liveParsed = LiveService.parseDescriptor(snapQp);
      if (liveParsed != null) {
        remotePlayback = {
          'fileId': pbFileId,
          'url': LiveService.fakeUrl(liveParsed.platform, liveParsed.roomId),
          'name': (pbRemote['name'] ?? '').toString(),
          'quarkPath': snapQp,
          'index': pbRemote['index'] ?? 0,
          'total': pbRemote['total'] ?? 0,
        };
        Log.i('live',
            '快照补全直播 ${liveParsed.platform.id}/${liveParsed.roomId} name=${pbRemote['name']}');
        notifyListeners();
        return;
      }
      // 红果剧的 fileId 也是 remote:<vid>（服务端统一用 remote: 前缀），
      // 但它的 quarkPath 是空的、vid 是个 UUID。这种不能补成「夸克待换链」，
      // 否则 _syncMedia 会拿 UUID 当网盘路径去问 OpenList 换直链，
      // 必然失败（日志：路径纠正 8cc7734e-... → /https:/pan.quark.cn/.../8cc7734e-...）。
      // 红果要靠服务端推的 remote-playback（带 hongguo.cdn 假地址）走本地解密。
      final looksLikeQuark = snapQp.isNotEmpty &&
          !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(snapQp);
      if (!looksLikeQuark) {
        // 红果：用 vid 反查片库里的剧集，合成一份「红果待播」状态。
        // url 留空但带上 vid 标记，room.dart 的 _syncMedia 会按 vid 走本地解密。
        final vid = pbFileId.substring('remote:'.length);
        if (vid.isNotEmpty) {
          final ep = _libraryEpisodeByVid(vid);
          if (ep != null) {
            remotePlayback = {
              'fileId': pbFileId,
              'url': '',
              'name': (pbRemote['name'] ?? ep.title).toString(),
              'quarkPath': ep.quarkPath,
              'index': pbRemote['index'] ?? 0,
              'total': pbRemote['total'] ?? 0,
              'hongguoVid': vid,
            };
            Log.i('remote', '快照补全 红果 vid=$vid name=${pbRemote['name']}');
            notifyListeners();
          }
        }
        return;
      }
      final curQp = (remotePlayback['quarkPath'] ?? '').toString();
      final curUrl = (remotePlayback['url'] ?? '').toString();
      // 为空 → 必须补（后进房的人全靠这条）。
      // 路径不同 → 只在手上没有直链时补：正在播的那一端刚收到
      // remote-playback 广播（带 url），紧接着的 room-state 快照不能把
      // 新鲜直链抹成空，否则要白换一次链、画面黑一下。
      final needFill = remotePlayback.isEmpty || (curQp != snapQp && curUrl.isEmpty);
      if (needFill) {
        remotePlayback = {
          'fileId': pbFileId,
          'url': '',
          'name': (pbRemote['name'] ?? '').toString(),
          'quarkPath': snapQp,
          'index': pbRemote['index'] ?? 0,
          'total': pbRemote['total'] ?? 0,
        };
        Log.i('remote',
            '快照补全 remote-playback name=${pbRemote['name']} '
            'qp=${snapQp.split('/').last}');
        notifyListeners();
      }
    }
  }

  Future<Map<String, dynamic>> _ack(String event, dynamic payload) async {
    if (const {'selection-vote-start', 'selection-vote-cast'}.contains(event) && !_roomEventEnvelope) {
      return {'success': false, 'code': 'UNSUPPORTED_EVENT'};
    }
    if (_localChatHistory && const {
      'openlist-config', 'openlist-list', 'openlist-subtitles', 'openlist-raw-url',
      'play-remote', 'add-remote-video',
      'select-file', 'remote-next', 'playback-ended',
    }.contains(event)) {
      return {'success': false, 'code': 'ROOM_SOURCE_REQUIRED',
        'message': '请使用当前房间片源与媒体标识'};
    }
    final s = socket;
    if (s == null || !s.connected) {
      return {'success': false, 'message': '未连接到服务器'};
    }
    final transitionEvent = const {'user-login', 'guest-login', 'room-switch',
      'room-create', 'couple-room-ensure', 'session-resume'}.contains(event);
    if (transitionEvent) {
      _transition++;
      _roomEpoch++;
      _joining = true;
      if (event == 'user-login' || event == 'guest-login') {
        final account = payload is Map ? (payload['username'] ?? '').toString() : '';
        if (account != _account) _clearRoomSession(clearIdentity: true);
      }
    } else if (_joining) {
      return {'success': false, 'message': '正在切换房间'};
    }
    final transition = _transition;
    final epoch = _roomEpoch;
    final done = Completer<Map<String, dynamic>>();
    final clock = kSmokeBuild && transitionEvent ? (Stopwatch()..start()) : null;
    if (clock != null) Log.event(Diag.roomRequest, id: transition, action: event);
    final outgoing = const {'user-login', 'guest-login', 'session-resume'}.contains(event) && payload is Map
        ? {...payload, 'clientCapabilities': {'roomEventEnvelope': 1}}
        : payload;
    s.emitWithAck(event, _roomPayload(event, outgoing), ack: (raw) {
      if (done.isCompleted) return;
      if (!identical(s, socket) || !s.connected || transition != _transition ||
          (!transitionEvent && epoch != _roomEpoch)) {
        done.complete({'success': false, '_stale': true, 'message': '会话已变更'});
        return;
      }
      final response = _asMap(raw);
      if (response['success'] == true &&
          (response['chatHistoryMode'] == 'local' || response['roomEventEnvelope'] == 1)) {
        final room = _asMap(response['roomState'] ?? response['room']);
        if (_roomId(room).isEmpty ||
            (response['generation'] ?? room['generation']) is! int) {
          response['success'] = false;
          response['message'] = '房间身份不完整';
        }
      }
      if (transitionEvent) {
        _joining = false;
        final coldResume = event == 'session-resume' && _account.isEmpty;
        final user = response['user'];
        final resumedName = user is Map ? user['username'] : null;
        if (coldResume && response['success'] == true &&
            (resumedName is! String || resumedName.isEmpty ||
             response['chatHistoryMode'] != 'local' ||
             response['token'] is! String || response['token'] == '' ||
             payload['token'] != _rememberedToken)) {
          done.complete({'success': false, 'message': '无法确认会话身份'});
          return;
        }
        if (response['success'] == true) {
          final account = (event == 'user-login' || event == 'guest-login') && payload is Map
              ? payload['username']?.toString() : coldResume ? resumedName as String : null;
          _acceptRoomAck(response, account);
          if (response['chatHistoryMode'] == 'local' && response['token'] is String) {
            _resumeToken = response['token'] as String;
            _resumeServer = baseUrl;
          }
        }
      }
      done.complete(response);
    });
    var timedOut = false;
    final result = await done.future.timeout(const Duration(seconds: 20),
        onTimeout: () {
          timedOut = true;
          if (transition == _transition && transitionEvent) {
            _joining = false;
            _transition++;
          }
          return {'success': false, 'message': '服务器无响应'};
        });
    if (clock != null) {
      Log.event(Diag.roomResponse, id: transition, action: event, ms: clock.elapsedMilliseconds,
          code: timedOut ? 'TIMEOUT' : result['_stale'] == true ? 'STALE_REQUEST'
              : result['success'] == true ? 'OK' : result['code'] ?? 'FAILED');
    }
    return result;
  }

  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
    String roomId = '',
    String roomPassword = '',
  }) async {
    lastRoomId = _prefs?.getString(_lastRoomKey(username)) ?? '';
    busy = true;
    lastError = null;
    lastLoginCode = '';
    lastRetryAfterSeconds = 0;
    notifyListeners();
    Log.i('login', 'user-login requested');
    final resp = await _ack('user-login', {
      'username': username,
      'password': password,
      'roomId': roomId.toUpperCase(),
      'roomPassword': roomPassword,
      ..._deviceLoginPayload,
      'foreground': _foreground,
      'inRoom': _inRoom,
    });
    Log.i('login',
        'ack success=${resp['success']}');
    busy = false;
    if (resp['success'] == true) {
      final tok = resp['token'];
      if (tok is String && tok.isNotEmpty) {
        sessionToken = tok;
        if (!kRemoteSmoke) unawaited(_prefs?.setString('session_token', tok));
      }
      final user = resp['user'] ?? resp['account'];
      if (user is Map) me = _asMap(user);
      final rs = resp['roomState'] ?? resp['room'];
      if (rs is Map) {
        roomState = _asMap(rs);
        _pullFromRoomState();
      }
      if (resp['username'] is String && me.isEmpty) {
        me = {'username': resp['username']};
      }
      if (resp['resumeHistory'] is List) {
        history = _asList(resp['resumeHistory']);
        Log.i('history', 'resumeHistory ${history.length} 条');
      }
      // 情侣一起看的共享统计：登录时一起带下来，「我们的记录」页直接用
      if (resp['coupleStats'] is Map) {
        coupleStats = _asMap(resp['coupleStats']);
      }
      _applyCoupleFields(resp);
      // 登录成功后补报一次前后台状态。
      // 服务端只在收到 client-foreground 之前默认把人当作在线，
      // 如果 App 是被系统从后台唤醒进来的，这里要把「我在前台」说清楚。
      _emitForeground();
      if (kRemoteSmoke) {
        await Future.wait([
          _saveRemoteSession(),
          if (_prefs != null) ...[
            _prefs!.remove('session_token'),
            _prefs!.remove('login_user'),
            _prefs!.remove('login_pass'),
          ],
        ]);
      }
      await saveCredentials(username, password);
      await loadFiles();
      unawaited(refreshProfile());
    } else {
      lastError = (resp['message'] ?? resp['error'] ?? '登录失败').toString();
      lastLoginCode = (resp['code'] ?? '').toString();
      lastRetryAfterSeconds =
          int.tryParse('${resp['retryAfterSeconds'] ?? 0}') ?? 0;
      Log.i('login',
          '失败 code=$lastLoginCode retryAfter=$lastRetryAfterSeconds canRequestClear=${resp['canRequestClear']}');
    }
    notifyListeners();
    return resp;
  }

  Future<Map<String, dynamic>> sendChat(String text) async {
    _ensureActiveForeground();
    final resp = await _ack('chat-message', {'text': text});
    if (resp['success'] == false) {
      lastError = (resp['message'] ?? '发送失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 发送聊天图片 / 表情包弹幕：POST /api/chat-image（服务端 multer 字段名为 image）
  /// `channel == 'danmaku'` 时服务端通过 `danmaku` 事件广播图片弹幕。
  Future<Map<String, dynamic>> sendChatImage(
    String? path, {
    Uint8List? bytes,
    String? filename,
    String channel = 'public',
    String text = '',
    String color = '',
    void Function(int sent, int total)? onProgress,
  }) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '还没有连上服务器'};
    var name = (filename ?? '').trim();
    if (name.isEmpty && path != null && path.isNotEmpty) {
      name = path.split(RegExp(r'[\\/]')).last;
    }
    if (name.isEmpty) name = '图片.jpg';
    if (!RegExp(r'\.(jpe?g|png|webp|gif)$', caseSensitive: false)
        .hasMatch(name)) {
      name = '$name.jpg';
    }
    final type = _imageMediaType(name);
    try {
      final form = FormData();
      if (channel.isNotEmpty && channel != 'public') {
        form.fields.add(MapEntry('channel', channel));
      }
      if (text.trim().isNotEmpty) {
        form.fields.add(MapEntry('text', text.trim()));
      }
      if (color.trim().isNotEmpty) {
        form.fields.add(MapEntry('color', color.trim()));
      }
      MultipartFile file;
      if (bytes != null && bytes.isNotEmpty) {
        file = MultipartFile.fromBytes(bytes,
            filename: name, contentType: type);
      } else if (path != null && path.isNotEmpty) {
        file = await MultipartFile.fromFile(path,
            filename: name, contentType: type);
      } else {
        return {'success': false, 'error': '没有读到图片内容'};
      }
      // 服务端 /api/chat-image 的 multer 字段名固定为 'image'
      form.files.add(MapEntry('image', file));
      final resp = await d.post(
        '/api/chat-image',
        data: form,
        options: Options(
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(minutes: 1),
        ),
        onSendProgress: onProgress,
      );
      final body = resp.data;
      final map = body is Map ? _asMap(body) : <String, dynamic>{};
      if (map['success'] != true) {
        lastError = (map['error'] ?? '图片发送失败（HTTP ${resp.statusCode}）')
            .toString();
        Log.i('chat',
            'sendChatImage 失败 HTTP=${resp.statusCode} channel=$channel name=$name err=$lastError');
        notifyListeners();
      }
      return map;
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = data is Map
          ? (data['error'] ?? data['message'] ?? '图片发送失败')
          : (e.message ?? '图片发送失败');
      lastError = msg.toString();
      Log.i('chat', 'sendChatImage 异常 channel=$channel name=$name err=$lastError');
      notifyListeners();
      return {'success': false, 'error': lastError};
    }
  }

  /// 发送聊天语音条：POST /api/voice（multipart 字段 voice）
  Future<Map<String, dynamic>> sendChatVoice(String filePath) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '还没有连上服务器'};
    final rawName = filePath.split(RegExp(r'[\\/]')).last;
    final name = rawName.isEmpty ? 'voice.m4a' : rawName;
    try {
      final form = FormData();
      form.files.add(MapEntry(
        'voice',
        await MultipartFile.fromFile(filePath, filename: name),
      ));
      final resp = await d.post(
        '/api/voice',
        data: form,
        options: Options(
          sendTimeout: const Duration(minutes: 1),
          receiveTimeout: const Duration(minutes: 1),
        ),
      );
      final body = resp.data;
      final map = body is Map ? _asMap(body) : <String, dynamic>{};
      if (map['success'] != true) {
        lastError = (map['error'] ?? '语音发送失败（HTTP ${resp.statusCode}）')
            .toString();
        notifyListeners();
      }
      return map;
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = data is Map
          ? (data['error'] ?? data['message'] ?? '语音发送失败')
          : (e.message ?? '语音发送失败');
      lastError = msg.toString();
      notifyListeners();
      return {'success': false, 'error': lastError};
    }
  }

  /// 读取房间最近操作历史
  Future<Map<String, dynamic>> getOperationHistory({int limit = 30}) async {
    return _ack('operation-history', {'limit': limit});
  }

  /// 回溯指定的历史操作
  Future<Map<String, dynamic>> rollbackOperation(String operationId) async {
    return _ack('rollback-operation', {'operationId': operationId});
  }

  /// 发送弹幕：emit('danmaku', {text, color})
  Future<Map<String, dynamic>> sendDanmaku(String text, {String color = '#ffffff'}) async {
    _ensureActiveForeground();
    final resp = await _ack('danmaku', {'text': text, 'color': color});
    if (resp['success'] == false) {
      lastError = (resp['message'] ?? resp['error'] ?? '弹幕发送失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 删除一条聊天记录
  Future<Map<String, dynamic>> deleteChatMessage(String messageId) async {
    final resp = await _ack('chat-delete', {'messageId': messageId});
    if (resp['success'] == true) {
      chat = chat
          .where((c) => (c['id'] ?? '').toString() != messageId)
          .toList();
      danmaku = danmaku
          .where((c) => (c['id'] ?? '').toString() != messageId)
          .toList();
      notifyListeners();
    }
    return resp;
  }

  /// 设置并同步房间自动跳过片头/片尾时长
  Future<Map<String, dynamic>> setSkipSettings({
    required bool enabled,
    required int introSeconds,
    required int outroSeconds,
  }) async {
    final next = {
      'enabled': enabled,
      'introSeconds': introSeconds.clamp(0, 3600),
      'outroSeconds': outroSeconds.clamp(0, 3600),
    };
    final resp = await _ack('room-playback-skip-settings', {
      'skipSettings': next,
    });
    if (resp['success'] == true) {
      skipSettings = resp['skipSettings'] is Map
          ? _asMap(resp['skipSettings'])
          : next;
      notifyListeners();
    }
    return resp;
  }

  final libraryUpdates = ValueNotifier<int>(0);
  final playlistChanges = ValueNotifier<int>(0);
  void Function(List<Map<String,dynamic>>)? onEpisodesRemoved;

  void replaceLibraryHistory(List<Map<String,dynamic>> rows) {
    history = [...history.where((r)=>r['libraryEpisode']!=true),...rows.reversed];
    notifyListeners();
  }

  /// 与 account-action/history-delete 的主键一致，不按文件名或片名扩大范围。
  static String historyRecordId(Map<String, dynamic> row) {
    final id = (row['id'] ?? '').toString().trim();
    if (id.isNotEmpty) return id;
    final file = (row['fileId'] ?? '').toString().trim();
    final time = (row['lastWatchTime'] ?? '').toString().trim();
    return file.isEmpty || time.isEmpty ? '' : '$file:$time';
  }

  Future<Map<String, dynamic>> deleteWatchHistory({
    List<Map<String, dynamic>> items = const [],
    bool clearAll = false,
  }) async {
    // 只操作确认时的快照。新服使用作品、单集和更新时间，旧服使用记录 ID。
    final targets = clearAll ? history : items;
    if (targets.any((e)=>e['libraryEpisode']==true)) {
      Object version(Map<String,dynamic> e)=>(e['membership'],e['roomId'],e['seriesKey'],e['episodeId'],e['lastWatchTime']);
      final existing=history.where((e)=>e['libraryEpisode']==true).map(version).toSet();
      if (targets.map(version).toSet().length!=targets.length ||
          !targets.every((e)=>e['libraryEpisode']==true && existing.contains(version(e)) &&
          e['membership']==_roomEpoch && e['roomId']==_activeRoom)) {
        return {'success':false,'error':'记录已变化，请重新选择'};
      }
      final epoch=_roomEpoch;
      final pending=List.of(targets);
      while(pending.isNotEmpty){
        final batch=pending.take(50).toList();
        final snapshot=[for(final row in batch) <String,dynamic>{
          'work':row['seriesKey'],'episodeId':row['episodeId'],'updated':row['lastWatchTime']}];
        final result=await sourceV2Post('library',body:{'op':'history-delete','items':snapshot});
        if(epoch!=_roomEpoch || result['success']!=true){
          return {'success':false,'error':'部分记录未能删除，请刷新后核对'};
        }
        final deleted=batch.map(version).toSet();
        history.removeWhere((e)=>e['libraryEpisode']==true&&deleted.contains(version(e)));
        onEpisodesRemoved?.call(snapshot);
        pending.removeRange(0,batch.length);
        notifyListeners();
      }
      return {'success':true};
    }
    final ids = targets.map(historyRecordId).toSet();
    final versions = {
      for (final row in targets)
        (historyRecordId(row), row['lastWatchTime'], row['progress']),
    };
    // 本地适配脚本会截断超过 80 字符的请求 ID，不允许误删同前缀记录。
    if (ids.isEmpty || ids.any((id) => id.isEmpty || id.length > 80)) {
      return {'success': false, 'error': '记录标识无效或过长，未删除'};
    }
    final current = history.where((row) => ids.contains(historyRecordId(row)));
    if (ids.length != targets.length || current.length != ids.length ||
        !current.every((row) => versions.contains(
          (historyRecordId(row), row['lastWatchTime'], row['progress'])))) {
      return {'success': false, 'error': '观看记录已变化，请重新选择'};
    }
    final resp = await _ack('account-action', {
      'action': 'history-delete',
      'ids': ids.toList(),
    });
    if (resp['success'] == true) {
      // 旧适配脚本即使匹配到零条也返回 success。不能把未删记录从界面抹掉。
      final count = RegExp(r'^已删除\s*(\d+)\s*条观影记录')
          .firstMatch((resp['message'] ?? '').toString())?.group(1);
      if (count != null && int.tryParse(count) != ids.length) {
        return {'success': false, 'error': '服务器删除了 $count 条，记录有变化，请重新同步后核对'};
      }
      history = history.where((row) => !versions.contains(
        (historyRecordId(row), row['lastWatchTime'], row['progress']))).toList();
      notifyListeners();
    }
    return resp;
  }

  /// 修改当前账号昵称（displayName）
  Future<Map<String, dynamic>> changeDisplayName(String displayName) async {
    final trimmed = displayName.trim();
    final resp = await _ack('account-action', {
      'action': 'change-display-name',
      'displayName': trimmed,
    });
    if (resp['success'] == true) {
      final profile = resp['profile'];
      if (profile is Map) {
        me = {...me, ..._asMap(profile)};
      } else {
        me = {...me, 'displayName': trimmed};
      }
      notifyListeners();
    }
    return resp;
  }

  /// 修改当前账号个性签名（保留既有 email / avatar / gender / age 不变）
  Future<Map<String, dynamic>> updateSignature(String signature) async {
    final trimmed = signature.trim();
    final resp = await _ack('account-action', {
      'action': 'update-profile',
      'email': (me['email'] ?? '').toString(),
      'avatar': (me['avatar'] ?? '').toString(),
      'signature': trimmed,
      'gender': (me['gender'] ?? 'private').toString(),
      'age': me['age'],
    });
    if (resp['success'] == true) {
      final profile = resp['profile'];
      if (profile is Map) {
        me = {...me, ..._asMap(profile)};
      } else {
        me = {...me, 'signature': trimmed};
      }
      notifyListeners();
    }
    return resp;
  }

  /// 修改当前账号密码；成功后刷新 sessionToken 并在「记住账号」开启时更新本地密码
  Future<Map<String, dynamic>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final resp = await _ack('account-action', {
      'action': 'change-password',
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    if (resp['success'] == true) {
      final tok = (resp['token'] ?? '').toString().trim();
      if (tok.isNotEmpty) {
        sessionToken = tok;
        if (kRemoteSmoke) {
          _resumeToken = tok;
          await _saveRemoteSession();
        } else {
          unawaited(_prefs?.setString('session_token', tok));
        }
      }
      if (rememberAccount) {
        final uname = (me['username'] ?? savedUsername).toString();
        if (uname.isNotEmpty) {
          await saveCredentials(uname, newPassword);
        }
      }
      notifyListeners();
    }
    return resp;
  }

  /// 移除单台已登录设备记录（并使其对应会话下线）
  Future<Map<String, dynamic>> removeDevice(String deviceId) async {
    final resp = await _ack('account-action', {
      'action': 'remove-device',
      'deviceId': deviceId,
    });
    if (resp['success'] == true) {
      final profile = resp['profile'];
      if (profile is Map) {
        me = {...me, ..._asMap(profile)};
      }
      notifyListeners();
    }
    return resp;
  }

  /// 撤销除当前设备外其他已登录设备的授权
  Future<Map<String, dynamic>> revokeOtherDevices() async {
    final raw = me['devices'];
    final list = raw is List ? raw.whereType<Map>() : const <Map>[];
    final ids = <String>[];
    for (final d in list) {
      final id = (d['id'] ?? '').toString().trim();
      if (d['current'] == true ||
          (clientDeviceId.isNotEmpty && id == clientDeviceId)) {
        continue;
      }
      if (id.isNotEmpty) ids.add(id);
    }
    if (ids.isEmpty) {
      return {'success': false, 'error': '没有其他可踢出的设备'};
    }
    final resp = await _ack('account-action', {
      'action': 'revoke-devices',
      'deviceIds': ids,
    });
    if (resp['success'] == true) {
      final profile = resp['profile'];
      if (profile is Map) {
        me = {...me, ..._asMap(profile)};
      }
      notifyListeners();
    }
    return resp;
  }

  /// 撤回当前影片最近一次播放改动
  Future<Map<String, dynamic>> undoPlaybackChange() async {
    final id = (lastUndoablePlaybackChange?['id'] ?? '').toString();
    if (id.isEmpty) {
      return {'success': false, 'error': '暂无可撤回的播放操作'};
    }
    final resp = await _ack('undo-playback-change', {'changeId': id});
    if (resp['success'] == true) {
      lastUndoablePlaybackChange = null;
      notifyListeners();
    }
    return resp;
  }

  /// 切房间用 room-switch，不要用 login 重发空密码（服务端会直接拒）
  Future<Map<String, dynamic>> requestRegistrationCode({required String username, required String email}) =>
      _ack('registration-email-code-request', {'username': username, 'email': email});

  Future<Map<String, dynamic>> registerAccount({required String username, required String email,
      required String password, required String emailVerificationCode, String? registrationCode}) =>
      _ack('user-register', {'username': username, 'email': email, 'password': password,
        'emailVerificationCode': emailVerificationCode,
        if (registrationCode != null) 'inviteCode': registrationCode});

  Future<Map<String, dynamic>> joinRoomByCode(String inviteCode) =>
      switchRoom('', inviteCode: inviteCode);

  Future<Map<String, dynamic>> shareRoom() => _ack('room-share', {});

  Future<Map<String, dynamic>> switchRoom(String roomId, {String roomPassword = '', String? inviteCode}) async {
    _ensureActiveForeground();
    busy = true;
    lastError = null;
    notifyListeners();
    final prevRoomId =
        (roomState['id'] ?? roomState['roomId'] ?? '').toString().toUpperCase();
    final resp = await _ack('room-switch', {
      if (roomId.isNotEmpty || inviteCode == null) 'roomId': roomId.toUpperCase(),
      'roomPassword': roomPassword,
      if (inviteCode != null) 'inviteCode': inviteCode,
    });
    if (resp['_stale'] == true) return resp;
    busy = false;
    if (resp['success'] == true) {
      final rs = resp['roomState'] ?? resp['room'];
      if (rs is Map) {
        roomState = _asMap(rs);
        final nextRoomId =
            (roomState['id'] ?? roomState['roomId'] ?? roomId)
                .toString()
                .toUpperCase();
        if (prevRoomId != nextRoomId) {
          remotePlayback = {};
          lastUndoablePlaybackChange = null;
        }
        _pullFromRoomState();
      }
      await _rememberLastRoom();
      await loadFiles();
    } else {
      lastError = (resp['message'] ?? resp['error'] ?? '进不去这个房间').toString();
      // 房间已被服务端删除/存档：本地不能继续挂着这个幽灵房间。
      //
      // 之前的行为：room-switch 失败只写 lastError，roomState 原封不动，
      // 于是界面上还显示着一个早已不存在的房间——片库永远 0 项、
      // 所有房间操作全部失败，用户看到的就是「房间已删除但还在」。
      final gone = _roomGoneError(lastError ?? '');
      if (gone) {
        Log.i('room', 'room $roomId 已不存在（$lastError），清理本地房间状态');
        _clearRoomSession();
        unawaited(_syncRoomProtection(false));
        if (lastRoomId.toUpperCase() == roomId.toUpperCase()) {
          await clearLastRoom();
        }
      }
    }
    notifyListeners();
    return resp;
  }

  /// 判断 room-switch 的失败原因是不是「房间真的没了」
  static bool _roomGoneError(String msg) {
    final m = msg.toLowerCase();
    return m.contains('不存在') ||
        m.contains('已删除') ||
        m.contains('已解散') ||
        m.contains('已存档') ||
        m.contains('not found') ||
        m.contains('room_not_found');
  }

  /// 房间媒体库（GET /api/files 直接返回数组）
  Future<void> loadFiles() async {
    final d = dio;
    final epoch = _roomEpoch;
    if (d == null || _joining) {
      filesDebug = '没有建立 HTTP 会话';
      return;
    }
    try {
      final r = await d.get('/api/files');
      if (epoch != _roomEpoch || !identical(d, dio)) return;
      final body = r.data;
      if (body is List) {
        files = _asList(body);
        filesDebug = 'HTTP ${r.statusCode} · ${files.length} 项';
      } else if (body is Map && body['files'] is List) {
        files = _asList(body['files']);
        filesDebug = 'HTTP ${r.statusCode} · ${files.length} 项';
      } else if (body is Map) {
        files = [];
        filesDebug = 'HTTP ${r.statusCode} · ${body['error'] ?? '返回了对象'}';
      } else {
        files = [];
        filesDebug = 'HTTP ${r.statusCode} · 未知返回 ${body.runtimeType}';
      }
      notifyListeners();
    } on DioException catch (e) {
      if (epoch != _roomEpoch || !identical(d, dio)) return;
      filesDebug =
          'HTTP ${e.response?.statusCode ?? '-'} · ${e.response?.data is Map ? (e.response!.data['error'] ?? '') : e.message}';
      Log.e('files', e);
      notifyListeners();
    } catch (e) {
      if (epoch != _roomEpoch || !identical(d, dio)) return;
      filesDebug = '异常：$e';
      Log.e('files', e);
      notifyListeners();
    }
    Log.i('files', 'GET /api/files → $filesDebug');
  }

  List<Map<String, dynamic>> get playableFiles => files
      .where((f) => (f['category'] ?? '') == 'video' || (f['mimeType'] ?? '').toString().startsWith('video/'))
      .toList();

  Map<String, dynamic>? fileById(dynamic id) {
    final key = (id ?? '').toString();
    if (key.isEmpty) return null;
    for (final f in files) {
      if ((f['id'] ?? '').toString() == key) return f;
    }
    return null;
  }

  /// /media/xxx 这类相对路径补成绝对地址；远程直链原样返回
  String absoluteUrl(String path) {
    if (path.isEmpty) return '';
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    return '$baseUrl$path';
  }

  /// 建房：room-create { roomName, roomPassword, customRoomId, maxUsers }
  Future<Map<String, dynamic>> createRoom({
    required String roomName,
    String customRoomId = '',
    int maxUsers = 8,
    String? inviteCode,
    String? roomType,
  }) async {
    busy = true;
    lastError = null;
    notifyListeners();
    final resp = await _ack('room-create', {
      'roomName': roomName,
      'customRoomId': customRoomId.trim().toUpperCase(),
      'maxUsers': maxUsers,
      if (inviteCode != null) 'inviteCode': inviteCode,
      if (roomType != null) 'roomType': roomType,
    });
    if (resp['_stale'] == true) return resp;
    busy = false;
    if (resp['success'] == true) {
      final rs = resp['roomState'] ?? resp['room'];
      if (rs is Map) {
        roomState = _asMap(rs);
        _pullFromRoomState();
      }
      if (resp['roomId'] is String) {
        roomState = {...roomState, 'id': resp['roomId']};
      }
      await loadFiles();
    } else {
      lastError = (resp['error'] ?? resp['message'] ?? '建房失败').toString();
    }
    notifyListeners();
    return resp;
  }

  Future<void> _rememberLastRoom() async {
    final id = (roomState['id'] ?? roomState['roomId'] ?? '').toString();
    if (id.isEmpty || id == lastRoomId) return;
    lastRoomId = id;
    await _prefs?.setString(_lastRoomKey(_account.isNotEmpty ? _account : savedUsername), id);
    Log.i('room', 'remember last room = $id');
  }

  /// 上次房间已失效（临时房间被删）时清掉，避免每次启动都白试一次
  Future<void> clearLastRoom() async {
    if (lastRoomId.isEmpty) return;
    Log.i('room', 'clear last room = $lastRoomId');
    lastRoomId = '';
    await _prefs?.remove(_lastRoomKey(_account.isNotEmpty ? _account : savedUsername));
  }

  /// 只恢复当前服务器与账号保存的房间，不从公开目录猜测私人房间。
  String pickFallbackRoom({String preferUsername = ''}) {
    // Never auto-select a room from the directory, including private rooms.
    return _prefs?.getString(_lastRoomKey(
        preferUsername.isNotEmpty ? preferUsername : _account)) ?? '';
  }

  Future<void> resumeLastRoom() async {
    final id = lastRoomId;
    if (id.isEmpty) return;
    final cur = (roomState['id'] ?? roomState['roomId'] ?? '').toString().toUpperCase();
    if (cur == id.toUpperCase()) return;
    Log.i('room', 'resume last room = $id (current=${cur.isEmpty ? "空" : cur})');
    final resp = await switchRoom(id);
    Log.i('room', 'resume result success=${resp['success']} err=${resp['error'] ?? ''}');
  }

  /// 添加云端直链视频（必须 https，不能是内网地址）
  /// 服务端：add-remote-video { url, name, thumbnailUrl } → 自动入队
  Future<Map<String, dynamic>> addRemoteVideo({
    required String url,
    String name = '',
    String thumbnailUrl = '',
    String quarkPath = '',
  }) async {
    final resp = await _ack('add-remote-video', {
      'url': url.trim(),
      if (name.trim().isNotEmpty) 'name': name.trim(),
      if (thumbnailUrl.trim().isNotEmpty) 'thumbnailUrl': thumbnailUrl.trim(),
      // 夸克直链带 auth_key，约 3 小时过期，不能当永久地址用。
      // 把 OpenList 路径一起存进片库，播放前用它实时换新鲜直链。
      if (quarkPath.trim().isNotEmpty) 'quarkPath': quarkPath.trim(),
    });
    if (resp['success'] == true) {
      await loadFiles();
      Log.i('remote', 'added ${name.isEmpty ? url : name}');
    } else {
      lastError = (resp['error'] ?? resp['message'] ?? '添加失败').toString();
      Log.i('remote', 'add failed: $lastError');
      notifyListeners();
    }
    return resp;
  }

  /// 记住最后停留的 OpenList 目录，供夸克片库启动页「继续上次目录」使用。
  void rememberQuarkPath(String path) {
    final p = path.trim();
    if (p.isEmpty || p == quarkPath) return;
    if (!_isOpenListPath(p)) {
      Log.i('quark', '忽略非法路径，不写入 quarkPath：$p');
      return;
    }
    quarkPath = p;
    _prefs?.setString('quark_path', p);
  }

  /// 判断是不是一个合法的 OpenList 路径。
  /// 旧版本曾把夸克网页地址（/https://pan.quark.cn/list#/list/…）当路径存下来，
  /// 这种值拿去做 /api/fs/list 必然失败，界面还会显示成一条长长的乱码。
  static bool _isOpenListPath(String p) {
    if (p.isEmpty) return false;
    if (!p.startsWith('/')) return false;
    if (p.contains('://')) return false;
    if (p.contains('#') || p.contains('?')) return false;
    return true;
  }

  /// 云端视频（sourceType=remote）
  List<Map<String, dynamic>> get remoteVideos => files
      .where((f) => (f['sourceType'] ?? '') == 'remote')
      .toList();

  /// 删除一个媒体文件（云端视频/普通文件）。
  /// 走服务端 DELETE /api/files/:id（requireSession + 上传者或管理员可删）。
  /// 成功返回 {success:true}，失败返回 {success:false, error}。
  Future<Map<String, dynamic>> removeFile(String fileId) async {
    final d = dio;
    if (d == null) {
      return {'success': false, 'error': '还没连上 SyncWatch 服务器'};
    }
    final id = fileId.trim();
    if (id.isEmpty) return {'success': false, 'error': '文件 id 为空'};
    try {
      final r = await d.delete('/api/files/$id');
      final body = r.data;
      if (body is Map && body['success'] == true) {
        // 本地同步移除，不用等 loadFiles
        files = files.where((f) => (f['id'] ?? '').toString() != id).toList();
        notifyListeners();
        Log.i('remote', 'deleted file $id');
        return {'success': true};
      }
      final err = body is Map
          ? (body['error'] ?? body['message'] ?? '删除失败（HTTP ${r.statusCode}）')
          : '删除失败（HTTP ${r.statusCode}）';
      return {'success': false, 'error': err.toString()};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final m = e.response?.data is Map
          ? (e.response!.data as Map)['error']
          : null;
      return {
        'success': false,
        'error': (m ?? '删除失败（HTTP $status）').toString(),
      };
    } catch (e) {
      Log.e('remote', e);
      return {'success': false, 'error': '删除异常：$e'};
    }
  }

  // ------------------------------------------------------------------
  // 夸克片库 / OpenList 连接（独立会话，不带 SyncWatch cookie）
  // 协议：POST /api/auth/login {username,password} → {token}
  //       POST /api/fs/list {path,page,per_page} → data.content[]
  //       POST /api/fs/get  {path} → data.raw_url（直链）
  // ------------------------------------------------------------------

  /// 设置 OpenList 连接地址并持久化（不立即连）
  void setQuarkBase(String url) {
    quarkBase = url.trim().replaceAll(RegExp(r'/+$'), '');
    _prefs?.setString('quark_base', quarkBase);
  }

  void setQuarkUser(String user) {
    quarkUser = user.trim();
    _prefs?.setString('quark_user', quarkUser);
  }

  /// 设置夸克启动目录并持久化
  void setQuarkStartPath(String path) {
    quarkStartPath = path.trim();
    _prefs?.setString('quark_start_path', quarkStartPath);
  }

  /// 预存夸克登录凭据：点「连接」时先用当前的输入落盘（即使后续登录失败也记住），
  /// 这样下次进来自动回填，不怕 OpenList 限流/离线导致丢密码。
  void prestoreQuarkLogin(String base, String user, String password) {
    quarkBase = base.trim().replaceAll(RegExp(r'/+$'), '');
    quarkUser = user.trim();
    quarkPass = password;
    _prefs?.setString('quark_base', quarkBase);
    _prefs?.setString('quark_user', quarkUser);
    _prefs?.setString('quark_pass', quarkPass);
  }

  /// 登录 OpenList。base 形如 https://dav.xxx.fnos.net
  Future<bool> quarkLogin({String? username, String? password}) async {
    if (_localChatHistory) return false;
    quarkError = '';
    final base = quarkBase;
    if (base.isEmpty) {
      quarkError = '请先填 OpenList 地址';
      notifyListeners();
      return false;
    }
    final u = (username ?? quarkUser).trim();
    final p = password ?? quarkPass;
    if (u.isEmpty) {
      quarkError = '请填 OpenList 账号';
      notifyListeners();
      return false;
    }
    if (p.isEmpty) {
      quarkError = '请填 OpenList 密码';
      notifyListeners();
      return false;
    }
    final token = await quarkConnect(base, u, p);
    if (token == null) return false;
    quarkBase = base;
    quarkUser = u;
    quarkPass = p;
    quarkToken = token;
    _prefs?.setString('quark_base', quarkBase);
    _prefs?.setString('quark_user', quarkUser);
    _prefs?.setString('quark_pass', quarkPass);
    _prefs?.setString('quark_token', quarkToken ?? '');
    // 记录历史地址（去重，新在前）
    final hist = [quarkBase, ...quarkHistory.where((e) => e != quarkBase)].take(5).toList();
    quarkHistory = hist;
    _prefs?.setStringList('quark_history', quarkHistory);
    notifyListeners();
    return true;
  }

  /// 重启 App 后自动重连 OpenList：用记住的地址/账号/密码重新登录，重建 quarkDio。
  /// 返回是否成功。token 可能已过期，所以这里总是走一次真实登录。
  Future<bool> quarkReconnect() async {
    if (quarkBase.isEmpty || quarkUser.isEmpty || quarkPass.isEmpty) {
      return false;
    }
    Log.i('quark', 'reconnect base=$quarkBase user=$quarkUser');
    var ok = await quarkLogin(username: quarkUser, password: quarkPass);
    if (ok) {
      // 登录成功顺手探一次真实挂载点，播放时用它纠正旧路径前缀
      unawaited(probeQuarkMountRoot());
      return true;
    }

    // 地址失效自动容错：NAS 的 IPv6 前缀会变（e3c:fe21 → e30:1651），
    // 一变存的旧地址就连不上。这时用服务端配置的域名重试同一个端口。
    final m = RegExp(r'^https?://\[[0-9a-fA-F:]+\]:(\d+)').firstMatch(quarkBase);
    if (m == null) return false;
    final port = m.group(1)!;
    final base = baseUrl.trim();
    final hostMatch =
        RegExp(r'^https?://([^/:\[\]]+\.[^/:\[\]]+)').firstMatch(base);
    if (hostMatch == null) return false;
    final candidate = 'http://${hostMatch.group(1)}:$port';
    if (candidate == quarkBase) return false;

    Log.i('quark', '旧 IPv6 失效，尝试域名 $candidate');
    quarkBase = candidate;
    ok = await quarkLogin(username: quarkUser, password: quarkPass);
    if (ok) {
      await _prefs?.setString('quark_base', quarkBase);
      Log.i('quark', '已自动切到域名并保存');
    }
    return ok;
  }

  /// 懒重建 quarkDio。
  ///
  /// 为什么需要：`quarkToken` 是持久化的，启动时从 prefs 恢复，
  /// 但 `quarkDio` 是内存对象，只在 quarkConnect() 里 new 过。
  /// 重启 App 后 token 在、dio 不在，quarkRawUrl/quarkList 直接 bail，
  /// 直链取不到 → 上层退化成提交 OpenList 路径 → 服务端报
  /// 「云端视频必须使用 HTTPS 直链，且不能指向本机或内网地址」。
  bool _ensureQuarkDio() {
    if (quarkDio != null) return true;
    final base = quarkBase.trim();
    if (base.isEmpty) return false;
    quarkDio = Dio(BaseOptions(
      baseUrl: base,
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 25),
      validateStatus: (_) => true,
      headers: {'User-Agent': 'SyncWe/1.0 quark'},
    ));
    Log.i('quark', 'dio 重建 base=$base token=${quarkToken != null}');
    return true;
  }

  /// 发起登录并取 token；失败返回 null
  Future<String?> quarkConnect(String base, String username, String password) async {
    if (_localChatHistory) return null;
    Log.i('quark', 'login → base=$base user=$username');
    try {
      quarkDio?.close(force: true);
      quarkDio = Dio(BaseOptions(
        baseUrl: base,
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 25),
        validateStatus: (_) => true,
        headers: {'User-Agent': 'SyncWe/1.0 quark'},
      ));
      final t0 = DateTime.now();
      final resp = await quarkDio!.post('/api/auth/login', data: {
        'username': username,
        'password': password,
      });
      final ms = DateTime.now().difference(t0).inMilliseconds;
      Log.i('quark',
          'login resp HTTP=${resp.statusCode} in ${ms}ms body=${resp.data}');
      final code = resp.data is Map ? (resp.data['code'] ?? -1) : -1;
      final token = resp.data is Map ? (resp.data['data']?['token'] ?? '') : '';
      if (code == 200 && token != null && token.toString().isNotEmpty) {
        Log.i('quark', 'login OK tokenLen=${token.toString().length}');
        return token.toString();
      }
      quarkError = _quarkErr(resp.data);
      Log.i('quark', 'login failed code=$code err=$quarkError');
      return null;
    } on DioException catch (e) {
      Log.i('quark',
          'login DioError type=${e.type} status=${e.response?.statusCode} '
          'msg=${e.message} body=${e.response?.data}');
      quarkError = _quarkDioErr(e);
      return null;
    } catch (e) {
      Log.i('quark', 'login throw $e');
      quarkError = '连不上 OpenList：$e';
      return null;
    }
  }

  String _quarkDioErr(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    if (status != null) {
      if (data is Map) {
        final msg = data['message'];
        if (msg != null && msg.toString().isNotEmpty) return msg.toString();
        final er = data['error'];
        if (er != null && er.toString().isNotEmpty) return er.toString();
      }
      return 'OpenList 返回 HTTP $status';
    }
    return switch (e.type) {
      DioExceptionType.connectionTimeout => '连接超时',
      DioExceptionType.receiveTimeout => '接收超时',
      DioExceptionType.connectionError => '连不上 OpenList（网络不通）',
      DioExceptionType.badCertificate => '证书校验失败',
      _ => '连接错误：${e.type.name}',
    };
  }

  String _quarkErr(dynamic data) {
    if (data is Map) {
      final msg = data['message'];
      if (msg != null && msg.toString().isNotEmpty) return msg.toString();
      final e = data['data']?['error'];
      if (e != null && e.toString().isNotEmpty) return e.toString();
    }
    return '登录失败';
  }

  /// 列出 OpenList 上一个目录下的内容。
  /// 注意：API 返回 data.content[]，但 OpenList 的 body 路径是「去掉 /dav 前缀」。
  /// quarkPath 应传 OpenList 的路径（如 /quark/动漫）。
  /// 拉取目录的**全部**内容（自动翻页）。
  ///
  /// OpenList 的 `/api/fs/list` 单页最多 200 条，而一季可能有 500+ 集。
  /// 之前导入目录只调了一次 quarkList，于是只拿到前 200 个文件
  /// （用户反馈的「只加载前 200 个，一共有 500 集」）。
  ///
  /// 这里循环翻页直到：
  ///   - 返回条数 < perPage（说明到底了）
  ///   - 或达到 total（OpenList 会在 data.total 里给总数）
  ///   - 或超过安全上限（防止异常时无限循环）
  /// 查询 OpenList 的存储挂载列表。
  ///
  /// 为什么需要：挂载点名字是用户自己起的（可能是 `/quark`、`/夸克`、
  /// 甚至 `/https:/pan.quark.cn/...` 这种畸形路径），不能硬编码。
  /// 从存储列表能拿到真实 mount_path，比「列根目录猜第一个文件夹」可靠——
  /// 根目录里的名字会被路径分隔符截断（`/https:/xxx` 显示成 `https:`）。
  Future<List<Map<String, dynamic>>> quarkStorages() async {
    if (_localChatHistory) return [];
    final token = quarkToken;
    if (token == null || !_ensureQuarkDio()) return [];
    try {
      final resp = await quarkDio!.get(
        '/api/admin/storage/list',
        options: Options(headers: {'Authorization': token}),
      );
      final data = resp.data is Map ? resp.data['data'] : null;
      final content = data is Map ? (data['content'] as List? ?? []) : [];
      Log.i('quark', 'storages → ${content.length} 项');
      return content.cast<Map<String, dynamic>>();
    } catch (e) {
      Log.i('quark', 'storages 失败: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> quarkListAll(
    String path, {
    int perPage = 200,
    int maxPages = 30,
  }) async {
    final all = <Map<String, dynamic>>[];
    var total = -1;
    for (var page = 1; page <= maxPages; page++) {
      final batch = await quarkList(path, page: page, perPage: perPage);
      if (batch.isEmpty) break;
      all.addAll(batch);
      if (batch.length < perPage) break;
      if (total >= 0 && all.length >= total) break;
      // 单页满额且还有下一页 → 继续
      if (page == 1) {
        // 第一次拿到 total，用于提前结束
        final t = quarkLastTotal;
        if (t > 0) total = t;
      }
    }
    Log.i('quark',
        'listAll path=$path → ${all.length} 项（total=$total, 翻了 ${(all.length / perPage).ceil()} 页）');
    return all;
  }

  /// 最近一次 quarkList 返回的目录总条数（OpenList 的 data.total）
  int quarkLastTotal = 0;

  Future<List<Map<String, dynamic>>> quarkList(String path,
      {int page = 1, int perPage = 200, bool retried = false}) async {
    if (_localChatHistory) return [];
    final token = quarkToken;
    if (token == null || !_ensureQuarkDio()) {
      // 未在本地登录 OpenList 时，走 SyncWatch 服务端代查目录，
      // 这样另一台没填 8877 凭据的手机也能自动探测挂载点与媒体前缀。
      if (connected) {
        try {
          final resp = await openlistServerList(path);
          if (resp['success'] == true) {
            final rawList = resp['files'] ??
                resp['items'] ??
                resp['entries'] ??
                resp['content'] ??
                (resp['data'] is Map ? resp['data']['content'] : null);
            if (rawList is List) {
              return [
                for (final e in rawList)
                  if (e is Map)
                    {
                      ...Map<String, dynamic>.from(e),
                      'name': (e['name'] ?? '').toString(),
                      'is_dir': e['is_dir'] == true || e['isDir'] == true,
                    },
              ];
            }
          }
        } catch (e) {
          Log.i('quark', 'server list err path=$path: $e');
        }
      }
      Log.i('quark', 'list skip: token=${token != null} base=$quarkBase');
      return [];
    }
    try {
      final t0 = DateTime.now();
      final resp = await quarkDio!.post('/api/fs/list',
          options: Options(headers: {'Authorization': token}),
          data: {'path': path, 'page': page, 'per_page': perPage});
      final ms = DateTime.now().difference(t0).inMilliseconds;
      final data = resp.data is Map ? resp.data['data'] : null;
      final content = data is Map ? (data['content'] as List? ?? []) : [];
      // 记录总数，供 quarkListAll 判断是否还要继续翻页
      if (data is Map && data['total'] != null) {
        quarkLastTotal = (data['total'] as num).toInt();
      }
      Log.i('quark',
          'list HTTP=${resp.statusCode} in ${ms}ms path=$path page=$page '
          '→ ${content.length} 项 / total=$quarkLastTotal');
      // token 失效（401 或登录错）：最多自动重登一次再试，防止无限递归
      if (!retried && content.isEmpty && isQuarkTokenInvalidResponse(resp)) {
        Log.i('quark', 'list token invalid, re-login and retry path=$path');
        if (await quarkReconnect()) {
          return await quarkList(path,
              page: page, perPage: perPage, retried: true);
        }
      }
      return content.cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      Log.i('quark',
          'list DioError status=${e.response?.statusCode} path=$path '
          'type=${e.type.name} msg=${e.message} body=${e.response?.data}');
      if (e.response?.data is Map) {
        final m = (e.response!.data as Map)['message'];
        if (m != null && m.toString().isNotEmpty) quarkError = m.toString();
        else quarkError = '列目录失败：HTTP ${e.response?.statusCode}';
      } else {
        quarkError = _quarkDioErr(e);
      }
      return [];
    } catch (e) {
      Log.i('quark', 'list throw $e path=$path');
      return [];
    }
  }

  /// 取某个文件的直链（raw_url，通常指向夸克 CDN）
  Future<String> quarkRawUrl(String path, {bool retried = false}) async {
    if (_localChatHistory) return '';
    final token = quarkToken;
    if (token == null || !_ensureQuarkDio()) {
      Log.i('quark', 'raw skip: token=${token != null} base=$quarkBase');
      return '';
    }
    try {
      final t0 = DateTime.now();
      final resp = await quarkDio!.post('/api/fs/get',
          options: Options(headers: {'Authorization': token}),
          data: {'path': path});
      final ms = DateTime.now().difference(t0).inMilliseconds;
      final data = resp.data is Map ? resp.data['data'] : null;
      final raw = data is Map ? (data['raw_url'] ?? '') : '';
      // OpenList 失败时 code!=200 且 message 里带真实原因（如 "21005 not video"）
      final code = resp.data is Map ? resp.data['code'] : null;
      final msg = resp.data is Map ? '${resp.data['message'] ?? ''}' : '';
      if (raw.toString().isEmpty && msg.isNotEmpty && msg != 'success') {
        quarkLastError = msg;
        Log.i('quark', 'raw FAIL code=$code message=$msg path=$path');
      } else if (raw.toString().isNotEmpty) {
        quarkLastError = '';
      }
      Log.i('quark', 'raw HTTP=${resp.statusCode} in ${ms}ms path=$path → ${raw}');
      // 直链特征：转码链路与原始链路域名/参数完全不同，是定位播放失败的关键
      final ru = Uri.tryParse(raw.toString());
      if (ru != null) {
        final q = ru.queryParametersAll.keys.toList()..sort();
        final marks = <String>[];
        if (ru.host.contains('pds.')) marks.add('PDS(转码)');
        if (ru.queryParameters.containsKey('callback')) marks.add('checkplay回调');
        if (ru.queryParameters.containsKey('auth_key')) marks.add('auth_key(原始)');
        if (ru.queryParameters.containsKey('x-oss-traffic-limit')) marks.add('限速');
        Log.i('quark',
            'raw-url host=${ru.host} marks=[${marks.join(",")}] qkeys=[${q.join(",")}]');
      }
      if (!retried && raw.toString().isEmpty && isQuarkTokenInvalidResponse(resp)) {
        Log.i('quark', 'raw token invalid, re-login and retry path=$path');
        if (await quarkReconnect()) {
          return await quarkRawUrl(path, retried: true);
        }
      }
      return raw.toString();
    } on DioException catch (e) {
      Log.i('quark',
          'raw DioError status=${e.response?.statusCode} path=$path '
          'type=${e.type.name} msg=${e.message}');
      return '';
    } catch (e) {
      Log.i('quark', 'raw throw $e path=$path');
      return '';
    }
  }

  /// 判断 OpenList 响应（支持 Dio Response 或 Map）是否表示 token 已失效（需重新登录）。
  static bool isQuarkTokenInvalidResponse(dynamic resp) {
    int? httpStatus;
    dynamic body = resp;
    if (resp is Response) {
      httpStatus = resp.statusCode;
      body = resp.data;
    }
    if (httpStatus == 401) return true;
    final status = body is Map ? (body['status'] ?? -1) : -1;
    final code = body is Map ? (body['code'] ?? -1) : -1;
    final msg = body is Map ? (body['message'] ?? '') : '';
    final s = msg.toString().toLowerCase();
    // Alist 系平台失效常见：HTTP 401 / code 401 / message 含 unauthorised / not login / token
    if (status == 401 || code == 401) return true;
    return s.contains('unauthorised') ||
        s.contains('unauthorized') ||
        s.contains('log in') ||
        s.contains('not login') ||
        s.contains('token');
  }

  /// 清空夸克会话
  void quarkLogout() {
    quarkToken = null;
    quarkError = '';
    _prefs?.remove('quark_token');
    quarkDio?.close(force: true);
    quarkDio = null;
    notifyListeners();
  }

  /// 通用管理操作（admin-action）。服务端有 169 个 action，这里按需调用。
  Future<Map<String, dynamic>> adminAction(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final resp = await _ack('admin-action', {'action': action, ...payload});
    Log.i('admin', '$action → success=${resp['success']} err=${resp['error'] ?? resp['message'] ?? ''}');
    if (resp['success'] == false) {
      lastError = (resp['error'] ?? resp['message'] ?? '操作失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 删除房间（管理员或房主）。成功后清掉本地房间状态。
  Future<Map<String, dynamic>> deleteRoom(String roomId) async {
    final resp = await adminAction('delete-room', {'roomId': roomId});
    if (resp['success'] == true) {
      final cur = (roomState['id'] ?? roomState['roomId'] ?? '').toString();
      if (cur.toUpperCase() == roomId.toUpperCase()) {
        roomState = {};
        users = [];
        chat = [];
        danmaku = [];
      }
      notifyListeners();
    }
    return resp;
  }

  /// 设置/清除房间封面。`coverUrl` 传空串表示清除。
  ///
  /// 服务端 `set-room-cover` 只接受 http/https 图片直链（图床），
  /// 非房主或非服务器管理员会被拒绝。
  Future<Map<String, dynamic>> setRoomCover(String coverUrl, {String? roomId}) async {
    final target = (roomId ?? '').trim();
    final resp = await adminAction('set-room-cover', {
      'coverUrl': coverUrl,
      if (target.isNotEmpty) 'roomId': target,
    });
    if (resp['success'] == true) {
      final next = (resp['coverUrl'] ?? coverUrl).toString();
      final cur = (roomState['id'] ?? roomState['roomId'] ?? '').toString().toUpperCase();
      if (target.isEmpty || cur == target.toUpperCase()) {
        roomState = {...roomState, 'coverUrl': next};
      }
      notifyListeners();
    }
    return resp;
  }

  /// 房间设置：{ roomName, maxUsers, allowGuests }
  Future<Map<String, dynamic>> setRoom({
    required String roomName,
    required int maxUsers,
    required bool allowGuests,
  }) async {
    final resp = await adminAction('set-room', {
      'roomName': roomName,
      'maxUsers': maxUsers,
      'allowGuests': allowGuests,
    });
    if (resp['success'] == true) {
      roomState = {
        ...roomState,
        'name': roomName,
        'maxUsers': maxUsers,
        'allowGuests': allowGuests,
      };
      notifyListeners();
    }
    return resp;
  }

  /// 设置或关闭房间访问密码（传入空字符串表示关闭）
  Future<Map<String, dynamic>> setRoomPassword(String password) async {
    final resp = await adminAction('set-access-password', {
      'accessPassword': password,
    });
    if (resp['success'] == true) {
      roomState = {
        ...roomState,
        'passwordRequired': password.isNotEmpty,
      };
      notifyListeners();
    }
    return resp;
  }

  /// 设置或关闭当前房间进房欢迎公告
  Future<Map<String, dynamic>> setRoomEntryNotice({
    required bool enabled,
    required String title,
    required String text,
  }) async {
    return adminAction('set-room-entry-notice', {
      'scope': 'room',
      'roomId': (roomState['id'] ?? '').toString(),
      'enabled': enabled,
      'title': title.trim().isEmpty ? '进房提示' : title.trim(),
      'text': text.trim(),
    });
  }

  /// 全局滚动公告：set-marquee-notice { enabled, text }
  Future<Map<String, dynamic>> setMarquee({
    required bool enabled,
    required String text,
  }) async {
    return adminAction('set-marquee-notice', {
      'enabled': enabled,
      'loginEnabled': enabled,
      'text': text,
    });
  }

  /// 成员执法
  Future<Map<String, dynamic>> kickUser(String username) =>
      adminAction('kick-user', {'username': username});
  Future<Map<String, dynamic>> banUser(String username) =>
      adminAction('ban-user', {'username': username});

  /// 观看历史（登录响应里的 resumeHistory）
  List<Map<String, dynamic>> history = [];

  /// fileId → 片名 的本地缓存（history 里只有 id，没有名字）
  Map<String, String> fileNameCache = {};

  Future<void> cacheFileName(String fileId, String name) async {
    if (fileId.isEmpty || name.isEmpty) return;
    if (fileNameCache[fileId] == name) return;
    fileNameCache[fileId] = name;
    try {
      await _prefs?.setString('file_names', jsonEncode(fileNameCache));
    } catch (_) {}
  }

  String nameOfFile(String fileId) {
    final cached = fileNameCache[fileId];
    if (cached != null && cached.isNotEmpty) return cached;
    // 云端播放（remote:/hongguo:）的文件从来不进服务端 files 列表，
    // fileById 永远查不到 → 以前历史里全显示「影片 3f2a1b9c」。
    // 这两类必须从片库反查真实剧名。
    if (fileId.startsWith('remote:') && libraryLookup != null) {
      try {
        final hit = libraryLookup!(fileId.substring('remote:'.length));
        if (hit != null && hit.seriesTitle.isNotEmpty) {
          final n = hit.episode > 0
              ? '${hit.seriesTitle} · 第${hit.episode}集'
              : hit.seriesTitle;
          cacheFileName(fileId, n);
          return n;
        }
      } catch (_) {}
    }
    if (fileId.startsWith('hongguo:')) {
      final vid = fileId.substring('hongguo:'.length);
      final name = fileNameCache[vid];
      if (name != null && name.isNotEmpty) return name;
    }
    final live = fileById(fileId);
    final name = (live?['originalName'] ?? '').toString();
    if (name.isNotEmpty) return name;
    return fileId.length > 8 ? '影片 ${fileId.substring(0, 8)}' : '影片';
  }

  /// TMDB API Key（片库刮削用），持久化到本机
  Future<void> saveTmdbKey(String key) async {
    Scraper.tmdbApiKey = key.trim();
    await _prefs?.setString('tmdb_api_key', key.trim());
  }

  // ============================================================
  //  云端直链播放（服务端换链）
  // ============================================================

  /// 当前云端播放信息（服务端 remote-playback 广播下来的）
  Map<String, dynamic> remotePlayback = {};

  /// 当前是否在播云端直链（play-remote）
  bool get isRemotePlayback {
    final id = (playback['fileId'] ?? '').toString();
    return id.startsWith('remote:') || remotePlayback.isNotEmpty;
  }

  /// 当前房间是否处于「一起看直播」通道
  bool get isLivePlayback {
    if (_localChatHistory) {
      return !_joining && socket?.connected == true &&
          identical(socket, _authenticatedRoomSocket) && socket?.id == _authenticatedSocketId &&
          _activeRoom.isNotEmpty && roomGeneration != null &&
          _roomId(roomState) == _activeRoom &&
          (playback['fileId'] ?? '').toString().isNotEmpty && playback['isLive'] == true;
    }
    final ru = (remotePlayback['url'] ?? '').toString();
    final rq = (remotePlayback['quarkPath'] ?? '').toString();
    final fid = (playback['fileId'] ?? '').toString();
    final pbRemote = playback['remote'];
    final snapQp =
        pbRemote is Map ? (pbRemote['quarkPath'] ?? '').toString() : '';
    return LiveService.isLiveDescriptor(ru) ||
        LiveService.isLiveDescriptor(rq) ||
        LiveService.isLiveDescriptor(fid) ||
        LiveService.isLiveDescriptor(snapQp);
  }

  /// 片库反查回调。
  ///
  /// 为什么用回调而不是直接 import LibraryStore：
  /// library_meta.dart 已经 import 了 session.dart（要用 fetchLibrary/
  /// pushLibrary），session 再反向 import 就成了循环依赖，Dart 编译不过。
  /// 所以由 LibraryStore 初始化时把 findByQuarkPath 挂上来。
  LibraryLookup? libraryLookup;

  /// 片库全量反查（海报/seriesKey/整季集列表），供「我们的记录」页用。
  /// 同 libraryLookup，由 LibraryStore 初始化时挂上。
  LibraryDetailLookup? libraryDetailLookup;

  /// 按红果 vid 反查片库里的那一集，返回 {quarkPath, title}。
  /// 同 libraryLookup，由 LibraryStore 初始化时挂上（避免循环依赖）。
  ({String quarkPath, String title})? Function(String vid)? libraryVidLookup;

  ({String quarkPath, String title})? _libraryEpisodeByVid(String vid) {
    final f = libraryVidLookup;
    if (f == null) return null;
    try {
      return f(vid);
    } catch (_) {
      return null;
    }
  }

  /// 情侣一起看的共享统计（登录/资料响应里的 coupleStats）。
  /// 服务端 updateCoupleStats 在两人同房且都在播放时累计。
  Map<String, dynamic> coupleStats = {};

  // ---------- 伴侣绑定 ----------
  //
  // 两个人用的产品，不做通用好友系统。这几个字段对应服务端的
  // couplePartner / couplePartnerProfile / coupleBindRequests / coupleRoomId。

  /// 已绑定的伴侣用户名，空串表示还没绑定
  String couplePartner = '';

  /// 伴侣的资料 + 在线状态（服务端下发，含 online / roomId）
  Map<String, dynamic> couplePartnerProfile = {};

  /// 等自己确认的绑定请求（对方发起的）
  List<Map<String, dynamic>> coupleBindRequests = [];

  /// 两人的固定房间 id，空串表示还没创建
  String coupleRoomId = '';

  /// 在当前房间成员列表（users）或好友列表（me.friends）里反查伴侣的实时状态，
  /// 避免仅靠 couplePartnerProfile 快照在短暂切屏/遗漏推送时误判离线。
  Map<String, dynamic>? _partnerInCurrentRoomUsers() {
    final target = couplePartner.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final u in users) {
      final uname = (u['username'] ?? '').toString().trim().toLowerCase();
      if (uname == target) return u;
    }
    return null;
  }

  /// 伴侣当前是否在线（优先信任服务端 couplePartnerProfile 的精确前后台在线状态，
  /// 避免服务端已按后台超时标为 offline 后仍被陈旧 friends/房间快照覆盖成在线）
  bool get partnerOnline {
    final target = couplePartner.trim().toLowerCase();
    if (target.isEmpty) return false;
    if (couplePartnerProfile.containsKey('online')) {
      return couplePartnerProfile['online'] == true;
    }
    final roomUser = _partnerInCurrentRoomUsers();
    if (roomUser != null) {
      final state =
          (roomUser['connectionState'] ?? 'online').toString().toLowerCase();
      if (state != 'offline') return true;
    }
    if (me['friends'] is List) {
      for (final raw in me['friends'] as List) {
        final f = _asMap(raw);
        if ((f['username'] ?? '').toString().trim().toLowerCase() == target &&
            f['online'] == true) {
          return true;
        }
      }
    }
    return false;
  }

  // ------------------------------------------------------------
  //  前后台状态上报
  // ------------------------------------------------------------
  //
  // 为什么需要：Socket.IO 的 pingTimeout 是 120 秒，手机锁屏后 socket
  // 往往还连着。只靠连接状态判断，对方首页会一直显示「在线」，
  // 人其实早走了。所以由客户端主动告知前后台，服务端在后台 30 秒后
  // 判定离线。
  bool _foreground = true;
  bool _inRoom = false;

  /// 当前是否在前台
  bool get isForeground => _foreground;

  /// 当前是否真的打开了播放页
  bool get inRoom => _inRoom;

  /// 伴侣是否真的在播放页里（需配合 partnerOnline 和 roomId 判断）
  bool get partnerInRoom {
    if (couplePartnerProfile['inRoom'] == true) return true;
    final roomUser = _partnerInCurrentRoomUsers();
    return roomUser != null && roomUser['inRoom'] == true;
  }

  /// 服务端是否下发了 inRoom 字段（兼容老服务端）
  bool get hasPartnerInRoomFlag =>
      couplePartnerProfile.containsKey('inRoom') ||
      _partnerInCurrentRoomUsers()?.containsKey('inRoom') == true;

  /// 有主动操作（进房、发消息、心跳进度、点刷新）时确保前台状态同步恢复，防止卡死在后台态。
  void _ensureActiveForeground() {
    if (!_foreground) {
      _foreground = true;
      Log.i('presence', '交互行为自动恢复 foreground=true');
      _emitForeground();
    }
  }

  /// 由 main.dart 的生命周期回调调用
  void reportForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    Log.i('presence', '前后台切换 foreground=$foreground');
    _emitForeground();
  }

  /// 由 RoomScreen 进出时调用，区分「停在首页」和「真的进了播放页」
  void reportInRoom(bool inRoom) {
    if (inRoom && !_foreground) {
      _foreground = true;
    }
    if (_inRoom == inRoom) {
      if (inRoom) _emitForeground();
      return;
    }
    _inRoom = inRoom;
    Log.i('presence', '进出播放页 inRoom=$inRoom');
    _emitForeground();
  }

  void _emitForeground() {
    final s = socket;
    if (s == null || !s.connected) return;
    _emitRoom('client-foreground', {'foreground': _foreground, 'inRoom': _inRoom});
  }

  /// 伴侣所在的房间 id（在线时有效）
  String get partnerRoomId {
    final direct = (couplePartnerProfile['roomId'] ?? '').toString();
    if (direct.isNotEmpty) return direct;
    if (_partnerInCurrentRoomUsers() != null) {
      return (roomState['id'] ?? roomState['roomId'] ?? '').toString();
    }
    return '';
  }

  /// 伴侣的显示名
  String get partnerDisplayName {
    final n = (couplePartnerProfile['displayName'] ?? '').toString();
    return n.isEmpty ? couplePartner : n;  }

  /// 当前播放的影片标题（**已净化**）。
  ///
  /// 优先级（从高到低）：
  ///   1. 片库里刮削过的剧名（如「蜡笔小新」）—— 这是网络检索来的正规名字
  ///   2. 文件名净化结果（兜底）
  ///
  /// 为什么优先片库：文件名常常是「第二季 016 能看见未来的竹轮哦.mp4」
  /// 这种原始名字，播放页顶部显示很难看；而片库刮削后是「蜡笔小新」。
  /// 有些文件甚至没有剧集名（纯数字），这时更该用片库的。
  String get currentTitle {
    if (isLivePlayback) {
      final n = (remotePlayback['name'] ?? '').toString().trim();
      if (n.isNotEmpty) return n;
      final pb = playback['remote'];
      if (pb is Map) {
        final n2 = (pb['name'] ?? '').toString().trim();
        if (n2.isNotEmpty) return n2;
      }
      return '直播中';
    }
    if (isRemotePlayback) {
      final qp = (remotePlayback['quarkPath'] ?? '').toString();
      // 从片库反查：这个 quarkPath 属于哪部剧、哪一集
      if (qp.isNotEmpty && libraryLookup != null) {
        try {
          final hit = libraryLookup!(qp);
          if (hit != null && hit.seriesTitle.isNotEmpty) {
            if (hit.episode > 0) {
              return '${hit.seriesTitle} · 第${hit.episode}集';
            }
            return hit.seriesTitle;
          }
        } catch (_) {}
      }
      final n = (remotePlayback['name'] ?? '').toString().trim();
      if (n.isNotEmpty) return cleanDisplayTitle(n);
      final pb = playback['remote'];
      if (pb is Map) {
        final n2 = (pb['name'] ?? '').toString().trim();
        if (n2.isNotEmpty) return cleanDisplayTitle(n2);
      }
      if (qp.isNotEmpty) return cleanDisplayTitle(qp.split('/').last);
    }
    final f = fileById(playback['fileId']);
    final name = (f?['originalName'] ?? '').toString().trim();
    return name.isEmpty ? '未选片' : cleanDisplayTitle(name);
  }

  /// 播放页标题净化：去掉季号、语言标记、集号前缀和扩展名。
  ///
  /// 播放页顶部空间很小，「第二季 839 今晚大家都睡不着了.mp4」这种
  /// 只显示前十几个字就会被截断，观众看到的全是「第二季 839 今晚…」，
  /// 真正的内容反而看不到。这里压成「今晚大家都睡不着了」。
  ///
  /// 注意：**不影响片库里的集名**（那是 library_meta 的事），
  /// 只用于播放页标题这类展示场景。
  static String cleanDisplayTitle(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return s;
    // 扩展名
    final dot = s.lastIndexOf('.');
    if (dot > 0 && s.length - dot <= 6) s = s.substring(0, dot);
    // 季标记
    s = s.replaceAll(RegExp(r'第\s*[一二三四五六七八九十百\d]{1,3}\s*季'), ' ');
    s = s.replaceAll(RegExp(r'[Ss]eason\s*\d{1,2}'), ' ');
    s = s.replaceAll(RegExp(r'(?<![A-Za-z])[Ss]\d{1,2}(?![Ee\d])'), ' ');
    // 显式集标记
    s = s.replaceAll(RegExp(r'[Ss]\d{1,2}[\s._-]*[Ee][Pp]?\d{1,3}'), ' ');
    s = s.replaceAll(RegExp(r'第\s*\d{1,3}\s*[集话話期]'), ' ');
    s = s.replaceAll(RegExp(r'[Ee][Pp]\s*\d{1,3}'), ' ');
    // 语言/版本标记
    s = s.replaceAll(
        RegExp(r'(台配|国语|國語|日语|日語|粤语|粵語|英语|英語|中字|简繁|簡繁|'
            r'简体|繁体|中配|原声|原聲|双语|雙語|无删减|完整版|高清|超清|蓝光)'),
        ' ');
    // 开头的纯数字集号（「839 今晚大家…」→「今晚大家…」）
    s = s.replaceAll(RegExp(r'^\s*\d{1,4}[\s._\-、.]+'), ' ');
    // 字幕组标记
    s = s.replaceAll(RegExp(r'[\[【（(][^\]】）)]*[\]】）)]'), ' ');
    // 收尾
    s = s.replaceAll(RegExp(r'^[\s\-–—_.、]+'), '');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 清空就退回原名（避免标题栏空白）
    return s.isEmpty ? raw : s;
  }

  /// 当前播放的是播放列表里的第几个（1-based，0 表示未知）
  int get currentEpisodeIndex {
    final idx = remotePlayback['index'];
    if (idx is num) return idx.toInt() + 1;
    return 0;
  }

  /// 当前播放列表总数（0 表示未知）
  int get currentPlaylistTotal {
    final t = remotePlayback['total'];
    if (t is num) return t.toInt();
    return 0;
  }

  /// 片库重载回调。
  ///
  /// 为什么用回调而不是直接调 LibraryStore：
  /// library_meta.dart 已经 import 了 session.dart（要用 fetchLibrary/
  /// pushLibrary），session 再反向 import 就成了循环依赖，Dart 编译不过。
  /// 所以由 LibraryStore 初始化时把 reloadFromServer 挂上来。
  Future<void> Function()? libraryReloader;

  /// 让服务端播放某个云端视频。
  ///
  /// **不传直链**，只传 quarkPath。OpenList 跑在 NAS 上，服务端
  /// 用 localhost 直连就能换新鲜直链，两台手机都不用装 OpenList 凭据，
  /// 也不受各自网络位置影响。
  ///
  /// [playlist] 是整季/整部剧的集列表，服务端存下来供「下一集」用。
  /// 已知的 OpenList 真实挂载点（由 connect 页/片库探测后写入）。
  ///
  /// 为什么要缓存：2026-11-19 日志暴露了「片库路径前缀和实际挂载点不一致」
  /// 的问题——挂载点是
  ///   /https:/pan.quark.cn/list#/list/all/<id>-<name>/<id>-video
  /// 而片库路径是 /quark/...，于是换直链一律失败。
  /// 缓存下来后，播放时能自动把前缀纠正掉，不必等用户手动修复。
  String quarkMountRoot = '';

  /// 把片库里的路径纠正成「以真实挂载点为前缀」的路径。
  ///
  /// 2026-11-19 日志实测出的真实结构：
  ///   挂载点 = /https:/pan.quark.cn/list#/list/all/<id>-<name>/<id>-video
  ///   真实路径 = <挂载点>/夸克自动转存测试/video/动漫/蜡笔小新.../01.mp4
  ///   片库路径 = /动漫/蜡笔小新.../01.mp4        ← 少了中间两级！
  ///
  /// 所以光换挂载点前缀不够，还要补回缺失的中间目录。
  /// 做法：拿路径的第一段（如 `动漫`）去挂载点下**逐层找**，
  /// 找到它所在的完整前缀就记住，之后所有路径都用这个前缀。
  /// 找到的结果缓存在 [quarkMediaPrefix]，不必每条都探。
  String quarkMediaPrefix = '';

  /// 取「挂载点之下」的第一个路径段。
  ///
  /// 2026-11-19 踩过的坑：片库路径是绝对路径
  ///   /https:/pan.quark.cn/list#/.../c031d...-video/动漫/龙与虎/...
  /// 直接 split('/') 取首段得到 `https:`（挂载点自己的一部分），
  /// 于是去整个网盘里找名叫 `https:` 的目录，必然失败，
  /// 还白白打了上百个请求。
  ///
  /// 正确做法：先把挂载点前缀剥掉，剩下的 `动漫/龙与虎/...` 首段才是
  /// 真正的媒体根（`动漫`）。
  String firstSegmentUnderMount(String path) {
    var p = path.trim();
    if (p.isEmpty) return '';
    final root = quarkMountRoot.trim();
    if (root.isNotEmpty) {
      final base =
          root.endsWith('/') ? root.substring(0, root.length - 1) : root;
      if (p.startsWith('$base/')) {
        p = p.substring(base.length + 1);
      } else if (p == base) {
        return '';
      }
    }
    // 已有媒体前缀 → 跳过它，取真正的剧名段
    final prefix = quarkMediaPrefix.trim();
    if (prefix.isNotEmpty && p.startsWith('$prefix/')) {
      p = p.substring(prefix.length + 1);
    }
    return p.split('/').where((e) => e.trim().isNotEmpty).firstOrNull ?? '';
  }

  /// 保存媒体前缀（持久化，避免每次启动重探）
  Future<void> saveMediaPrefix(String prefix) async {
    quarkMediaPrefix = prefix;
    await _prefs?.setString('quark_media_prefix', prefix);
  }

  /// 在挂载点下找出 [firstSeg] 所在的完整前缀。
  ///
  /// 2026-11-19 实测确认的真实结构：
  ///   <挂载点>/夸克自动转存测试/video/动漫/蜡笔小新.../第4部.ts  ← 真实，可换直链
  ///   片库存的是 /动漫/蜡笔小新.../第4部.ts                       ← 缺中间两级
  ///
  /// 所以要在挂载点下找到「动漫」这一层，把它的父路径当前缀。
  ///
  /// 策略（快 → 慢，命中即返回）：
  ///   ① 直接挂在挂载点下
  ///   ② 已知候选组合（覆盖绝大多数网盘结构，最快命中）
  ///   ③ 挂载点下第一层逐个试
  ///   ④ 第一层的每个子目录下再试一次
  ///
  /// 找到返回前缀（不含 [firstSeg]），找不到返回空串。
  Future<String> findMediaPrefix(String firstSeg) async {
    if (_localChatHistory) return '';
    final root = quarkMountRoot.trim();
    final target = firstSeg.trim();
    if (root.isEmpty || target.isEmpty) return '';

    // ① 直接挂在挂载点下
    if ((await quarkList('$root/$target')).isNotEmpty) {
      Log.i('quark', '媒体前缀命中(直接): 无前缀');
      return '';
    }

    // ② 已知候选组合（实测命中的放最前，一次请求即中）
    final guesses = <String>[
      '夸克自动转存测试/video',
      '夸克自动转存测试/动漫',
      'video',
      'Video',
      '视频',
      '影视',
      '夸克自动转存测试',
      '转存/video',
    ];
    for (final g in guesses) {
      if ((await quarkList('$root/$g/$target')).isNotEmpty) {
        Log.i('quark', '媒体前缀命中(候选): $g');
        return g;
      }
    }

    // ③ 挂载点下第一层逐个试
    final lv1 = await quarkList(root);
    final dirs1 = lv1
        .where((e) => e['is_dir'] == true)
        .map((e) => (e['name'] ?? '').toString())
        .where((n) => n.isNotEmpty)
        .toList();
    for (final d1 in dirs1) {
      if ((await quarkList('$root/$d1/$target')).isNotEmpty) {
        Log.i('quark', '媒体前缀命中(一层): $d1');
        return d1;
      }
    }

    // ④ 第一层的子目录下再试
    for (final d1 in dirs1) {
      final lv2 = await quarkList('$root/$d1');
      final dirs2 = lv2
          .where((e) => e['is_dir'] == true)
          .map((e) => (e['name'] ?? '').toString())
          .where((n) => n.isNotEmpty)
          .toList();
      for (final d2 in dirs2) {
        if ((await quarkList('$root/$d1/$d2/$target')).isNotEmpty) {
          Log.i('quark', '媒体前缀命中(两层): $d1/$d2');
          return '$d1/$d2';
        }
      }
    }

    Log.i('quark', '媒体前缀未找到: $target（试了 ${dirs1.length} 个一级目录）');
    return '';
  }

  /// 纠正单条路径。
  ///
  /// 三种情况：
  ///   ① 已指向挂载点 + 媒体前缀 → 原样返回
  ///   ② 已指向挂载点但缺中间层 → 补上 [quarkMediaPrefix]
  ///   ③ 完全不指向挂载点 → 拼 挂载点 + 媒体前缀 + 原路径
  String normalizeQuarkPath(String path) {
    final raw = path.trim();
    if (raw.isEmpty) return raw;
    if (raw.startsWith('hongguo:')) return raw;
    final root = quarkMountRoot.trim();
    if (root.isEmpty) return raw;

    final base =
        root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    final prefix = quarkMediaPrefix.trim();
    final mid = prefix.isEmpty ? '' : '/$prefix';

    // 取出「相对媒体根」的部分
    String rel;
    if (raw.startsWith('$base/')) {
      rel = raw.substring(base.length + 1);
    } else if (raw.startsWith('/')) {
      rel = raw.substring(1);
    } else {
      rel = raw;
    }

    // 去掉已存在的媒体前缀，避免重复拼接
    if (prefix.isNotEmpty && rel.startsWith('$prefix/')) {
      rel = rel.substring(prefix.length + 1);
    }

    if (rel.isEmpty) return raw;
    return '$base$mid/$rel'.replaceAll('//', '/');
  }

  Future<void> saveMountRoot(String root) async {
    quarkMountRoot = root;
    await _prefs?.setString('quark_mount_root', root);
  }

  /// 从一条已知可播的 OpenList 完整路径里反推出挂载点与媒体前缀（供伴侣手机自动对齐）。
  void learnMountAndPrefixFromPath(String fullPath) {
    final p = fullPath.trim();
    if (p.isEmpty || p.startsWith('hongguo:')) return;
    const knownMidPrefixes = [
      '夸克自动转存测试/video',
      '夸克自动转存测试/动漫',
      '转存/video',
      'video',
      'Video',
      '视频',
      '影视',
    ];
    for (final mid in knownMidPrefixes) {
      final token = '/$mid/';
      final idx = p.indexOf(token);
      if (idx > 0) {
        final root = p.substring(0, idx);
        if (root.isNotEmpty && quarkMountRoot != root) {
          unawaited(saveMountRoot(root));
        }
        if (quarkMediaPrefix != mid) {
          unawaited(saveMediaPrefix(mid));
        }
        return;
      }
    }
    // 兜底：若路径形如 `/https:/.../xxxx-video/动漫/...`，把 `...-video` 记作挂载点
    final m = RegExp(r'^(.+?-video)(?=/|$)').firstMatch(p);
    if (m != null && quarkMountRoot.isEmpty) {
      unawaited(saveMountRoot(m.group(1)!));
    }
  }

  /// 探测并缓存 OpenList 的真实挂载点。
  ///
  /// 为什么启动就要做：片库里存的路径前缀可能是旧的（挂载点改过名），
  /// 不纠正的话每次播放都报「取不到播放直链」。
  /// 探测失败不报错，只是不纠正（走原来的路径）。
  Future<void> probeQuarkMountRoot() async {
    if (_localChatHistory) return;
    // 挂载点：优先恢复本地缓存，其次本地 storages，再次通过服务端 OpenList 根目录探测
    if (quarkMountRoot.isEmpty) {
      final savedRoot = _prefs?.getString('quark_mount_root') ?? '';
      if (savedRoot.isNotEmpty) {
        quarkMountRoot = savedRoot;
        Log.i('quark', '挂载点（持久化）=$savedRoot');
      }
    }
    if (quarkMountRoot.isEmpty) {
      try {
        final storages = await quarkStorages();
        for (final st in storages) {
          final mp = (st['mount_path'] ?? '').toString().trim();
          if (mp.isEmpty) continue;
          final status = (st['status'] ?? '').toString();
          if (status.isNotEmpty && status != 'work') continue;
          final root = mp.startsWith('/') ? mp : '/$mp';
          await saveMountRoot(root);
          Log.i('quark', '启动探测挂载点=$quarkMountRoot 驱动=${st['driver']}');
          break;
        }
      } catch (e) {
        Log.i('quark', '启动探测挂载点失败: $e');
      }
    }
    if (quarkMountRoot.isEmpty && connected) {
      try {
        final rootDirs = await quarkList('/');
        for (final it in rootDirs) {
          if (it['is_dir'] != true) continue;
          final rawPath = (it['path'] ?? '').toString().trim();
          final name = (it['name'] ?? '').toString().trim();
          final candidate = rawPath.isNotEmpty
              ? (rawPath.startsWith('/') ? rawPath : '/$rawPath')
              : (name.isNotEmpty && !name.startsWith('http') ? '/$name' : '');
          if (candidate.isNotEmpty) {
            await saveMountRoot(candidate);
            Log.i('quark', '服务端探测挂载点=$quarkMountRoot');
            break;
          }
        }
      } catch (_) {}
    }

    // 媒体前缀：优先用持久化的，没有再探
    if (quarkMediaPrefix.isEmpty) {
      final saved = _prefs?.getString('quark_media_prefix') ?? '';
      if (saved.isNotEmpty) {
        quarkMediaPrefix = saved;
        Log.i('quark', '媒体前缀（持久化）=$saved');
        return;
      }
      // 用片库第一部夸克剧的首段去探。
      // 注意：session 不能直接引用 LibraryStore（会循环依赖），
      // 所以由 main.dart 注入一个取首段的回调。
      final firstSeg = quarkFirstPathSegment?.call() ?? '';
      if (firstSeg.isNotEmpty && !firstSeg.startsWith('http')) {
        final p = await findMediaPrefix(firstSeg);
        if (p.isNotEmpty) {
          await saveMediaPrefix(p);
          Log.i('quark', '媒体前缀探测成功并保存=$p');
        }
      }
    }
  }

  /// 由 main.dart 注入：返回片库里第一部夸克剧路径的首段（如 `动漫`）。
  /// 用于探测媒体前缀，避免 session 依赖 LibraryStore。
  String Function()? quarkFirstPathSegment;

  Future<Map<String, dynamic>> playRemote({
    String quarkPath = '',
    String name = '',
    List<Map<String, dynamic>> playlist = const [],
    /// 当前集在 [playlist] 里的下标（-1 = 不知道）。
    ///
    /// 不传的话服务端会把房间状态里的 playlist 清空、index 归 0，
    /// 于是「播第 10 季，片库面板显示第 1 季」。
    int index = -1,
    /// 直接给播放直链（红果短剧等自带取流的片源用）。
    ///
    /// 服务端 play-remote 支持两种来源（见 server index.js:12048-12061）：
    ///   ① 给了 url → 直接用，不需要 quarkPath
    ///   ② 只给 quarkPath → 服务端问 OpenList 要新鲜直链
    /// 红果的直链是 https 明文 mp4，属于 ①。
    String url = '',
  }) async {
    if (_localChatHistory) return {'success': false, 'code': 'ROOM_SOURCE_REQUIRED'};
    // 播放前把路径纠正到真实挂载点，避免「取不到播放直链」。
    //
    // 2026-11-19 实测：片库路径 /动漫/xxx/01.mp4 缺了中间两级
    // 夸克自动转存测试/video，所以要先把媒体前缀探出来再纠正。
    final rawQp = quarkPath.trim();
    final isVirtualDescriptor =
        rawQp.startsWith('hongguo:') || rawQp.startsWith('live://');
    if (rawQp.isNotEmpty && !isVirtualDescriptor) {
      learnMountAndPrefixFromPath(rawQp);
      if (quarkMountRoot.isEmpty) {
        await probeQuarkMountRoot();
      }
    }
    Log.i('play', 'playRemote 入参 quarkPath=${quarkPath.isEmpty ? "(空)" : quarkPath} '
        'url=${url.isEmpty ? "(空)" : url.substring(0, url.length.clamp(0, 50))} '
        'mount=${quarkMountRoot.isEmpty ? "(未探测)" : "(已探测)"} '
        'prefix=${quarkMediaPrefix.isEmpty ? "(空)" : quarkMediaPrefix}');
    if (rawQp.isNotEmpty && !isVirtualDescriptor && quarkMediaPrefix.isEmpty) {
      final first = firstSegmentUnderMount(rawQp);
      if (first.isNotEmpty && !first.startsWith('http')) {
        final p = await findMediaPrefix(first);
        if (p.isNotEmpty) await saveMediaPrefix(p);
        Log.i('play', '探测媒体前缀 "$first" → ${p.isEmpty ? "(失败)" : p}');
      }
    }
    Future<Map<String, dynamic>> sendOnce() async {
      final fixedPath = (rawQp.isEmpty || isVirtualDescriptor)
          ? rawQp
          : normalizeQuarkPath(rawQp);
      if (fixedPath.isNotEmpty && fixedPath != rawQp) {
        Log.i('play', '路径纠正: $quarkPath → $fixedPath');
      }
      // 播放列表里的路径也要一起纠正，否则下一集/切集会失败
      final fixedList = playlist.isEmpty
          ? playlist
          : playlist
              .map((it) {
                final qp = (it['quarkPath'] ?? '').toString();
                if (qp.isEmpty) return it;
                final f = normalizeQuarkPath(qp);
                if (f == qp) return it;
                return {...it, 'quarkPath': f};
              })
              .toList();

      return _ack('play-remote', {
        if (fixedPath.isNotEmpty) 'quarkPath': fixedPath,
        if (url.trim().isNotEmpty) 'url': url.trim(),
        if (name.trim().isNotEmpty) 'name': name.trim(),
        if (fixedList.isNotEmpty) 'playlist': fixedList,
        if (fixedList.isNotEmpty && index >= 0 && index < fixedList.length)
          'index': index,
      });
    }

    var resp = await sendOnce();
    if (resp['success'] != true &&
        rawQp.isNotEmpty &&
        !rawQp.startsWith('hongguo:')) {
      final errStr = (resp['error'] ?? resp['message'] ?? '').toString();
      if (errStr.contains('直链') || errStr.contains('OpenList')) {
        final prevPrefix = quarkMediaPrefix;
        quarkMediaPrefix = '';
        final first = firstSegmentUnderMount(rawQp);
        if (first.isNotEmpty && !first.startsWith('http')) {
          final probed = await findMediaPrefix(first);
          if (probed.isNotEmpty) {
            await saveMediaPrefix(probed);
            if (probed != prevPrefix) {
              Log.i('play', '重探前缀命中 "$probed"，自动重试 play-remote');
              resp = await sendOnce();
            }
          } else if (prevPrefix.isNotEmpty) {
            quarkMediaPrefix = prevPrefix;
          }
        }
      }
    }
    if (resp['success'] != true) {
      lastError = (resp['error'] ?? resp['message'] ?? '播放失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 问服务端「下一集」是什么。播完当前集后调用。
  /// 返回 {success, quarkPath, name, season, episode, index, total}。
  Future<Map<String, dynamic>> remoteNext() async {
    return _ack('remote-next', {});
  }

  // ============================================================
  //  服务端侧 OpenList 配置（管理员）
  // ============================================================

  /// 查询服务端 OpenList 配置
  Future<Map<String, dynamic>> openlistConfigGet() async {
    return _ack('openlist-config', {'action': 'get'});
  }

  /// 保存服务端 OpenList 配置
  Future<Map<String, dynamic>> openlistConfigSet({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    return _ack('openlist-config', {
      'action': 'set',
      'baseUrl': baseUrl,
      'username': username,
      'password': password,
    });
  }

  /// 测试服务端能否连上 OpenList。
  ///
  /// [baseUrl] 传空或本机地址时，服务端会自动探测候选地址
  /// （127.0.0.1 / 容器名 / docker0 网桥…），省得用户去敲 docker inspect。
  Future<Map<String, dynamic>> openlistConfigTest({
    String baseUrl = '',
    String username = '',
    String password = '',
  }) async {
    return _ack('openlist-config', {
      'action': 'test',
      'baseUrl': baseUrl,
      'username': username,
      'password': password,
    });
  }

  /// 服务端侧列目录
  Future<Map<String, dynamic>> openlistServerList(String path) async {
    return _ack('openlist-list', {'path': path});
  }

  /// 查找云盘视频同目录下的外挂字幕（.ass/.ssa/.srt/.vtt/.sub）
  Future<List<Map<String, dynamic>>> openlistSubtitlesForVideo(
      String videoPath) async {
    final trimmed = videoPath.trim();
    if (trimmed.isEmpty) return const [];
    final fixed = normalizeQuarkPath(trimmed);
    final resp = await _ack('openlist-subtitles', {'path': fixed});
    if (resp['success'] == true && resp['files'] is List) {
      return (resp['files'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    if (quarkConnected) {
      final clean = fixed.replaceAll('\\', '/');
      final slash = clean.lastIndexOf('/');
      final dir = slash > 0 ? clean.substring(0, slash) : '/';
      final entries = await quarkList(dir);
      const exts = ['.ass', '.ssa', '.srt', '.vtt', '.sub'];
      final prefix = dir == '/' ? '' : dir.replaceFirst(RegExp(r'/+$'), '');
      return [
        for (final it in entries)
          if (it['is_dir'] != true &&
              exts.any((ext) =>
                  (it['name'] ?? '').toString().toLowerCase().endsWith(ext)))
            {
              'name': (it['name'] ?? '').toString(),
              'path': '$prefix/${(it['name'] ?? '').toString()}',
              'size': it['size'] ?? 0,
            },
      ];
    }
    return const [];
  }

  /// 获取外挂字幕的临时直链
  Future<String> openlistSubtitleUrl(String subtitlePath) async {
    final p = subtitlePath.trim();
    if (p.isEmpty) return '';
    final resp = await _ack('openlist-raw-url', {'path': p});
    final u = (resp['url'] ?? '').toString().trim();
    if (resp['success'] == true && u.isNotEmpty) return u;
    if (quarkConnected) {
      final raw = await quarkRawUrl(p);
      if (raw.isNotEmpty) {
        return raw.startsWith('http')
            ? raw
            : 'https://${Uri.parse(quarkBase).host}$raw';
      }
    }
    return '';
  }

  /// 通知服务端播放接近结尾，触发本场弹幕与聊天归档
  Future<Map<String, dynamic>> reportPlaybackEnded({
    required String fileId,
    String title = '',
    double duration = 0,
    String sessionId = '',
  }) async {
    return _ack('playback-ended', {
      'fileId': fileId,
      if (title.isNotEmpty) 'title': title,
      if (duration > 0) 'duration': duration,
      if (sessionId.isNotEmpty) 'sessionId': sessionId,
    });
  }

  /// 读取单部影片/单集的弹幕与聊天归档（fileId 为空时返回已归档列表）
  Future<Map<String, dynamic>> getMediaArchive({
    String fileId = '',
    int limit = 500,
  }) async {
    return _ack('get-media-archive', {
      if (fileId.isNotEmpty) 'fileId': fileId,
      'limit': limit,
    });
  }

  // ============================================================
  //  共享片库同步
  // ============================================================

  /// 片库是否已从服务端加载过
  bool librarySynced = false;

  /// 片库是否走服务端同步。
  ///
  /// 片库同步默认**开启**。
  ///
  /// 片库是唯一数据源：播放页的集数面板、「下一集」都靠它算。
  /// 服务端只保存「当前在播什么」（fileId/quarkPath/进度），不再保存
  /// playlist——那份被 slice(0,2000) 截断过，按季过滤会把整季丢光
  /// （用户看到「第十季 2000 集」）。
  ///
  /// 权限：只有**房主**能上传（服务端校验），其他成员只 get 同步。
  bool librarySyncEnabled = true;

  /// 当前账号是不是当前房间的房主。
  ///
  /// 用于片库上传权限：只有房主能推片库，其他人只读同步。
  bool get isRoomOwner {
    final owner = (roomState['ownerUsername'] ?? roomState['owner'] ?? '')
        .toString()
        .trim();
    final me2 = (me['username'] ?? '').toString().trim();
    if (owner.isEmpty || me2.isEmpty) return false;
    return owner.toLowerCase() == me2.toLowerCase();
  }

  /// 服务端是否支持 library-sync（老版本没有这个事件）。
  /// 探测一次就记住，避免每次都等超时。
  bool librarySyncSupported = true;

  /// 拉取服务端共享片库。
  ///
  /// **超时给得很短（5 秒）**：老服务端根本没有 library-sync 事件，
  /// emitWithAck 的 ack 永远不会回调，只能等超时。如果用默认 20 秒，
  /// 每次进片库都要白等 20 秒，片库页一直转圈。
  /// 这里 5 秒没回应就判定不支持，后续直接用本地 JSON。
  Future<Map<String, dynamic>> fetchLibrary() async {
    // 片库同步默认关闭：纯本地，不去打扰服务端
    if (!librarySyncEnabled) {
      return {'success': false, 'message': '片库同步未开启'};
    }
    if (!librarySyncSupported) {
      return {'success': false, 'message': '服务端不支持片库同步'};
    }
    final s = socket;
    if (s == null || !s.connected) {
      return {'success': false, 'message': '未连接到服务器'};
    }
    final done = Completer<Map<String, dynamic>>();
    s.emitWithAck('library-sync', {'action': 'get'}, ack: (resp) {
      if (!done.isCompleted) done.complete(_asMap(resp));
    });
    final resp = await done.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => {'success': false, 'message': '服务器无响应'},
    );
    if (resp['success'] == true) {
      librarySynced = true;
      notifyListeners();
    } else {
      // 服务端不认这个事件 → 以后别再试了，直接用本地片库
      final msg = (resp['message'] ?? resp['error'] ?? '').toString();
      if (msg.contains('无响应') || msg.contains('未连接')) {
        librarySyncSupported = false;
        Log.i('library', '服务端不支持 library-sync，改用本地片库');
      }
    }
    return resp;
  }

  /// 推送本地片库到服务端（整份覆盖）。
  /// 数据量很小（几百集约几十 KB），不做增量。
  Future<Map<String, dynamic>> pushLibrary({
    required List<Map<String, dynamic>> series,
    required List<Map<String, dynamic>> episodes,
  }) async {
    // 片库同步没开启就静默跳过，别让保存流程卡 25 秒
    if (!librarySyncEnabled) {
      return {'success': false, 'message': '片库同步未开启'};
    }
    // 老服务端不支持就静默跳过，别让保存流程卡 20 秒
    if (!librarySyncSupported) {
      return {'success': false, 'message': '服务端不支持片库同步'};
    }
    final s = socket;
    if (s == null || !s.connected) {
      return {'success': false, 'message': '未连接到服务器'};
    }
    final done = Completer<Map<String, dynamic>>();
    s.emitWithAck('library-sync', {
      'action': 'put',
      'series': series,
      'episodes': episodes,
    }, ack: (resp) {
      if (!done.isCompleted) done.complete(_asMap(resp));
    });
    final resp = await done.future.timeout(
      // 1600+ 集的片库约几百 KB，8 秒不够（日志里大量「服务器无响应」）。
      // 给 25 秒，并且批量导入已经改成只推一次，不会再有并发堆积。
      const Duration(seconds: 25),
      onTimeout: () => {'success': false, 'message': '服务器无响应'},
    );
    if (resp['success'] != true) {
      final msg = (resp['message'] ?? resp['error'] ?? '').toString();
      if (msg.contains('无响应') || msg.contains('未连接')) {
        librarySyncSupported = false;
      }
    }
    return resp;
  }

  // ============================================================
  //  SMTP 邮件服务配置（服务器级，仅管理员）
  // ============================================================

  /// 保存 SMTP 配置。
  ///
  /// QQ 邮箱参数：
  ///   host=smtp.qq.com, port=465, secure=true, useTls=true
  ///   user/fromEmail = 你的QQ邮箱
  ///   authCode = QQ邮箱「设置→账户→开启SMTP」生成的 16 位授权码（不是QQ密码）
  Future<Map<String, dynamic>> setMailSettings({
    required String host,
    required int port,
    required String user,
    required String authCode,
    required bool enabled,
    bool secure = true,
    bool useTls = true,
    String fromName = 'SyncWatch同步观影',
    String recoveryEmail = '',
  }) async {
    return adminAction('set-mail-settings', {
      'host': host.trim(),
      'port': port,
      'user': user.trim(),
      'fromEmail': user.trim(),
      'password': authCode,
      'enabled': enabled,
      'secure': secure,
      'useTls': useTls,
      'fromName': fromName.trim(),
      if (recoveryEmail.trim().isNotEmpty)
        'recoveryEmail': recoveryEmail.trim(),
    });
  }

  /// 测试 SMTP 连接（只验证能否登录，不发信）
  Future<Map<String, dynamic>> testMailConnection() async {
    return adminAction('test-mail-connection');
  }

  /// 发一封测试邮件
  Future<Map<String, dynamic>> testMailSettings(String recipient) async {
    return adminAction('test-mail-settings', {'recipient': recipient.trim()});
  }

  // ============================================================
  //  观影提醒（满 3 分钟发邮件给另一个人）
  // ============================================================

  /// 查询观影提醒配置：我的邮箱、对方账号列表、SMTP 是否就绪
  Future<Map<String, dynamic>> watchNotifyGet() async {
    return _ack('watch-notify-config', {'action': 'get'});
  }

  /// 设置我的收件邮箱
  Future<Map<String, dynamic>> watchNotifySetEmail(String email) async {
    return _ack('watch-notify-config', {
      'action': 'set-email',
      'email': email.trim(),
    });
  }

  /// 发一封测试邮件验证配置
  Future<Map<String, dynamic>> watchNotifyTest({String email = ''}) async {
    return _ack('watch-notify-config', {
      'action': 'test',
      if (email.trim().isNotEmpty) 'email': email.trim(),
    });
  }

  /// 重置当前房间的观看计时（调试用）
  Future<Map<String, dynamic>> watchNotifyResetTimer() async {
    return _ack('watch-notify-config', {'action': 'reset-timer'});
  }

  /// 手动提醒伴侣来看片（发 QQ 邮件）。
  ///
  /// 和自动提醒的区别：
  ///   · 自动：房间内连续看片满 3 分钟，服务端自己发
  ///   · 这里：用户在首页点「提醒」，立刻发一封
  Future<Map<String, dynamic>> watchNotifyPartner({
    String partner = '',
    String message = '',
  }) async {
    return _ack('watch-notify-config', {
      'action': 'notify-partner',
      if (partner.trim().isNotEmpty) 'partner': partner.trim(),
      if (message.trim().isNotEmpty) 'message': message.trim(),
    });
  }

  /// 上报观看进度（服务端无 ack，fire and forget）。
  ///
  /// 可选元数据（source/title/posterUrl/seriesKey/episode/remoteUrl/coWatch）
  /// 是给「情侣一起看」用的：远端源（红果/夸克）的 fileId 是 remote: 虚拟 id，
  /// 服务端 findFile 查不到，必须靠这些字段冗余存下剧名和海报，
  /// 否则「我们的记录」页只能显示一串 remote:xxx。
  void reportProgress(
    String fileId,
    num currentTime,
    num duration, {
    String source = '',
    String title = '',
    String posterUrl = '',
    String seriesKey = '',
    int episode = 0,
    String remoteUrl = '',
  }) {
    if (fileId.isEmpty) return;
    // 诊断：确认上报真的带了元数据。
    // 「海报不显示」排查时最需要知道的是：客户端到底传了什么给服务端。
    Log.i('progress',
        '上报 fileId=$fileId src=$source title="${title.isEmpty ? "(空)" : title}" '
        'poster=${posterUrl.isEmpty ? "(空)" : "有"} key=${seriesKey.isEmpty ? "(空)" : seriesKey} ep=$episode');
    // 本地也记一份，否则首页要等下次登录拉 resumeHistory 才能看到刚看过的片。
    // 服务端存的是权威数据，这里只是让界面即时反应。
    _touchLocalHistory(
      fileId: fileId,
      position: currentTime.toDouble(),
      duration: duration.toDouble(),
      source: source,
      title: title,
      posterUrl: posterUrl,
      seriesKey: seriesKey,
      episode: episode,
      remoteUrl: remoteUrl,
    );
    _emitRoom('watch-progress', {
      'fileId': fileId,
      'currentTime': currentTime.toDouble(),
      'duration': duration.toDouble(),
      if (source.isNotEmpty) 'source': source,
      if (title.isNotEmpty) 'title': title,
      if (posterUrl.isNotEmpty) 'posterUrl': posterUrl,
      if (seriesKey.isNotEmpty) 'seriesKey': seriesKey,
      if (episode > 0) 'episode': episode,
      if (remoteUrl.isNotEmpty) 'remoteUrl': remoteUrl,
      // coWatch 由服务端按「当前房间成员」计算，客户端不传（防伪造）
    });
  }

  /// 把这次上报写进本地 history，让首页立刻能看到。
  ///
  /// 为什么需要：`history` 原本只在登录/探活时从服务端拉 resumeHistory，
  /// 播放过程中完全不动。于是刚看完一集，首页「最近看的」还是旧的，
  /// 必须杀进程重开才更新——这就是用户说的「不记录看过的」。
  ///
  /// 规则和服务端保持一致：同一个 fileId 只保留一条，新的插到最前面。
  void _touchLocalHistory({
    required String fileId,
    required double position,
    required double duration,
    String source = '',
    String title = '',
    String posterUrl = '',
    String seriesKey = '',
    int episode = 0,
    String remoteUrl = '',
  }) {
    // 一打开就算看过，不再卡「位置 > 5 秒」。
    //
    // 以前 position < 5 直接 return：刚点开就退出的片子不进历史，
    // 用户回头找不到「我刚才点开的那个」。
    // 现在打开即入历史（进度 0）。首页「继续看」有自己的筛选
    // （0.5% < 进度 < 95%），不会因为这条 0 秒记录就乱显示。
    final now = DateTime.now().toIso8601String();
    final idx = history.indexWhere((e) => (e['fileId'] ?? '').toString() == fileId);
    final entry = <String, dynamic>{
      if (idx >= 0) ...history[idx],
      'fileId': fileId,
      'progress': position,
      'duration': duration,
      'lastWatchTime': now,
      if (source.isNotEmpty) 'source': source,
      if (title.isNotEmpty) 'title': title,
      if (posterUrl.isNotEmpty) 'posterUrl': posterUrl,
      if (seriesKey.isNotEmpty) 'seriesKey': seriesKey,
      if (episode > 0) 'episode': episode,
      if (remoteUrl.isNotEmpty) 'remoteUrl': remoteUrl,
    };
    if (idx >= 0) history.removeAt(idx);
    // 追加到末尾，和服务端 watchHistory 的顺序保持一致（旧 → 新）。
    //
    // 以前这里是 insert(0)（新在前），但服务端 resumeHistory 是 push 追加
    // （旧在前）。两套顺序混在同一个 history 列表里，首页用 .reversed 取
    // 「最近」时就时对时错：刚登录对（服务端顺序），本地刚上报过就错
    // （新记录被 reversed 排到最后）。统一成旧在前。
    history.add(entry);
    if (history.length > 200) {
      history = history.sublist(history.length - 200);
    }
    notifyListeners();
  }

  /// 看完一部剧（最后一集片尾）时上报，服务端把 seriesKey 记进 seriesFinished
  Future<Map<String, dynamic>> markSeriesFinished(String seriesKey) async {    if (seriesKey.trim().isEmpty) return {'success': false};
    return _ack('couple-series-finished', {'seriesKey': seriesKey.trim()});
  }

  // ---------- 伴侣绑定 ----------
  //
  // 这个服务端就两个人用，不做申请/确认流程：
  //   · 登录时服务端 accountProfile 会自动配对（autoPairCouple）
  //   · 需要改绑时调 coupleBindDirect，立即生效
  // 旧的两个接口（request/response）保留在服务端做兼容，客户端不再调用。

  /// 直接绑定（无确认流程），用于手动改绑
  Future<Map<String, dynamic>> coupleBindDirect(String username) async {
    final name = username.trim();
    if (name.isEmpty) return {'success': false, 'error': '请输入对方用户名'};
    final r = await _ack('couple-bind-direct', {'username': name});
    if (r['success'] == true) {
      coupleBindRequests = [];
      if (r['profile'] is Map) {
        _applyCoupleFields(_asMap(r['profile']));
      }
      notifyListeners();
    }
    return r;
  }

  /// 解除绑定
  Future<Map<String, dynamic>> coupleUnbind() async {
    final r = await _ack('couple-unbind', {});
    if (r['success'] == true) {
      couplePartner = '';
      couplePartnerProfile = {};
      coupleRoomId = '';
      if (r['profile'] is Map) {
        _applyCoupleFields(_asMap(r['profile']));
      }
      notifyListeners();
    }
    return r;
  }

  /// 确保固定房存在，返回房间 id。
  ///
  /// 服务端会复用已有房间，没有才新建——所以这个方法可以放心地
  /// 每次进首页都调，不会重复建房。
  Future<Map<String, dynamic>> ensureCoupleRoom() async {
    final r = await _ack('couple-room-ensure', {});
    if (r['success'] == true) {
      coupleRoomId = (r['roomId'] ?? '').toString();
      notifyListeners();
    }
    return r;
  }

  /// 从历史续播：先切到那个房间，再选片。
  ///
  /// 远端源（红果/夸克）的 fileId 是 hongguo:<vid> 或 remote:<quarkPath>，
  /// 服务端 files 里查不到，不能走 select-file。交给 UI 层处理：
  /// 这里把「需要远端播放」的信号放在返回值里，由 profile/couple_stats 页接。
  Future<Map<String, dynamic>> resumeFromHistory(Map<String, dynamic> item) async {
    final roomId = (item['roomId'] ?? '').toString();
    final fileId = (item['fileId'] ?? '').toString();
    if (fileId.isEmpty) return {'success': false, 'error': '记录无效'};
    if (roomId.isNotEmpty) {
      final cur = (roomState['id'] ?? '').toString().toUpperCase();
      if (cur != roomId.toUpperCase()) {
        final sw = await switchRoom(roomId);
        if (sw['success'] != true) return sw;
      }
    }
    // 远端源：直接返回条目，UI 层根据 source/fileId 决定走 _playHongguoEpisode
    // 还是 playRemote(url:)。select-file 只认服务端 files 里的本地文件。
    if (fileId.startsWith('hongguo:') || fileId.startsWith('remote:')) {
      return {'success': true, 'remote': true, 'item': item};
    }
    return selectFile(fileId);
  }

  /// 房主操作：grant-control / revoke-control / toggle-lock / volume-sync / force-sync
  Future<Map<String, dynamic>> ownerAction(
    String action, {
    String? username,
    bool? enabled,
    bool? locked,
  }) async {
    final resp = await _ack('owner-action', {
      'action': action,
      if (username != null) 'username': username,
      if (enabled != null) 'enabled': enabled,
      if (locked != null) 'locked': locked,
    });
    if (resp['success'] == true) {
      if (resp['room'] is Map) {
        roomState = _asMap(resp['room']);
      }
      if ((action == 'grant-control' || action == 'revoke-control') &&
          username != null &&
          username.isNotEmpty) {
        final granted = action == 'grant-control';
        users = [
          for (final u in users)
            if ((u['username'] ?? '').toString() == username)
              {
                ...u,
                'permissions': {
                  if (u['permissions'] is Map)
                    ..._asMap(u['permissions']),
                  'control': granted,
                  'seek': granted,
                },
              }
            else
              u,
        ];
        if (username == (me['username'] ?? savedUsername).toString()) {
          myPermissions = {
            ...myPermissions,
            'control': granted,
            'seek': granted,
          };
        }
      }
      notifyListeners();
    } else if (resp['success'] == false) {
      lastError = (resp['error'] ?? resp['message'] ?? '操作失败').toString();
      notifyListeners();
    }
    return resp;
  }

  Future<Map<String, dynamic>> forceSyncRoom() => ownerAction('force-sync');
  Future<Map<String, dynamic>> setControlLocked(bool locked) =>
      ownerAction('toggle-lock', locked: locked);
  Future<Map<String, dynamic>> setVolumeSync(bool enabled) =>
      ownerAction('volume-sync', enabled: enabled);

  /// 切换房间影院关灯/开灯状态（全员同步）
  Future<Map<String, dynamic>> toggleLights(bool on) async {
    final resp = await _ack('toggle-lights', on);
    if (resp['success'] == true) {
      roomState = {...roomState, 'lightsOn': on};
      notifyListeners();
    }
    return resp;
  }

  /// 从服务端 `publicUser` 载荷解析该成员是否拥有播放控制权。
  static bool parseMemberCanControl(
    Map<String, dynamic> u, {
    String owner = '',
    bool controlLocked = false,
  }) {
    final name = (u['username'] ?? u['name'] ?? '').toString().trim();
    final ownerNorm = owner.trim();
    if (u['isOwner'] == true ||
        u['isAdmin'] == true ||
        u['isSuperAdmin'] == true ||
        u['superAdmin'] == true ||
        (ownerNorm.isNotEmpty && name == ownerNorm)) {
      return true;
    }
    if (u['control'] == true || u['canControl'] == true) return true;
    final perms = u['permissions'];
    if (perms is Map) {
      if (perms['administrator'] == true || perms['control'] == true) {
        return true;
      }
    }
    final group = u['permissionGroup'];
    if (group is Map && group['permissions'] is Map) {
      final gp = group['permissions'] as Map;
      if (!controlLocked && gp['control'] == true) return true;
    }
    return false;
  }

  /// 解析成员信息（服务端 users-list 把权限放在 permissions / permissionGroup 下）
  List<Map<String, String>> get memberRows {
    final owner = (roomState['ownerUsername'] ?? '').toString();
    final controlLocked = roomState['controlLocked'] == true;
    final out = <Map<String, String>>[];
    for (final u in users) {
      final name = (u['username'] ?? u['name'] ?? '').toString();
      if (name.isEmpty) continue;
      final display = (u['displayName'] ?? u['nickname'] ?? name).toString();
      final canCtrl = parseMemberCanControl(
        u,
        owner: owner,
        controlLocked: controlLocked,
      );
      out.add({
        'username': name,
        'display': display,
        'avatar': avatarUrl(u['avatar'] ?? ''),
        'isOwner': (name == owner || u['isOwner'] == true).toString(),
        'canControl': canCtrl.toString(),
      });
    }
    return out;
  }

  Future<Map<String, dynamic>> selectFile(String fileId) async {
    final resp = await _ack('select-file', {'fileId': fileId});
    if (resp['success'] == false) {
      lastError = (resp['error'] ?? resp['message'] ?? '选片失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 队列：batch-add / batch-remove / set-mode
  Future<Map<String, dynamic>> queueAdd(List<String> fileIds) async {
    final resp = await _ack('queue-action', {
      'action': 'batch-add',
      'fileIds': fileIds,
    });
    if (resp['success'] == false) {
      lastError = (resp['error'] ?? '加入队列失败').toString();
      notifyListeners();
    }
    return resp;
  }

  Future<Map<String, dynamic>> queueRemove(List<String> fileIds) async {
    final resp = await _ack('queue-action', {
      'action': 'batch-remove',
      'fileIds': fileIds,
    });
    if (resp['success'] == false) {
      lastError = (resp['error'] ?? '移出队列失败').toString();
      notifyListeners();
    }
    return resp;
  }

  Future<Map<String, dynamic>> setQueueMode(String mode, {String category = ''}) async {
    final resp = await _ack('queue-action', {
      'action': 'set-mode',
      'mode': mode,
      if (category.isNotEmpty) 'category': category,
    });
    if (resp['success'] == true) {
      queueMode = mode;
      notifyListeners();
    } else {
      lastError = (resp['error'] ?? '切换播放模式失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 队列里的完整文件对象（按队列顺序）
  List<Map<String, dynamic>> get queueFiles {
    final out = <Map<String, dynamic>>[];
    for (final id in queue) {
      final f = fileById(id);
      if (f != null) out.add(f);
    }
    return out;
  }

  Future<Map<String, dynamic>> playbackCommand(
    String action, {
    double? currentTime,
    double? rate,
    String? operationId,
    String? startOperationId,
  }) async {
    if (const {'rate-start', 'rate-end'}.contains(action) && !_roomEventEnvelope) {
      return {'success': false, 'code': 'UNSUPPORTED_EVENT'};
    }
    _lastLocalPlaybackCmdAt = DateTime.now();
    final act = action.toLowerCase();
    final nowMs = _lastLocalPlaybackCmdAt!.millisecondsSinceEpoch;
    final myName = (me['username'] ?? '').toString();
    final prevPlayback = Map<String, dynamic>.from(playback);
    if (act == 'pause') {
      playback = {
        ...playback,
        'isPlaying': false,
        if (currentTime != null) 'currentTime': currentTime,
        'updatedAt': nowMs,
        if (myName.isNotEmpty) 'changedBy': myName,
      };
      notifyListeners();
    } else if (act == 'play') {
      playback = {
        ...playback,
        'isPlaying': true,
        if (currentTime != null) 'currentTime': currentTime,
        'updatedAt': nowMs,
        if (myName.isNotEmpty) 'changedBy': myName,
      };
      notifyListeners();
    } else if (act == 'seek' && currentTime != null) {
      playback = {
        ...playback,
        'currentTime': currentTime,
        'updatedAt': nowMs,
      };
    } else if ((act == 'rate' || act == 'speed' || act == 'playback-rate') &&
        rate != null) {
      playback = {
        ...playback,
        'playbackRate': rate,
        'updatedAt': nowMs,
      };
    }

    final resp = await _ack('playback-command', {
      'action': action,
      if (_roomEventEnvelope) 'operationId': operationId ?? newOperationId(),
      if (startOperationId != null) 'startOperationId': startOperationId,
      if (currentTime != null) 'currentTime': currentTime,
      if (rate != null) 'playbackRate': rate,
    });
    if (resp['success'] == true && resp['change'] is Map) {
      final afterRev = (resp['change']['afterRevision'] as num?)?.toInt();
      if (afterRev != null) {
        playback = {...playback, 'revision': afterRev};
      }
    } else if (resp['success'] == false && resp['_stale'] != true) {
      playback = prevPlayback;
      lastError = (resp['error'] ?? resp['message'] ?? '操作失败').toString();
      notifyListeners();
    }
    return resp;
  }

  /// 头像文件名 → 服务端认的 image/* Content-Type。
  /// 服务端 fileFilter 同时校验 MIME 和扩展名，缺一不可。
  static DioMediaType _imageMediaType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return DioMediaType('image', 'png');
    if (lower.endsWith('.webp')) return DioMediaType('image', 'webp');
    if (lower.endsWith('.gif')) return DioMediaType('image', 'gif');
    return DioMediaType('image', 'jpeg');
  }

  /// 我的头像：POST /api/avatar（multipart 字段名 avatar）
  /// [bytes] 优先（Android 相册返回 content:// 时 path 可能为空）；
  /// 两者都给时用 bytes。文件名必须落在 jpg/jpeg/png/webp/gif 内。
  Future<Map<String, dynamic>> uploadAvatar(
    String? path, {
    Uint8List? bytes,
    String? filename,
    void Function(int sent, int total)? onProgress,
  }) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '还没有连上服务器'};

    var name = (filename ?? '').trim();
    if (name.isEmpty && path != null && path.isNotEmpty) {
      name = path.split(RegExp(r'[\\/]')).last;
    }
    if (name.isEmpty) name = 'avatar.jpg';
    if (!RegExp(r'\.(jpe?g|png|webp|gif)$', caseSensitive: false).hasMatch(name)) {
      name = '$name.jpg';
    }
    final type = _imageMediaType(name);

    try {
      final form = FormData();
      MultipartFile file;
      if (bytes != null && bytes.isNotEmpty) {
        file = MultipartFile.fromBytes(bytes, filename: name, contentType: type);
      } else if (path != null && path.isNotEmpty) {
        file = await MultipartFile.fromFile(path,
            filename: name, contentType: type);
      } else {
        return {'success': false, 'error': '没有读到图片内容'};
      }
      form.files.add(MapEntry('avatar', file));
      final resp = await d.post(
        '/api/avatar',
        data: form,
        options: Options(
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(minutes: 1),
        ),
        onSendProgress: onProgress,
      );
      final body = resp.data;
      final map = body is Map ? _asMap(body) : <String, dynamic>{};
      if (map['success'] == true) {
        // 服务端返回 profile.avatar / avatar，同步到 me
        final profile = _asMap(map['profile']);
        final av = (profile['avatar'] ?? map['avatar'] ?? '').toString();
        if (av.isNotEmpty) {
          me['avatar'] = av;
          notifyListeners();
        }
      } else {
        lastError = (map['error'] ??
                '头像上传失败（HTTP ${resp.statusCode}）')
            .toString();
        notifyListeners();
      }
      return map;
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = data is Map
          ? (data['error'] ?? data['message'] ?? '头像上传失败')
          : (e.message ?? '头像上传失败');
      lastError = msg.toString();
      notifyListeners();
      return {'success': false, 'error': lastError};
    }
  }

  /// avatar 字段 → 可加载的完整 URL。空返回 ''（此时 UI 用首字母占位）。
  /// /avatar/:name 走 requireSession，必须带 token，否则 401 只能回退首字母。
  String avatarUrl(dynamic avatarField) {
    final av = (avatarField ?? '').toString().trim();
    if (av.isEmpty) return '';
    return mediaUrlWithToken(av);
  }

  /// 播放清晰度已废弃，恒为 auto。
  ///
  /// 曾经的 1080p/720p/360p 档位会被带进媒体 URL 的 sp 参数，
  /// 但夸克只对 auto（sp=537，带 flag=ho&cht=_0_ho）签发可用的
  /// 302 直链，其它档位返回 sp=724 且无 flag，夸克侧直接 403。
  /// 用户一旦选过 360p，这个值会被持久化，之后每次播放都 403，
  /// 表现为「加载不出视频」。所以这里强制清回 auto 并抹掉旧偏好。
  Future<void> setPlaybackQuality(String quality) async {
    if (playbackQuality == 'auto') return;
    playbackQuality = 'auto';
    await _prefs?.remove('playback_quality');
    notifyListeners();
  }

  String get playbackQualityLabel => switch (playbackQuality) {
        'original' => '原画',
        '1080p' => '1080p',
        '720p' => '720p',
        '360p' => '360p',
        _ => '自动',
      };

  /// 目标分辨率高度上限；0 表示不限（原画）
  int get playbackQualityHeight => switch (playbackQuality) {
        '1080p' => 1080,
        '720p' => 720,
        '360p' => 360,
        _ => 0,
      };

  /// 画面尺寸模式（适应/拉伸/铺满/16:9/4:3）
  VideoScaleMode videoScaleMode = VideoScaleMode.contain;

  Future<void> setVideoScaleMode(VideoScaleMode m) async {
    if (m == videoScaleMode) return;
    videoScaleMode = m;
    await _prefs?.setString('video_scale_mode', m.key);
    notifyListeners();
  }

  /// 该片源是否存在可用的 480p 兼容版
  bool smoothAvailable(Map<String, dynamic> file) {
    final c = file['compatibility'];
    if (c is! Map) return false;
    return c['required'] == true && c['ready'] == true;
  }

  /// 按当前清晰度偏好选出播放地址（服务端 publicFile 同时给了 url 与 originalUrl）。
  /// - original / 1080p / 720p / 360p：都走原片直链，分辨率由 mpv 滤镜降档
  /// - auto：优先服务端给的低码率兼容版 url，无兼容版时自动回落原片
  String mediaPathFor(Map<String, dynamic> file) {
    final original = (file['originalUrl'] ?? file['url'] ?? '').toString();
    final compatUrl = (file['url'] ?? '').toString();
    if (playbackQuality != 'auto') {
      return original.isNotEmpty ? original : compatUrl;
    }
    // 兼容版存在时 url 指向 /compatible-media/…，直接用
    if (smoothAvailable(file) && compatUrl.isNotEmpty) return compatUrl;
    return original.isNotEmpty ? original : compatUrl;
  }

  /// 我自己的头像 URL（me['avatar']）
  String get myAvatarUrl => avatarUrl(me['avatar']);

  Future<void> loadOnlineRooms() async {
    final d = dio;
    if (d == null) return;
    var changed = false;
    try {
      final r = await d.get('/api/online-rooms');
      if (!identical(d, dio)) return;
      final body = r.data;
      if (body is Map) {
        final list = body['rooms'] ?? body['items'] ?? body['list'];
        if (list is List) {
          final next = _asList(list);
          // 只有内容真变了才通知，避免定时轮询每次都触发全页重建
          changed = _roomListSignature(next) != _roomListSignature(onlineRooms);
          if (changed) onlineRooms = next;
        }
      }
    } catch (_) {}
    if (changed) notifyListeners();
  }

  /// 房间列表的内容指纹：id + 名称 + 在线人数 + 关闭/临时标记
  static String _roomListSignature(List<Map<String, dynamic>> list) {
    final parts = <String>[];
    for (final r in list) {
      parts.add('${r['id'] ?? r['roomId']}'
          '|${r['name'] ?? r['roomName']}'
          '|${r['online'] ?? r['userCount'] ?? r['memberCount']}'
          '|${r['closed']}'
          '|${r['temporary']}');
    }
    parts.sort();
    return parts.join(';');
  }

  Future<void> logout() async {
    final d = dio;
    final logoutToken = kRemoteSmoke && baseUrl == kSmokeServerUrl ? sessionToken : null;
    _transition++;
    _joining = false;
    _clearRoomSession(clearIdentity: true);
    socket?.dispose();
    socket = null;
    _cookie = null;
    if (kRemoteSmoke) await clearCredentials();
    await _prefs?.remove('session_token');
    try {
      await d?.post('/api/logout', options: logoutToken == null ? null :
          Options(followRedirects: false, headers: {'Authorization': 'Bearer $logoutToken'}));
    } catch (_) {}
    me = {};
    roomState = {};
    chat = [];
    users = [];
    files = [];
    playback = {};
    notifyListeners();
  }

  /// 媒体直链（用于 video_player，带会话 cookie）
  String mediaUrl(String storedName) => '$baseUrl/media/$storedName';
  Map<String, String> get mediaHeaders => {
        if (_cookie != null) 'Cookie': _cookie!,
        if (sessionToken != null && sessionToken!.isNotEmpty)
          'Authorization': 'Bearer $sessionToken',
      };

  bool _isServerMediaUrl(String url) {
    final server = Uri.tryParse(baseUrl);
    final target = Uri.tryParse(url);
    return server != null && target != null && server.host.isNotEmpty &&
        (server.scheme == 'http' || server.scheme == 'https') &&
        target.scheme == server.scheme && target.host == server.host &&
        target.port == server.port;
  }

  /// 本服媒体携带会话鉴权；第三方直链使用自己的签名和鉴权。
  Map<String, String> mediaHeadersFor(String path) =>
      _isServerMediaUrl(absoluteUrl(path)) ? mediaHeaders : const {};

  /// 给 video_player 用的完整地址：原生播放器带不了 Header，服务端支持
  /// /media、/compatible-media、/thumbnail 等路径用 ?syncwatch_token= 认证
  String mediaUrlWithToken(String path) {
    final u = absoluteUrl(path);
    if (u.isEmpty) return u;
    if (!_isServerMediaUrl(u)) return u;
    final tok = sessionToken;
    if (tok == null || tok.isEmpty) return u;
    final sep = u.contains('?') ? '&' : '?';
    return '$u${sep}syncwatch_token=$tok';
  }

  /// 给 WebView 同步登录态用：把 dio 维持的 cookie 摊平成键值对
  Map<String, String> get sessionCookies {
    final raw = _cookie;
    if (raw == null || raw.isEmpty) return {};
    final out = <String, String>{};
    for (final part in raw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      out[part.substring(0, idx).trim()] = part.substring(idx + 1).trim();
    }
    return out;
  }

  // ============================================================
  //  客户端诊断日志上传与管理（对接服务端 /api/client-logs）
  // ============================================================

  /// 上传当前会话诊断日志（可选附带上次会话 `sw.prev.log`），走 gzip + multipart/form-data。
  /// 成功返回 `{success: true, id, code, uploadedAt, originalBytes, compressedBytes, ...}`；
  /// 失败返回 `{success: false, error, statusCode, retryAfter}`。
  Future<Map<String, dynamic>> uploadClientLog({
    String note = '',
    bool includePrev = true,
    String source = 'settings',
    List<String> tags = const [],
  }) async {
    final d = dio;
    if (d == null || baseUrl.isEmpty) {
      return {'success': false, 'error': '尚未连接服务器'};
    }
    if (sessionToken == null || sessionToken!.isEmpty) {
      return {'success': false, 'error': '请先登录后再上传日志', 'statusCode': 401};
    }

    final curGz = await Log.readGzippedCurrent();
    if (curGz == null || curGz.isEmpty) {
      return {'success': false, 'error': '当前暂无可上传的日志内容'};
    }
    final prevGz = includePrev ? await Log.readGzippedPrev() : null;

    await UpdateService.I.ensureLoaded();
    var deviceStr = defaultTargetPlatform.name;
    try {
      const devCh = MethodChannel('top.syncwe.sw_app/device');
      final info = await devCh.invokeMapMethod<String, dynamic>('getInfo');
      if (info != null) {
        final brand = (info['brand'] ?? '').toString().trim();
        final model = (info['model'] ?? '').toString().trim();
        final rel = (info['release'] ?? '').toString().trim();
        final parts = <String>[
          if (brand.isNotEmpty) brand,
          if (model.isNotEmpty) model,
          if (rel.isNotEmpty) 'Android $rel',
        ];
        if (parts.isNotEmpty) deviceStr = parts.join(' ');
      }
    } catch (_) {}

    final appVer = UpdateService.I.currentBuild > 0
        ? '${UpdateService.I.currentVersion}+${UpdateService.I.currentBuild}'
        : UpdateService.I.currentVersion;
    final meta = <String, dynamic>{
      'appVersion': appVer,
      'platform': defaultTargetPlatform.name,
      'device': deviceStr,
      'source': source,
      if (note.trim().isNotEmpty) 'note': note.trim(),
      if (tags.isNotEmpty) 'tags': tags,
      'clientTime': DateTime.now().toIso8601String(),
    };

    try {
      final form = FormData.fromMap({
        'file': MultipartFile.fromBytes(curGz, filename: 'sw.log.gz'),
        if (prevGz != null && prevGz.isNotEmpty)
          'prevFile': MultipartFile.fromBytes(prevGz, filename: 'sw.prev.log.gz'),
        'meta': jsonEncode(meta),
      });
      final resp = await d.post<dynamic>(
        '/api/client-logs',
        data: form,
        options: Options(
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      final code = resp.statusCode ?? 0;
      final body = resp.data is Map
          ? Map<String, dynamic>.from(resp.data as Map)
          : <String, dynamic>{};
      if (code == 200 || code == 201 || body['success'] == true) {
        Log.i('log', 'uploadClientLog ok code=${body['code']} id=${body['id']}');
        return {'success': true, ...body};
      }
      final retryAfter = resp.headers.value('retry-after') ?? '';
      final errMsg = (body['error'] ?? body['message'] ?? '').toString().trim();
      String friendly;
      if (code == 401) {
        friendly = '登录状态已过期，请重新登录后再试';
      } else if (code == 413) {
        friendly = '日志文件体积超出上限（2MB）';
      } else if (code == 429) {
        friendly = retryAfter.isNotEmpty
            ? '上传过于频繁，请 $retryAfter 秒后再试'
            : '上传过于频繁，请稍后再试（10 分钟最多 5 次）';
      } else {
        friendly = errMsg.isNotEmpty ? errMsg : '上传失败（HTTP $code）';
      }
      return {
        'success': false,
        'error': friendly,
        'statusCode': code,
        if (retryAfter.isNotEmpty) 'retryAfter': retryAfter,
      };
    } catch (e) {
      Log.i('log', 'uploadClientLog exception: $e');
      return {'success': false, 'error': '网络异常，上传失败：$e'};
    }
  }

  /// 查询当前用户最近上传的诊断日志回执列表（`GET /api/client-logs/mine`）
  Future<List<Map<String, dynamic>>> fetchMyClientLogs({int limit = 10}) async {
    final d = dio;
    if (d == null || sessionToken == null || sessionToken!.isEmpty) {
      return const [];
    }
    try {
      final r = await d.get<dynamic>(
        '/api/client-logs/mine',
        queryParameters: {'limit': limit},
      );
      if ((r.statusCode ?? 0) >= 400) return const [];
      final body = r.data;
      if (body is Map) {
        final list = body['logs'] ?? body['items'] ?? body['list'] ?? body['data'];
        if (list is List) return _asList(list);
      } else if (body is List) {
        return _asList(body);
      }
    } catch (_) {}
    return const [];
  }

  /// 管理员：分页查询客户端诊断日志列表与存储统计（`GET /api/admin/client-logs`）
  Future<Map<String, dynamic>> fetchAdminClientLogs({
    int limit = 50,
    int offset = 0,
    String username = '',
    String q = '',
  }) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '尚未连接服务器'};
    try {
      final r = await d.get<dynamic>(
        '/api/admin/client-logs',
        queryParameters: {
          'limit': limit,
          'offset': offset,
          if (username.trim().isNotEmpty) 'username': username.trim(),
          if (q.trim().isNotEmpty) 'q': q.trim(),
        },
      );
      final body = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      if ((r.statusCode ?? 0) >= 400) {
        return {
          'success': false,
          'error': (body['error'] ?? body['message'] ?? 'HTTP ${r.statusCode}')
              .toString(),
        };
      }
      return {'success': true, ...body};
    } catch (e) {
      return {'success': false, 'error': '获取日志列表失败：$e'};
    }
  }

  /// 管理员：查询单条诊断日志详情与尾部内容（`idOrCode` 支持完整 id 或 6 位短回执码）
  Future<Map<String, dynamic>> fetchAdminClientLogDetail(
    String idOrCode, {
    int tail = 500,
    String q = '',
  }) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '尚未连接服务器'};
    final clean = idOrCode.trim().replaceFirst('#', '');
    if (clean.isEmpty) return {'success': false, 'error': '缺少日志标识'};
    try {
      final r = await d.get<dynamic>(
        '/api/admin/client-logs/${Uri.encodeComponent(clean)}',
        queryParameters: {
          'tail': tail,
          if (q.trim().isNotEmpty) 'q': q.trim(),
        },
      );
      final body = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      if ((r.statusCode ?? 0) >= 400) {
        return {
          'success': false,
          'error': (body['error'] ?? body['message'] ?? 'HTTP ${r.statusCode}')
              .toString(),
        };
      }
      return {'success': true, ...body};
    } catch (e) {
      return {'success': false, 'error': '读取日志详情失败：$e'};
    }
  }

  /// 管理员：删除单条诊断日志（`DELETE /api/admin/client-logs/:id`）
  Future<Map<String, dynamic>> deleteAdminClientLog(String idOrCode) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '尚未连接服务器'};
    final clean = idOrCode.trim().replaceFirst('#', '');
    if (clean.isEmpty) return {'success': false, 'error': '缺少日志标识'};
    try {
      final r = await d.delete<dynamic>(
        '/api/admin/client-logs/${Uri.encodeComponent(clean)}',
      );
      final body = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      if ((r.statusCode ?? 0) >= 400) {
        return {
          'success': false,
          'error': (body['error'] ?? body['message'] ?? 'HTTP ${r.statusCode}')
              .toString(),
        };
      }
      return {'success': true, ...body};
    } catch (e) {
      return {'success': false, 'error': '删除失败：$e'};
    }
  }

  /// 管理员：手动清理旧日志（`POST /api/admin/client-logs/cleanup`）
  Future<Map<String, dynamic>> cleanupAdminClientLogs({
    int? olderThanDays,
    bool all = false,
  }) async {
    final d = dio;
    if (d == null) return {'success': false, 'error': '尚未连接服务器'};
    try {
      final payload = <String, dynamic>{};
      if (all) {
        payload['all'] = true;
      } else if (olderThanDays != null) {
        payload['olderThanDays'] = olderThanDays;
      }
      final r = await d.post<dynamic>(
        '/api/admin/client-logs/cleanup',
        data: payload,
      );
      final body = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      if ((r.statusCode ?? 0) >= 400) {
        return {
          'success': false,
          'error': (body['error'] ?? body['message'] ?? 'HTTP ${r.statusCode}')
              .toString(),
        };
      }
      return {'success': true, ...body};
    } catch (e) {
      return {'success': false, 'error': '清理失败：$e'};
    }
  }
}


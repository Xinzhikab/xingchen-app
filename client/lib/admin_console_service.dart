import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart' show ChangeNotifier, Listenable;

import 'auth_service.dart';

class AdminAccount {
  const AdminAccount._(this.serverUrl, this.username, this._sessionToken);

  final Uri serverUrl;
  final String username;
  final String _sessionToken;

  static AdminAccount? current(AuthService auth) {
    final server = auth.adminPage;
    final username = auth.username;
    final token = auth.sessionToken;
    // AuthService exposes an HTTPS origin and a username only for account
    // sessions. Unauthenticated use has no account identity.
    if (!auth.signedIn.value ||
        auth.recovering.value ||
        server == null ||
        server.scheme != 'https' ||
        server.host.isEmpty ||
        username == null ||
        username.isEmpty ||
        token == null ||
        token.isEmpty) {
      return null;
    }
    return AdminAccount._(Uri.parse(server.origin), username, token);
  }

  @override
  bool operator ==(Object other) =>
      other is AdminAccount &&
      serverUrl == other.serverUrl &&
      username == other.username &&
      _sessionToken == other._sessionToken;

  @override
  int get hashCode => Object.hash(serverUrl, username, _sessionToken);
}

/// Watches the available auth signals and checks for changes to the plain
/// username/token fields while a settings or admin page is alive.
class AdminAccountMonitor extends ChangeNotifier {
  AdminAccountMonitor(this.auth) {
    _last = current;
    _signals = Listenable.merge([
      auth.signedIn,
      auth.recovering,
      auth.room,
      NetworkLogController.instance,
    ])..addListener(_check);
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _check());
  }

  final AuthService auth;
  late final Listenable _signals;
  late final Timer _timer;
  AdminAccount? _last;
  AdminAccount? get current => AdminAccount.current(auth);

  void _check() {
    final next = current;
    if (_last == next) return;
    _last = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer.cancel();
    _signals.removeListener(_check);
    super.dispose();
  }
}

enum AdminError implements Exception { forbidden, unavailable, invalidResponse }

enum AdminInviteKind { register, create }

class AdminConsoleService {
  const AdminConsoleService({this.client});

  final http.Client? client;

  Future<bool> isEligible(AdminAccount account) async {
    try {
      final data = await _post(
        account.serverUrl,
        'eligibility',
        account._sessionToken,
      );
      return data['isAdmin'] == true && data['username'] == account.username;
    } on AdminError {
      return false;
    }
  }

  Future<AdminSession> open(AdminAccount account) async {
    final data = await _post(
      account.serverUrl,
      'session-from-account',
      account._sessionToken,
    );
    final token = data['token'];
    if (token is! String || token.isEmpty) throw AdminError.invalidResponse;
    final expiresAt = _expiry(data['expiresAt']);
    if (data['username'] != account.username || expiresAt == null) {
      await _logout(account.serverUrl, token);
      throw AdminError.invalidResponse;
    }
    return AdminSession._(
      this,
      account.serverUrl,
      account.username,
      token,
      expiresAt,
    );
  }

  Future<void> _logout(Uri server, String token) async {
    try {
      await _post(server, 'logout', token);
    } on AdminError {
      // The local session is already gone. The server token expires on its own.
    }
  }

  Future<Map<String, dynamic>> _post(
    Uri server,
    String action,
    String token, [
    Map<String, Object?> body = const {},
  ]) async {
    final transport = client ?? http.Client();
    try {
      final request =
          http.Request('POST', server.replace(path: '/api/admin/$action'))
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            })
            ..body = jsonEncode(body);
      final response = await transport
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw AdminError.forbidden;
      }
      if (response.statusCode != 200) throw AdminError.unavailable;
      final payload = jsonDecode(utf8.decode(response.bodyBytes));
      if (payload is! Map<String, dynamic>) throw AdminError.invalidResponse;
      if (payload['success'] != true) {
        if (const {
          'FORBIDDEN',
          'UNAUTHORIZED',
          'SESSION_EXPIRED',
        }.contains(payload['error'])) {
          throw AdminError.forbidden;
        }
        throw AdminError.unavailable;
      }
      return payload;
    } on AdminError {
      rethrow;
    } catch (_) {
      // Never surface raw transport errors, headers, or response bodies.
      throw AdminError.unavailable;
    } finally {
      if (client == null) transport.close();
    }
  }
}

class AdminSession {
  AdminSession._(
    this._service,
    this._server,
    this.username,
    this._token,
    this.expiresAt,
  );

  final AdminConsoleService _service;
  final Uri _server;
  final String username;
  final DateTime expiresAt;
  String? _token;

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, Object?> body = const {},
  ]) async {
    final token = _token;
    if (token == null || !expiresAt.isAfter(DateTime.now())) {
      throw AdminError.forbidden;
    }
    return _service._post(_server, action, token, body);
  }

  Future<List<AdminUser>> accounts() async {
    final data = await _request('accounts');
    return [
      for (final row in _rows(data['accounts']))
        if (_text(row['username']) case final String name)
          AdminUser(
            name,
            _text(row['status']),
            stardust: _number(row['stardust']) ?? 0,
            checkInStreak: _number(row['checkInStreak']) ?? 0,
            totalCheckIns: _number(row['totalCheckIns']) ?? 0,
          ),
    ]..sort((a, b) {
      final order = (a.status == 'pending' ? 0 : 1).compareTo(
        b.status == 'pending' ? 0 : 1,
      );
      return order == 0 ? a.username.compareTo(b.username) : order;
    });
  }

  Future<void> grantStardust({
    required String username,
    required int delta,
    String? reason,
  }) async {
    final data = await _request('grant-stardust', {
      'username': username,
      'delta': delta,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    if (data['ok'] != true ||
        data['username'] != username ||
        data['delta'] != delta ||
        data['stardust'] is! int) {
      throw AdminError.invalidResponse;
    }
  }

  Future<void> approve(String username) async {
    await _request('approve', {'username': username});
  }

  Future<void> ban(String username) async {
    if (username == this.username) throw AdminError.forbidden;
    await _request('ban', {'username': username});
  }

  Future<List<AdminRoom>> rooms() async {
    final data = await _request('rooms');
    return [
      for (final row in _rows(data['rooms']))
        if (_text(row['id'] ?? row['roomId']) case final String id)
          AdminRoom(
            id,
            _text(row['name']),
            _text(row['owner'] ?? row['ownerUsername']),
            _number(row['memberCount']),
            _number(row['maxUsers']),
          ),
    ];
  }

  Future<void> setRoomLimit(String roomId, int maxUsers) async {
    await _request('set-room-limit', {'roomId': roomId, 'maxUsers': maxUsers});
  }

  Future<void> deleteRoom(String roomId) async {
    if (roomId.toUpperCase() == 'LOBBY') throw AdminError.forbidden;
    await _request('delete-room', {'roomId': roomId});
  }

  Future<AdminInvite> generateInvite(AdminInviteKind kind) async {
    final data = await _request('generate-invite', {'kind': kind.name});
    final code = _text(data['code']);
    final expiresAt = _expiry(data['expiresAt']);
    if (code == null || expiresAt == null) throw AdminError.invalidResponse;
    return AdminInvite(kind, code, expiresAt);
  }

  Future<AdminSiteSettings> siteSettings() async {
    final data = await _request('site-settings');
    return AdminSiteSettings(
      _text(data['siteNotice']) ?? '',
      data['maintenance'] == true,
    );
  }

  Future<void> saveSiteSettings(String notice, bool maintenance) async {
    await _request('site-settings', {
      'siteNotice': notice,
      'maintenance': maintenance,
    });
  }

  Future<List<AdminFeedback>> feedback() async {
    final data = await _request('feedback', {'op': 'list'});
    return [
      for (final row in _rows(data['items'] ?? data['feedback']))
        AdminFeedback(
          _text(row['title']) ?? '反馈',
          _text(row['description'] ?? row['message'] ?? row['content']),
        ),
    ];
  }

  Future<void> revoke() async {
    final token = _token;
    _token = null;
    if (token != null) await _service._logout(_server, token);
  }
}

class AdminUser {
  const AdminUser(
    this.username,
    this.status, {
    this.stardust = 0,
    this.checkInStreak = 0,
    this.totalCheckIns = 0,
  });
  final int stardust, checkInStreak, totalCheckIns;
  final String username;
  final String? status;
}

class AdminRoom {
  const AdminRoom(
    this.id,
    this.name,
    this.owner,
    this.memberCount,
    this.maxUsers,
  );
  final String id;
  final String? name, owner;
  final int? memberCount, maxUsers;

  bool get isLobby => id.toUpperCase() == 'LOBBY';

  String? get occupancy {
    final count = memberCount, limit = maxUsers;
    if (count != null && count >= 0) {
      return limit != null && limit > 0 ? '在线 $count / $limit' : '在线 $count 人';
    }
    return limit != null && limit > 0 ? '人数上限 $limit 人' : null;
  }
}

class AdminInvite {
  const AdminInvite(this.kind, this.code, this.expiresAt);
  final AdminInviteKind kind;
  final String code;
  final DateTime expiresAt;
}

class AdminSiteSettings {
  const AdminSiteSettings(this.notice, this.maintenance);
  final String notice;
  final bool maintenance;
}

class AdminFeedback {
  const AdminFeedback(this.title, this.description);
  final String title;
  final String? description;
}

Iterable<Map<String, dynamic>> _rows(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>() : const [];
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
int? _number(Object? value) => value is int ? value : int.tryParse('$value');

DateTime? _expiry(Object? value) {
  final timestamp = _number(value);
  if (timestamp == null || timestamp <= 0 || timestamp > 8640000000000000) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(
    timestamp < 100000000000 ? timestamp * 1000 : timestamp,
  );
}

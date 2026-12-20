import 'package:dio/dio.dart';

/// Independent administrator identity. Never writes credentials to preferences.
class SessionAdmin {
  SessionAdmin(this.server, {this.onChanged});
  final String Function() server;
  final void Function()? onChanged;
  String? _token;
  String? _origin;
  int _epoch = 0;
  int get identityRevision => _epoch;

  bool get authenticated => _token != null && _origin == server();

  void clear() {
    _epoch++;
    _token = null;
    _origin = null;
    onChanged?.call();
  }

  static bool trusted(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host)));
  }

  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
  }) async {
    clear();
    return _post('login', {
      'username': username,
      'password': password,
    }, login: true);
  }

  Future<Map<String, dynamic>> logout() async {
    final epoch = _epoch;
    try {
      return await _post('logout', {});
    } finally {
      if (epoch == _epoch) clear();
    }
  }

  Future<Map<String, dynamic>> accounts() => _post('accounts', {});
  Future<Map<String, dynamic>> rooms() => _post('rooms', {});
  Future<Map<String, dynamic>> approveAccount(String username) =>
      _post('approve', {'username': username});

  Future<Map<String, dynamic>> generateInvite(String kind) async {
    if (!const {'register', 'create'}.contains(kind)) {
      return {'success': false, 'code': 'INVALID_INVITE_KIND'};
    }
    return _post('generate-invite', {'kind': kind});
  }

  Future<Map<String, dynamic>> setRoomLimit(String roomId, int maxUsers) async {
    if (maxUsers < 1 || maxUsers > 10000) {
      return {'success': false, 'code': 'INVALID_ROOM_LIMIT'};
    }
    return _post('set-room-limit', {'roomId': roomId, 'maxUsers': maxUsers});
  }

  Future<Map<String, dynamic>> banAccount(String username) =>
      _post('ban', {'username': username});
  Future<Map<String, dynamic>> deleteRoom(String roomId) =>
      _post('delete-room', {'roomId': roomId});
  Future<Map<String, dynamic>> siteSettings({
    String? siteNotice,
    bool? maintenance,
  }) => _post('site-settings', {
    'siteNotice': ?siteNotice,
    'maintenance': ?maintenance,
  });

  Future<Map<String, dynamic>> _post(
    String action,
    Map<String, dynamic> body, {
    bool login = false,
  }) async {
    final base = server();
    if (!trusted(base) || (!login && !authenticated)) {
      clear();
      return {'success': false, 'code': 'ADMIN_AUTH_REQUIRED'};
    }
    final epoch = _epoch;
    final client = Dio(
      BaseOptions(
        baseUrl: base,
        followRedirects: false,
        validateStatus: (_) => true,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final response = await client.post(
        '/api/admin/$action',
        data: body,
        options: Options(
          headers: {if (!login) 'Authorization': 'Bearer $_token'},
        ),
      );
      if (epoch != _epoch || base != server()) {
        return {'success': false, 'code': 'STALE_REQUEST'};
      }
      final data = response.data;
      if (response.statusCode != 200 ||
          data is! Map ||
          data['success'] != true) {
        if (response.statusCode == 401 ||
            response.statusCode == 403 ||
            (data is Map &&
                const {
                  'UNAUTHORIZED',
                  'FORBIDDEN',
                  'ACCOUNT_BANNED',
                }.contains(data['code'] ?? data['error'])) ||
            response.statusCode! >= 300 && response.statusCode! < 400) {
          clear();
        }
        return {'success': false, 'code': 'ADMIN_REQUEST_REJECTED'};
      }
      if (login) {
        if (data['token'] is! String || (data['token'] as String).isEmpty) {
          return {'success': false, 'code': 'INVALID_ADMIN_RESPONSE'};
        }
        _token = data['token'] as String;
        _origin = base;
        onChanged?.call();
      }
      if (action == 'generate-invite') {
        final code = data['code'];
        final expiresAt = data['expiresAt'];
        if (code is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(code) ||
            data['kind'] != body['kind'] ||
            expiresAt is! int ||
            expiresAt <= DateTime.now().millisecondsSinceEpoch) {
          return {'success': false, 'code': 'INVALID_INVITE_RESPONSE'};
        }
        return {
          'success': true,
          'code': code,
          'kind': data['kind'],
          'expiresAt': expiresAt,
        };
      }
      return {
        'success': true,
        if (data['accounts'] is List) 'accounts': data['accounts'],
        if (data['rooms'] is List) 'rooms': data['rooms'],
        if (data['siteNotice'] is String) 'siteNotice': data['siteNotice'],
        if (data['maintenance'] is bool) 'maintenance': data['maintenance'],
      };
    } catch (_) {
      final stale = epoch != _epoch || base != server();
      if (epoch == _epoch) clear();
      return {
        'success': false,
        'code': stale ? 'STALE_REQUEST' : 'ADMIN_CONNECTION_FAILED',
      };
    } finally {
      client.close(force: true);
    }
  }
}

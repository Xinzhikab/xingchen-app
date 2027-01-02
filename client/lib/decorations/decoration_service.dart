import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'decoration_models.dart';

typedef DecorationBaseUrlProvider = FutureOr<String?> Function();
typedef DecorationAuthHeadersProvider =
    FutureOr<Map<String, String>> Function();

/// 装扮接口业务错误。[code] 为服务端 `error` 字段，网络层错误统一为 `network`。
class DecorationException implements Exception {
  const DecorationException(this.code, [this.message, this.statusCode]);

  /// 星尘余额不足。
  static const insufficientStardust = 'insufficient_stardust';
  static const alreadyCheckedIn = 'already_checked_in';
  static const alreadyOwned = 'already_owned';
  static const notOwned = 'not_owned';
  static const priceMismatch = 'price_mismatch';
  static const itemUnavailable = 'item_unavailable';
  static const unauthorized = 'unauthorized';
  static const notConfigured = 'not_configured';
  static const network = 'network';
  static const invalidResponse = 'invalid_response';

  final String code;
  final String? message;
  final int? statusCode;

  bool get isInsufficientStardust => code == insufficientStardust;
  bool get isAlreadyCheckedIn => code == alreadyCheckedIn;
  bool get isAlreadyOwned => code == alreadyOwned;
  bool get isNetwork => code == network;
  bool get isUnauthorized => code == unauthorized;

  /// 面向用户的中文提示。
  String get userMessage => switch (code) {
    insufficientStardust => '星尘不足',
    alreadyCheckedIn => '今天已经签到过了',
    alreadyOwned => '已拥有该装扮',
    notOwned => '尚未拥有该装扮',
    priceMismatch => '价格已变化，请刷新后重试',
    itemUnavailable => '该装扮暂不可用',
    unauthorized => '登录已失效，请重新登录',
    notConfigured => '尚未连接服务器',
    network => '网络不可用，请稍后重试',
    invalidResponse => '服务器返回异常，请稍后重试',
    _ => message?.isNotEmpty == true ? message! : '操作失败，请稍后重试',
  };

  @override
  String toString() => 'DecorationException($code, $statusCode)';
}

class CheckInResult {
  const CheckInResult({
    required this.state,
    required this.reward,
    this.alreadyCheckedIn = false,
  });
  final WalletDecorationState state;

  /// 本次获得的星尘。
  final int reward;
  final bool alreadyCheckedIn;
}

/// 对接 NAS 服务端 `/api/decorations/*`，不依赖 `auth_service.dart`。
class DecorationService {
  DecorationService({
    required this.baseUrlProvider,
    required this.authHeadersProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final DecorationBaseUrlProvider baseUrlProvider;
  final DecorationAuthHeadersProvider authHeadersProvider;
  final Duration timeout;
  final http.Client _client;
  final bool _ownsClient;

  Future<WalletDecorationState> fetchState() async =>
      _state(await _send('GET', '/api/decorations/state'));

  Future<CheckInResult> checkIn() async {
    final body = await _send('POST', '/api/decorations/checkin', {});
    final state = _state(body);
    final duplicate = body['alreadyCheckedIn'] == true;
    final reward = body['awarded'] ?? body['reward'];
    return CheckInResult(
      state: state,
      alreadyCheckedIn: duplicate,
      reward: duplicate
          ? 0
          : reward is int && reward >= 0
          ? reward.toInt()
          : state.rewards[(state.checkInStreak - 1).clamp(0, 1 << 20) %
                state.rewards.length],
    );
  }

  Future<WalletDecorationState> purchase({
    required String itemId,
    required int price,
    required DecorationCategory category,
  }) async => _state(
    await _send('POST', '/api/decorations/purchase', {
      'itemId': itemId,
      'price': price,
      'category': category.key,
    }),
  );

  /// [itemId] 为 null 表示卸下该分类装扮。
  Future<WalletDecorationState> equip(
    DecorationCategory category,
    String? itemId,
  ) async => _state(
    await _send('POST', '/api/decorations/equip', {
      'category': category.key,
      'itemId': itemId,
    }),
  );

  /// 服务端可能直接返回状态，也可能包在 `state` / `wallet` 里。
  WalletDecorationState _state(Map<String, dynamic> body) {
    for (final key in const ['state', 'wallet', 'data']) {
      final nested = body[key];
      if (nested is Map<String, dynamic>) {
        return WalletDecorationState.fromJson(nested);
      }
    }
    return WalletDecorationState.fromJson(body);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? payload,
  ]) async {
    final base = await baseUrlProvider();
    if (base == null || base.trim().isEmpty) {
      throw const DecorationException(DecorationException.notConfigured);
    }
    final root = Uri.parse(base.trim());
    if (!root.hasScheme || root.host.isEmpty) {
      throw const DecorationException(DecorationException.notConfigured);
    }
    final uri = root.replace(
      path: '${root.path.replaceFirst(RegExp(r'/+$'), '')}$path',
    );
    final headers = {
      ...await authHeadersProvider(),
      'Accept': 'application/json',
      if (payload != null) 'Content-Type': 'application/json',
    };
    final http.Response response;
    try {
      final request = http.Request(method, uri)
        ..followRedirects = false
        ..headers.addAll(headers);
      if (payload != null) request.body = jsonEncode(payload);
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      ).timeout(timeout);
    } on DecorationException {
      rethrow;
    } catch (_) {
      throw const DecorationException(DecorationException.network);
    }
    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {
      // 非 JSON 响应交给下面按状态码处理。
    }
    final failed =
        response.statusCode < 200 ||
        response.statusCode >= 300 ||
        body?['success'] == false;
    if (failed) {
      final code = _errorCode(body, response.statusCode);
      final message = body?['message'] ?? body?['error_description'];
      throw DecorationException(
        code,
        message is String ? message : null,
        response.statusCode,
      );
    }
    if (body == null || body['success'] != true) {
      throw DecorationException(
        DecorationException.invalidResponse,
        null,
        response.statusCode,
      );
    }
    return body;
  }

  String _errorCode(Map<String, dynamic>? body, int status) {
    final raw = body?['error'] ?? body?['code'];
    if (raw is String && RegExp(r'^[a-z0-9_]{2,48}$').hasMatch(raw)) return raw;
    if (status == 401 || status == 403) return DecorationException.unauthorized;
    return 'http_$status';
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

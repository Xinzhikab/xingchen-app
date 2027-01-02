import 'dart:convert';

import 'package:dio/dio.dart';

class Pan115QrSession {
  const Pan115QrSession({
    required this.uid,
    required this.time,
    required this.sign,
    required this.qrcode,
  });

  final String uid;
  final int time;
  final String sign;
  final String qrcode;
}

enum Pan115QrStatus { waiting, scanned, confirmed, expired, canceled }

class Pan115QrClient {
  Pan115QrClient({HttpClientAdapter? adapter})
    : _dio = Dio(
        BaseOptions(
          followRedirects: false,
          maxRedirects: 0,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          responseType: ResponseType.json,
        ),
      ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final Dio _dio;
  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{8,128}$');
  static final _forbiddenQrChars = RegExp(r'[\x00-\x20\x7f-\x9f\s]');

  void close({bool force = false}) => _dio.close(force: force);

  static bool _isOkState(Object? value) => value == 1 || value == true;

  static bool _isValidQrUri(String qrcode) {
    if (qrcode.isEmpty ||
        utf8.encode(qrcode).length > 192 ||
        _forbiddenQrChars.hasMatch(qrcode)) {
      return false;
    }
    final uri = Uri.tryParse(qrcode);
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == '115.com' ||
        (host.endsWith('.115.com') &&
            host.length > '.115.com'.length &&
            !host.startsWith('.'));
  }

  Future<Pan115QrSession> start({CancelToken? cancelToken}) async {
    final response = await _dio.get(
      'https://qrcodeapi.115.com/api/1.0/web/1.0/token/',
      cancelToken: cancelToken,
    );
    final body = _body(response.data);
    if (body == null || !_isOkState(body['state'])) {
      throw const FormatException('二维码不可用');
    }
    final data = body['data'];
    if (data is! Map) throw const FormatException('二维码响应无效');
    final uid = data['uid'];
    final sign = data['sign'];
    final time = data['time'];
    final qrcode = data['qrcode'];
    if (uid is! String ||
        !_tokenPattern.hasMatch(uid) ||
        sign is! String ||
        !_tokenPattern.hasMatch(sign) ||
        time is! int ||
        time <= 0 ||
        qrcode is! String ||
        !_isValidQrUri(qrcode)) {
      throw const FormatException('二维码响应无效');
    }
    return Pan115QrSession(uid: uid, time: time, sign: sign, qrcode: qrcode);
  }

  Future<Pan115QrStatus> poll(
    Pan115QrSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.get(
      'https://qrcodeapi.115.com/get/status/',
      queryParameters: {
        'uid': session.uid,
        'time': session.time,
        'sign': session.sign,
        '_': DateTime.now().millisecondsSinceEpoch,
      },
      options: Options(
        receiveTimeout: const Duration(seconds: 40),
        followRedirects: false,
        maxRedirects: 0,
      ),
      cancelToken: cancelToken,
    );
    final body = _body(response.data);
    if (body == null) throw const FormatException('二维码状态无效');
    final state = body['state'];
    if (state == 0 || state == false) return Pan115QrStatus.expired;
    if (!_isOkState(state)) throw const FormatException('二维码状态无效');
    final code = body['code'];
    final data = body['data'];
    final okCode = code == null || code == 0;
    if (data == null ||
        (data is List && data.isEmpty) ||
        (data is Map && (data.isEmpty || data['status'] == null))) {
      if (okCode) return Pan115QrStatus.waiting;
      throw const FormatException('二维码状态无效');
    }
    if (data is! Map) throw const FormatException('二维码状态无效');
    return switch (data['status']) {
      -2 => Pan115QrStatus.canceled,
      -1 => Pan115QrStatus.expired,
      0 => Pan115QrStatus.waiting,
      1 => Pan115QrStatus.scanned,
      2 => Pan115QrStatus.confirmed,
      _ => throw const FormatException('二维码状态无效'),
    };
  }

  Map<String, dynamic>? _body(Object? value) {
    final raw = value is String ? jsonDecode(value) : value;
    if (raw is! Map) return null;
    final map = <String, dynamic>{};
    for (final entry in raw.entries) {
      if (entry.key is String) map[entry.key as String] = entry.value;
    }
    return map;
  }
}

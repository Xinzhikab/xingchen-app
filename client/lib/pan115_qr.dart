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

enum Pan115QrStatus { waiting, scanned, confirmed, expired }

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
  static final _qrcodePattern = RegExp(r'^https://115\.com(?:/|$)');

  Future<Pan115QrSession> start() async {
    final response = await _dio.get(
      'https://qrcodeapi.115.com/api/1.0/web/1.0/token/',
    );
    final body = _body(response.data);
    if (body?['state'] != 1) throw const FormatException('二维码不可用');
    final uid = body?['uid'];
    final sign = body?['sign'];
    final time = body?['time'];
    final qrcode = body?['qrcode'];
    if (uid is! String ||
        !_tokenPattern.hasMatch(uid) ||
        sign is! String ||
        !_tokenPattern.hasMatch(sign) ||
        time is! int ||
        time <= 0 ||
        qrcode is! String ||
        !_qrcodePattern.hasMatch(qrcode) ||
        utf8.encode(qrcode).length > 192) {
      throw const FormatException('二维码响应无效');
    }
    return Pan115QrSession(uid: uid, time: time, sign: sign, qrcode: qrcode);
  }

  Future<Pan115QrStatus> poll(Pan115QrSession session) async {
    final response = await _dio.get(
      'https://qrcodeapi.115.com/get/status/',
      queryParameters: {
        'uid': session.uid,
        'time': session.time,
        'sign': session.sign,
        '_': DateTime.now().millisecondsSinceEpoch,
      },
    );
    final body = _body(response.data);
    if (body?['state'] == 0) return Pan115QrStatus.expired;
    return switch (body?['data']?['status']) {
      0 => Pan115QrStatus.waiting,
      1 => Pan115QrStatus.scanned,
      2 => Pan115QrStatus.confirmed,
      -1 || -2 => Pan115QrStatus.expired,
      _ => throw const FormatException('二维码状态无效'),
    };
  }

  Map<String, dynamic>? _body(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    if (value is String) {
      final decoded = jsonDecode(value);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    }
    return null;
  }
}

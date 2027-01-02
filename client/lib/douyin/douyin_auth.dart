import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../auth_service.dart' show biliScope, NetworkLogController;
import 'douyin_models.dart';
import 'douyin_parser.dart';
import 'douyin_service.dart';

/// One device-local encrypted no-backup slot. Never include its contents in
/// preferences, room descriptors, diagnostics, or webview request headers.
class DouyinAuth extends ChangeNotifier {
  static const _vault = MethodChannel('xingchen/douyin');
  static const cookieNames = <String>{
    'sessionid',
    'sessionid_ss',
    'sid_tt',
    'uid_tt',
    'ttwid',
    'odin_tt',
    'passport_csrf_token',
    's_v_web_id',
    'msToken',
    'UIFID',
    'passport_fe_beating_status',
    '__ac_nonce',
    '__ac_signature',
    'store-region',
    'store-region-src',
  };
  static const _core = {'sessionid', 'sessionid_ss', 'sid_tt', 'ttwid'};
  Future<void>? _pendingOp;
  String? _scope, _cookie, _nickname;
  int _generation = 0, _attempt = 0;
  bool _pendingClear = false, _disposed = false;
  Future<void> _ready = Future.value();
  Future<void> get ready => _ready;
  int get accountGeneration => _generation;
  String? get nickname => _nickname;
  bool get available => _scope != null && !_pendingClear;
  bool get isLoggedIn => available && _cookie != null;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final previous = _pendingOp;
    final completer = Completer<T>();
    late final Future<void> current;
    var settled = false;
    void release() {
      settled = true;
      if (identical(_pendingOp, current)) _pendingOp = null;
    }

    current = (() async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        final result = await action();
        release();
        completer.complete(result);
      } catch (error, stackTrace) {
        release();
        completer.completeError(error, stackTrace);
      }
    })();
    if (!settled) _pendingOp = current;
    return completer.future;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void detach() {
    _generation++;
    _attempt++;
    _scope = _cookie = _nickname = null;
    _notify();
  }

  Future<void> bind(String? scope) {
    if (scope == null || scope.trim().isEmpty) {
      detach();
      return Future.value();
    }
    scope = biliScope(scope);
    if (_scope == scope && !_pendingClear) return _ready;
    final replacing = _scope != null;
    final generation = ++_generation;
    _attempt++;
    _scope = scope;
    _cookie = _nickname = null;
    _ready = _serialize(() async {
      if (replacing || _pendingClear) await _clear();
      if (generation != _generation || _disposed) return;
      try {
        final raw = await _vault.invokeMethod<String>('read');
        if (generation != _generation || _disposed || raw == null) return;
        final data = jsonDecode(raw) as Map;
        if (data['scope'] is! String || biliScope(data['scope']) != _scope) {
          await _clear();
          return;
        }
        final values = Map<String, String>.from(data['values'] as Map);
        final cookie = _header(values);
        _cookie = cookie;
        _nickname = _safeName(data['nickname'] as String?);
        _notify();
      } catch (_) {
        if (generation == _generation && !_disposed) {
          _cookie = _nickname = null;
          _pendingClear = true;
          _log('读取');
          _notify();
          throw const DouyinException('本机抖音登录资料暂不可用，请重试绑定');
        }
      }
    });
    _notify();
    return _ready;
  }

  Future<void> logout({bool detach = false}) {
    _generation++;
    _attempt++;
    if (detach) _scope = null;
    _cookie = _nickname = null;
    _pendingClear = true;
    _ready = _serialize(_clear);
    _notify();
    return _ready;
  }

  Future<void> _clear() async {
    try {
      await _vault.invokeMethod<void>('clear');
      _pendingClear = false;
      _notify();
    } catch (_) {
      _pendingClear = true;
      _log('清理');
      throw const DouyinException('本机抖音登录资料清理失败，请重试');
    }
  }

  /// Accept browser headers and common JSON exports, keeping exact whitelist
  /// keys only. Invalid values are dropped rather than repaired or URL-decoded.
  static Map<String, String> parseCookie(String raw) {
    if (utf8.encode(raw).length > 65536) {
      throw const DouyinException('导入内容过长，请仅粘贴抖音 Cookie');
    }
    // Locate JSON/header syntax without repairing cookie values at the end.
    final text = raw.trimLeft();
    final values = <String, String>{};

    void add(String name, String value) {
      if (cookieNames.contains(name) && _validCookieValue(value)) {
        values[name] = value;
      }
    }

    void readText(String cookie) {
      for (final field in cookie.split(';')) {
        final index = field.indexOf('=');
        if (index <= 0) continue;
        add(field.substring(0, index).trim(), field.substring(index + 1));
      }
    }

    void readList(List entries) {
      for (final entry in entries) {
        if (entry is Map &&
            entry['name'] is String &&
            entry['value'] is String) {
          add(entry['name'] as String, entry['value'] as String);
        }
      }
    }

    if (text.startsWith('{') || text.startsWith('[')) {
      final dynamic data;
      try {
        data = jsonDecode(text);
      } on FormatException {
        throw const DouyinException('导入格式无效，请粘贴抖音 Cookie 或常见 JSON 导出内容');
      }
      if (data is Map) {
        if (data['cookie'] is String) {
          readText(data['cookie'] as String);
        } else if (data['cookies'] is String) {
          readText(data['cookies'] as String);
        } else if (data['cookies'] is List) {
          readList(data['cookies'] as List);
        }
      } else if (data is List) {
        readList(data);
      }
    } else {
      readText(
        text.replaceFirst(RegExp(r'^Cookie: *', caseSensitive: false), ''),
      );
    }
    _header(values);
    return values;
  }

  static bool _validCookieValue(String value) =>
      value.isNotEmpty && !RegExp(r'[^\x21-\x7e]|[;"\\]').hasMatch(value);

  static String _header(Map<String, String> values) {
    final safe = <String, String>{};
    for (final name in cookieNames) {
      final value = values[name];
      if (value != null && _validCookieValue(value)) {
        safe[name] = value;
      }
    }
    if (!_core.any(safe.containsKey)) {
      throw const DouyinException('未找到有效会话 Cookie，请登录抖音后重新复制');
    }
    final header = safe.entries.map((e) => '${e.key}=${e.value}').join('; ');
    if (utf8.encode(header).length > 8192) {
      throw const DouyinException('Cookie 不能超过 8192 字节');
    }
    return header;
  }

  static String _safeName(String? value) {
    final name = (value ?? '').trim();
    return name.isEmpty ||
            name.length > 80 ||
            RegExp(
              r'[\x00-\x1f\x7f]|https?://|cookie|sessionid|sid_tt|uid_tt|ttwid|odin_tt|token=',
              caseSensitive: false,
            ).hasMatch(name)
        ? '本机抖音账号'
        : name;
  }

  Future<void> saveCookie(String rawCookie, {String? nickname}) async {
    final generation = _generation, attempt = ++_attempt;
    final scope = _scope;
    if (scope == null || _disposed) {
      throw const DouyinException('请先登录星辰账号');
    }
    final values = parseCookie(rawCookie), name = _safeName(nickname);
    final header = _header(values);
    final pending = _ready;
    await _serialize(() async {
      await pending;
      void check() {
        if (_disposed ||
            generation != _generation ||
            attempt != _attempt ||
            !available) {
          throw const DouyinException('账号已切换，请重新绑定');
        }
      }

      check();
      try {
        await _vault.invokeMethod<void>(
          'write',
          jsonEncode({'scope': scope, 'nickname': name, 'values': values}),
        );
      } catch (_) {
        _log('保存');
        throw const DouyinException('本机加密保存失败，请重试');
      }
      check();
      _cookie = header;
      _nickname = name;
      _notify();
    });
  }

  Map<String, String> Function(Uri) get apiHeaders {
    final generation = _generation;
    return (uri) =>
        generation == _generation &&
            !_disposed &&
            available &&
            isLoggedIn &&
            allowsDouyinCookie(uri)
        ? {'Cookie': _cookie!}
        : {};
  }

  DouyinService service({HttpClientAdapter? adapter}) {
    final generation = _generation;
    return DouyinService(
      localHeaders: apiHeaders,
      adapter: adapter,
      isCurrent: () => !_disposed && generation == _generation && available,
    );
  }

  static void _log(String stage) => NetworkLogController.instance.addFailure(
    '抖音本机登录 · $stage',
    const FormatException(),
  );

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _attempt++;
    _cookie = _nickname = _scope = null;
    super.dispose();
  }
}

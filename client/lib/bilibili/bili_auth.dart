import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../auth_service.dart';
import '../diagnostic_error.dart';
import '../remote_diagnostics.dart';
import 'bili_models.dart';
import 'bili_service.dart';

class BiliQr {
  const BiliQr._(this.url, this._key, this._attempt);
  final String url;
  final String _key;
  final int _attempt;
}

enum BiliPoll { waiting, scanned, expired, confirmed }

/// One encrypted no-backup slot. Account changes invalidate pending logins
/// and all previously issued header providers, including A → B → A.
class BiliAuth extends ChangeNotifier {
  BiliAuth({HttpClientAdapter? adapter}) {
    if (adapter != null) _http.httpClientAdapter = adapter;
  }
  static const _vault = MethodChannel('xingchen/bili');
  final _http = Dio(
    BaseOptions(
      followRedirects: false,
      maxRedirects: 0,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      headers: {
        'User-Agent': biliUserAgent,
        'Referer': 'https://www.bilibili.com/',
      },
    ),
  );
  static const _passport =
      'https://passport.bilibili.com/x/passport-login/web/qrcode';
  static const _nav = 'https://api.bilibili.com/x/web-interface/nav';
  static const _names = [
    'SESSDATA',
    'bili_jct',
    'DedeUserID',
    'buvid3',
    'buvid4',
  ];
  String? _scope, _cookie, _nickname;
  bool _pendingClear = false;
  int _generation = 0, _attempt = 0;
  String? get nickname => _nickname;
  bool get isLoggedIn => _cookie != null;
  bool get available => _scope != null;
  int get accountGeneration => _generation;
  Future<void> _ready = Future.value();
  Future<void> get ready => _ready;

  // Connection loss, expiry or a fresh login attempt retires all in-memory
  // access immediately. Only a verified different account clears the slot.
  void detach() {
    _generation++;
    _attempt++;
    _scope = null;
    _nickname = _cookie = null;
    _ready = Future.value();
    notifyListeners();
  }

  Future<void> bind(String? scope) {
    if (scope == null || scope.isEmpty) {
      detach();
      return _ready;
    }
    scope = biliScope(scope);
    if (scope == _scope && !_pendingClear) return _ready;
    final replacing = _scope != null;
    _generation++;
    _attempt++;
    _scope = scope;
    _nickname = _cookie = null;
    _ready = replacing ? _clear() : _restore(_attempt);
    notifyListeners();
    return _ready;
  }

  Future<void> logout({bool detach = false}) {
    if (detach) {
      _generation++;
      _scope = null;
    }
    _attempt++;
    _nickname = _cookie = null;
    _ready = _clear();
    notifyListeners();
    return _ready;
  }

  Future<void> _clear() async {
    final revision = RemoteDiagnostics.sessionRevision;
    try {
      await _vault.invokeMethod<void>('clear');
      _pendingClear = false;
    } catch (error) {
      _pendingClear = true;
      _logFailure(revision, '本机登录资料清理', error);
      throw const BiliException('B站登录信息清理失败，请重试');
    }
  }

  Future<void> _restore(int attempt) async {
    if (_pendingClear) await _clear();
    try {
      final raw = await _vault.invokeMethod<String>('read');
      if (attempt != _attempt || raw == null) return;
      final data = jsonDecode(raw) as Map;
      if (biliScope(data['scope'] as String) != _scope) {
        await _clear();
        return;
      }
      final cookie = _header(Map<String, String>.from(data['values']));
      _nickname = data['nickname'] as String;
      _cookie = cookie;
      notifyListeners();
    } catch (_) {
      // A temporarily inaccessible vault must not erase a valid binding.
      if (attempt == _attempt && !_pendingClear) _scope = null;
      if (_pendingClear) rethrow;
    }
  }

  Map<String, String> Function(Uri) get apiHeaders {
    final generation = _generation;
    return (uri) {
      if (generation != _generation ||
          _scope == null ||
          _cookie == null ||
          !isBiliHttpsAuthority(uri)) {
        return {};
      }
      final allowed = switch (uri.host) {
        'api.bilibili.com' => allowsBiliVideoApiCookie(uri),
        'api.live.bilibili.com' => const {
          '/xlive/web-room/v2/index/getRoomPlayInfo',
          '/xlive/web-room/v1/index/getDanmuInfo',
        }.contains(uri.path),
        _ => false,
      };
      return {if (allowed) 'Cookie': _cookie!};
    };
  }

  BiliService service({HttpClientAdapter? adapter}) => BiliService(
    accountScope: _scope,
    localHeaders: apiHeaders,
    adapter: adapter,
  );
  void cancelLogin() => _attempt++;
  void _check(int attempt) {
    if (attempt != _attempt || _scope == null) {
      throw const BiliException('登录已取消');
    }
  }

  Future<Response> _request(String url, {String? key, String? cookie}) async {
    final revision = RemoteDiagnostics.sessionRevision;
    final attempt = _attempt;
    final stage = switch (url) {
      _nav => '验证',
      _ => key == null ? '生成二维码' : '扫码检查',
    };
    try {
      final response = await _http.get(
        url,
        queryParameters: {'qrcode_key': ?key},
        options: Options(
          responseType: ResponseType.json,
          headers: {if (url == _nav && cookie != null) 'Cookie': cookie},
        ),
      );
      if (response.data case {'code': 0, 'data': Map()}) return response;
      final code = response.data is Map
          ? safeDiagnosticCode(response.data['code'])
          : null;
      throw BiliException('B站登录信息无效，请重试', code: int.tryParse(code ?? ''));
    } catch (error) {
      if (attempt == _attempt) _logFailure(revision, stage, error);
      if (error is BiliException) rethrow;
      if (error is DioException && error.response?.statusCode == 412) {
        throw const BiliException('B 站暂时触发风控(412)，请稍后重试或检查 B 站登录', code: 412);
      }
      throw const BiliException('无法连接 B站，请稍后重试');
    }
  }

  void _logFailure(int revision, String stage, Object error) {
    if (revision == RemoteDiagnostics.sessionRevision) {
      NetworkLogController.instance.addFailure('B站登录 · $stage', error);
    }
  }

  Map _data(Response response) {
    if (response.data case {'code': 0, 'data': Map data}) return data;
    throw const BiliException('B站登录信息无效，请重试');
  }

  Future<BiliQr> generate() async {
    final attempt = ++_attempt;
    final revision = RemoteDiagnostics.sessionRevision;
    await ready;
    _check(attempt);
    final data = _data(await _request('$_passport/generate'));
    _check(attempt);
    final url = data['url'], key = data['qrcode_key'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        !uri.host.endsWith('.bilibili.com') ||
        key is! String ||
        key.isEmpty) {
      _logFailure(revision, '二维码格式', const FormatException());
      throw const BiliException('二维码无效，请刷新');
    }
    return BiliQr._(url, key, attempt);
  }

  Future<BiliPoll> poll(BiliQr qr) async {
    _check(qr._attempt);
    final revision = RemoteDiagnostics.sessionRevision;
    final response = await _request('$_passport/poll', key: qr._key);
    _check(qr._attempt);
    final data = _data(response);
    switch (data['code']) {
      case 86101:
        return BiliPoll.waiting;
      case 86090:
        return BiliPoll.scanned;
      case 86038:
        return BiliPoll.expired;
      case 0:
        final values = <String, String>{};
        for (final line in response.headers['set-cookie'] ?? <String>[]) {
          try {
            final item = Cookie.fromSetCookieValue(line);
            if (_names.contains(item.name) && item.value.isNotEmpty)
              values[item.name] = item.value;
          } catch (_) {}
        }
        final callback = data['url'];
        if (callback is String) {
          final params = Uri.tryParse(callback)?.queryParameters;
          for (final name in _names) {
            if (params?[name] case final String value) {
              values.putIfAbsent(
                name,
                () => name == 'SESSDATA' && value.contains(',')
                    ? Uri.encodeComponent(value)
                    : value,
              );
            }
          }
        }
        await _verify(values, qr._attempt);
        return BiliPoll.confirmed;
      default:
        final error = BiliException(
          '扫码失败，请刷新',
          code: int.tryParse(safeDiagnosticCode(data['code']) ?? ''),
        );
        _logFailure(revision, '扫码检查', error);
        throw error;
    }
  }

  Future<void> manual(String input) =>
      _verify({'SESSDATA': input.trim()}, ++_attempt);

  static String _header(Map<String, String> values) {
    if (!values.containsKey('SESSDATA') ||
        values.values.any(
          (v) =>
              v.isEmpty ||
              v.length > 4096 ||
              RegExp(r'[^\x21-\x7e]|[;"]').hasMatch(v),
        )) {
      throw const BiliException('登录信息无效');
    }
    return [
      for (final name in _names)
        if (values.containsKey(name)) '$name=${values[name]}',
    ].join('; ');
  }

  Future<void> _verify(Map<String, String> values, int attempt) async {
    _check(attempt);
    final revision = RemoteDiagnostics.sessionRevision;
    final String cookie;
    try {
      cookie = _header(values);
    } on BiliException catch (error) {
      _logFailure(revision, '登录资料校验', error);
      rethrow;
    }
    final data = _data(await _request(_nav, cookie: cookie));
    _check(attempt);
    final name = data['uname'];
    if (data['isLogin'] != true || name is! String || name.trim().isEmpty) {
      const error = BiliException('请检查 B站登录状态', code: -101);
      _logFailure(revision, '验证', error);
      throw error;
    }
    if (data['mid'] is int) values['DedeUserID'] = data['mid'].toString();
    final verified = _header(values);
    // Enqueue the write before publishing. A subsequent logout always queues
    // its clear after this write on the same serial Android channel.
    final saved = _vault.invokeMethod<void>(
      'write',
      jsonEncode({'scope': _scope, 'values': values, 'nickname': name}),
    );
    _cookie = verified;
    _nickname = name;
    _attempt++;
    notifyListeners();
    try {
      await saved;
    } catch (error) {
      _logFailure(revision, '本机登录资料保存', error);
      // Keystore unavailable: keep only in this account's memory.
    }
  }
}

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../auth_service.dart' show NetworkLogController, NetworkLogLevel;
import '../diagnostic_error.dart';
import '../video_log.dart';
import '../kazumi/request/core/network_exception.dart';
import '../kazumi/services/plugin/rule_engine_models.dart';
import '../kazumi/services/video_source/video_source_service.dart';

/// Never display/log exception text: it can contain URLs, cookies or payloads.
({String code, String message, String type}) networkSourceFailure(
  Object error,
) {
  Object cause = error;
  var ruleFailure = false;
  String? connectionType;
  for (var i = 0; i < 8; i++) {
    final nested = switch (cause) {
      SearchErrorException e => e.cause,
      ChapterErrorException e => e.cause,
      NetworkException e => e.rawError,
      DioException e => e.error,
      _ => null,
    };
    ruleFailure |=
        cause is SearchErrorException || cause is ChapterErrorException;
    final type = diagnosticError(cause);
    if ((cause is DioException &&
            cause.type == DioExceptionType.connectionError) ||
        (cause is NetworkException &&
            cause.type == NetworkExceptionType.connectionError)) {
      connectionType = type;
    }
    if (cause is CaptchaRequiredException) {
      return (code: 'captcha', message: '该源需要验证码，请换源或稍后重试', type: type);
    }
    if (diagnosticTimeout(cause) || cause is VideoSourceTimeoutException) {
      return (code: 'timeout', message: '请求超时，请换源或稍后重试', type: type);
    }
    final status = switch (cause) {
      NetworkException e => e.statusCode,
      DioException e => e.response?.statusCode,
      _ => null,
    };
    if (httpDiagnosticStatus(status) case final String http) {
      return (code: 'http', message: '$http，请换源或稍后重试', type: type);
    }
    if (cause is SocketException) {
      final dns = RegExp(
        r'host lookup|name or service|nodename|name resolution|dns',
        caseSensitive: false,
      ).hasMatch(cause.message);
      return (
        code: dns ? 'dns' : 'connection',
        message: dns ? 'DNS 解析失败，请检查网络或换源' : '网络连接失败，请检查网络或换源',
        type: type,
      );
    }
    if (cause is HandshakeException ||
        (cause is DioException &&
            cause.type == DioExceptionType.badCertificate) ||
        (cause is NetworkException &&
            cause.type == NetworkExceptionType.badCertificate)) {
      return (code: 'certificate', message: '安全连接失败，请换源或稍后重试', type: type);
    }
    if (nested == null || identical(nested, cause)) break;
    cause = nested;
  }
  final type = cause.runtimeType.toString() == 'LateError'
      ? 'LateInitializationError'
      : diagnosticError(cause);
  if (cause is TimeoutException) {
    return (code: 'timeout', message: '请求超时，请换源或稍后重试', type: type);
  }
  if (connectionType != null) {
    return (
      code: 'connection',
      message: '网络连接失败，请检查网络或换源',
      type: connectionType,
    );
  }
  if (cause is VideoSourceNotFoundException) {
    return (code: 'no_stream', message: '未找到可播放地址，请更换线路或片源', type: type);
  }
  if (ruleFailure || cause is FormatException || cause is TypeError) {
    return (code: 'rule_parse', message: '规则解析异常，请更新规则或换源', type: type);
  }
  return (code: 'unknown', message: '该源搜索失败，请换源或稍后重试', type: type);
}

bool networkSourceCancelled(Object error) =>
    error is VideoSourceCancelledException ||
    (error is DioException && error.type == DioExceptionType.cancel) ||
    (error is NetworkException && error.type == NetworkExceptionType.cancel);

String _safeRuleName(String ruleName) {
  // A rule name is user supplied too. Suppress URL/credential-shaped names.
  final unsafe = RegExp(
    r'[?&=:/\\%]|cookie|token|bearer|password|secret',
    caseSensitive: false,
  ).hasMatch(ruleName);
  return unsafe
      ? '[规则名已隐藏]'
      : String.fromCharCodes(
          ruleName.replaceAll(RegExp(r'\s+'), ' ').runes.take(64),
        );
}

void logNetworkSourceStage(String phase, String ruleName) {
  final message = '网络片源 $phase · 规则「${_safeRuleName(ruleName)}」';
  VideoLog.instance.add(message);
  NetworkLogController.instance.add(message);
}

void logNetworkSourceFailure(String phase, String ruleName, Object error) {
  if (networkSourceCancelled(error)) return;
  final name = _safeRuleName(ruleName);
  final failure = networkSourceFailure(error);
  NetworkLogController.instance.add(
    '网络片源 $phase · 规则「$name」 · ${failure.code} · ${failure.type}',
    level: NetworkLogLevel.warning,
  );
}

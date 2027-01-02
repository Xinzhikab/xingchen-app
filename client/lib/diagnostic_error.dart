import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MissingPluginException;

import 'auth_service.dart' show SourceFailure;
import 'bilibili/bili_models.dart';
import 'kazumi/request/core/network_exception.dart';
import 'live/live_models.dart';

/// Only protocol codes known to the client and bounded numbers may be logged.
const _codes = {
  'FORBIDDEN',
  'UNAUTHORIZED',
  'NOT_OWNER',
  'PERMISSION_DENIED',
  'INVALID_SESSION',
  'SESSION_EXPIRED',
  'NOT_CONNECTED',
  'STALE_SELECTION',
  'STALE_REQUEST',
  'STALE_SOURCE',
  'ROOM_NOT_FOUND',
  'NOT_FOUND',
  'UNSUPPORTED',
  'NOT_SUPPORTED',
  'NOT_IMPLEMENTED',
  'SOURCE_NOT_SUPPORTED',
  'UNSUPPORTED_SOURCE',
  'SOURCE_V2_UNAVAILABLE',
  'SOURCE_CREDENTIALS_REQUIRED',
  'INVALID_INPUT',
  'INVALID_REQUEST',
  'INVALID_RESPONSE',
  'INVALID_SOURCE',
  'INVALID_FILE',
  'FILE_NOT_FOUND',
  'RATE_LIMITED',
  'BUSY',
  'MAINTENANCE',
  'STORE_UNAVAILABLE',
  'UPSTREAM_ERROR',
  'TIMEOUT',
  'NETWORK_ERROR',
  'QUARK_DEVICE_LIMIT',
  'QR_UNAVAILABLE',
  'QR_EXPIRED',
  'COOKIE_INVALID',
  'FOLDER_NOT_FOUND',
  'LIMIT_REACHED',
  'OPENLIST_DIRECT_UNVERIFIED',
  'OPENLIST_DIRECT_UNAVAILABLE',
  'DUPLICATE_NAME',
  'VOTE_REJECTED',
  'VOTE_REQUIRED',
};

String? safeDiagnosticCode(Object? value) {
  if (value is String && _codes.contains(value)) return value;
  if (value is String && RegExp(r'^-?\d{1,6}$').hasMatch(value)) {
    value = int.tryParse(value);
  }
  return value is int && value.abs() <= 999999 ? '$value' : null;
}

String? httpDiagnosticStatus(int? status) =>
    status != null && status >= 100 && status <= 599 ? 'HTTP $status' : null;

bool diagnosticTimeout(Object error) =>
    error is TimeoutException ||
    (error is DioException &&
        const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.sendTimeout,
        }.contains(error.type)) ||
    (error is NetworkException &&
        const {
          NetworkExceptionType.connectionTimeout,
          NetworkExceptionType.receiveTimeout,
          NetworkExceptionType.sendTimeout,
        }.contains(error.type));

String diagnosticError(Object error) {
  final (type, code, http) = switch (error) {
    SourceFailure e => ('SourceFailure', safeDiagnosticCode(e.code), e.status),
    BiliException e => ('BiliException', safeDiagnosticCode(e.code), null),
    LiveException e => ('LiveException', e.code.name, null),
    DioException e => (
      'DioException.${e.type.name}',
      null,
      e.response?.statusCode,
    ),
    NetworkException e => (
      'NetworkException.${e.type.name}',
      null,
      e.statusCode,
    ),
    TimeoutException() => ('TimeoutException', null, null),
    SocketException() => ('SocketException', null, null),
    HandshakeException() => ('HandshakeException', null, null),
    HttpException() => ('HttpException', null, null),
    FormatException() => ('FormatException', null, null),
    FileSystemException() => ('FileSystemException', null, null),
    MissingPluginException() => ('MissingPluginException', null, null),
    UnsupportedError() => ('UnsupportedError', null, null),
    TypeError() => ('TypeError', null, null),
    StateError() => ('StateError', null, null),
    _ => ('异常', null, null),
  };
  return [
    type,
    ?httpDiagnosticStatus(http),
    if (code != null) 'code=$code',
  ].join(' · ');
}

String selectionErrorMessage(Object error) {
  final code = error is SourceFailure ? error.code : null;
  final status = switch (error) {
    SourceFailure e => e.status,
    DioException e => e.response?.statusCode,
    _ => null,
  };
  if (status == 401 ||
      code == 'INVALID_SESSION' ||
      code == 'SESSION_EXPIRED' ||
      code == 'UNAUTHORIZED') {
    return '登录状态已失效，请重新登录后选片';
  }
  if (status == 403 ||
      const {'FORBIDDEN', 'NOT_OWNER', 'PERMISSION_DENIED'}.contains(code)) {
    return '没有房间选片权限，请由房主操作';
  }
  if (diagnosticTimeout(error) ||
      status == 408 ||
      status == 504 ||
      code == 'TIMEOUT') {
    return '选片请求超时，请检查网络后重试';
  }
  if ((status == 404 && code == null) ||
      status == 405 ||
      status == 501 ||
      error is UnsupportedError ||
      const {
        'UNSUPPORTED',
        'NOT_SUPPORTED',
        'NOT_IMPLEMENTED',
        'SOURCE_NOT_SUPPORTED',
        'UNSUPPORTED_SOURCE',
        'SOURCE_V2_UNAVAILABLE',
      }.contains(code)) {
    return '当前服务端不支持此选片方式，请切换片源或更新服务端';
  }
  if (code == 'NOT_CONNECTED' ||
      error is SocketException ||
      error is HandshakeException) {
    return '房间连接不可用，请重新连接后选片';
  }
  if (const {
    'STALE_SELECTION',
    'STALE_REQUEST',
    'STALE_SOURCE',
  }.contains(code)) {
    return '房间或片源已变化，请重新打开选片';
  }
  if (code == 'VOTE_REJECTED') return '选片投票未通过，请重新选择';
  return '未能选中该片源，请刷新后重试';
}

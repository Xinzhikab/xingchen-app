import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/request/core/network_exception.dart';
import 'package:xingchen/kazumi/services/plugin/rule_engine_models.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_source_diagnostics.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';

import 'resolver_test.dart' show group, rule, resolve;

void main() {
  final options = RequestOptions(
    path: 'https://secret.example/path?token=secret-query',
    headers: {'Cookie': 'private-cookie'},
  );
  final cases = <(Object, String, String)>[
    (
      SearchErrorException('规则', cause: TimeoutException('secret-query')),
      'timeout',
      '超时',
    ),
    (
      SearchErrorException(
        '规则',
        cause: NetworkException(
          type: NetworkExceptionType.connectionError,
          message: 'secret-query',
          rawError: DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: const SocketException('Failed host lookup: secret-query'),
          ),
        ),
      ),
      'dns',
      'DNS',
    ),
    (
      DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      ),
      'connection',
      '网络连接失败',
    ),
    (
      SearchErrorException(
        '规则',
        cause: DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          error: 'secret-query',
        ),
      ),
      'connection',
      '网络连接失败',
    ),
    (
      const SocketException('Connection refused secret-query'),
      'connection',
      '网络连接失败',
    ),
    (
      ChapterErrorException(
        '规则',
        cause: NetworkException(
          type: NetworkExceptionType.badResponse,
          message: 'secret-query',
          statusCode: 503,
        ),
      ),
      'http',
      'HTTP 503',
    ),
    (const CaptchaRequiredException('secret-query'), 'captcha', '验证码'),
    (
      SearchErrorException('规则', cause: const FormatException('secret-query')),
      'rule_parse',
      '规则解析异常',
    ),
    (const HandshakeException('secret-query'), 'certificate', '安全连接失败'),
    (const VideoSourceNotFoundException(), 'no_stream', '未找到可播放地址'),
  ];
  for (var i = 0; i < cases.length; i++) {
    final (error, code, message) = cases[i];
    test('分类并脱敏异常 $i ($code)', () {
      final failure = networkSourceFailure(error);
      expect(failure.code, code);
      expect(failure.message, contains(message));
      expect(failure.toString(), isNot(contains('secret-query')));
      expect(failure.toString(), isNot(contains('private-cookie')));
    });
  }
  test('搜片、查选集、解析流记录规则与真实错误类型，不泄露请求内容', () async {
    final log = NetworkLogController.instance..clear();
    final error = SearchErrorException(
      '规则',
      cause: DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
        message: 'private-cookie',
      ),
    );
    final resolver = NetworkSourceResolver(
      searcher: (_, keyword, {cancelToken}) async => throw error,
      roadsLoader: (_, url, {cancelToken}) async => throw error,
      streamResolver: (_, url, {required timeout, cancelToken}) async =>
          throw error,
    );
    await resolver.searchGroup(group(1), 'secret-query');
    await expectLater(
      resolver.loadRoads(rule('规则'), 'secret-query'),
      throwsA(same(error)),
    );
    await expectLater(resolve(resolver), throwsA(same(error)));
    expect(log.entries, hasLength(3));
    for (final entry in log.entries) {
      expect(entry.message, contains('规则'));
      expect(entry.message, contains('DioException.receiveTimeout'));
      expect(entry.message, isNot(contains('secret-query')));
      expect(entry.message, isNot(contains('private-cookie')));
    }
    expect(log.entries.map((e) => e.message).join(), contains('查选集'));
    expect(log.entries.last.message, contains('解析流'));
    logNetworkSourceFailure(
      '搜片',
      'https://rule.example/?token=secret-query',
      error,
    );
    expect(log.entries.last.message, contains('[规则名已隐藏]'));
    expect(log.entries.last.message, isNot(contains('secret-query')));
  });
}

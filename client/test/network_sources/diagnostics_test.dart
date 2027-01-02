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

import 'package:xingchen/network_sources/network_source_store.dart';
import 'package:xingchen/network_sources/network_source_widgets.dart';

import 'resolver_test.dart' show group, rule, resolve;

void main() {
  test('导入错误映射保留中文指导并屏蔽凭据、URL、原始栈', () {
    const messages = {
      'LIMIT_REACHED': '分组或规则数量已达上限',
      'INVALID_INPUT': '规则格式或参数无效，请检查后重试',
      'PAYLOAD_TOO_LARGE': '导入数据过大，请分批导入',
    };
    for (final entry in messages.entries) {
      expect(
        networkSourceErrorMessage(NetworkGroupsException(entry.key)),
        entry.value,
      );
      expect(networkSourceErrorMessage(SourceFailure(entry.key)), entry.value);
    }
    expect(
      networkSourceErrorMessage(const FormatException('规则下载失败（HTTP 403）')),
      contains('HTTP 403'),
    );
    for (final message in [
      '',
      'secret-query',
      '规则错误 https://secret.example/?token=secret-query',
      '规则错误\n#0 stack',
      '规则错误 Cookie 私密',
      '规则错误 123:456',
    ]) {
      expect(
        networkSourceErrorMessage(FormatException(message)),
        '规则格式或参数无效，请检查后重试',
      );
    }
    expect(
      networkSourceErrorMessage(
        const SocketException('Failed host lookup: secret-query'),
      ),
      contains('DNS'),
    );
    expect(
      networkSourceErrorMessage(const HandshakeException('secret-query')),
      contains('安全连接失败'),
    );
    expect(
      networkSourceErrorMessage(const HttpException('secret-query')),
      contains('网络连接失败'),
    );
  });

  test('导入日志只保留方式、阶段、错误码和脱敏类型', () {
    final log = NetworkLogController.instance..clear();
    logNetworkImportStage('url', 'download');
    logNetworkImportFailure(
      'catalog',
      'failed',
      const SocketException('Failed host lookup: secret-query'),
    );
    logNetworkImportFailure(
      'commit',
      'write',
      const NetworkGroupsException('PAYLOAD_TOO_LARGE'),
    );
    logNetworkImportFailure(
      'https://secret.example/?token=secret-query',
      'private-cookie',
      const NetworkGroupsException('secret-query'),
    );
    expect(log.entries[0].message, contains('url · download'));
    expect(log.entries[1].message, contains('dns · SocketException'));
    expect(
      log.entries[2].message,
      contains('PAYLOAD_TOO_LARGE · NetworkGroupsException'),
    );
    final messages = log.entries.map((e) => e.message).join();
    for (final secret in ['secret.example', 'secret-query', 'private-cookie']) {
      expect(messages, isNot(contains(secret)));
    }
  });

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

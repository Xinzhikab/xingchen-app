import 'package:dio/dio.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';

class DioLoggerInterceptor extends Interceptor {
  static const _startedAtExtraKey = '_kazumiStartedAt';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_startedAtExtraKey] = DateTime.now();
    KazumiLogger().d('HTTP: --> ${options.method} ${_origin(options)}');
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final elapsed = _elapsed(response.requestOptions);
    KazumiLogger().d(
      'HTTP: <-- ${response.statusCode} '
      '${response.requestOptions.method} ${_origin(response.requestOptions)}'
      '${elapsed == null ? '' : ' ${elapsed}ms'}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final elapsed = _elapsed(err.requestOptions);
    final statusCode = err.response?.statusCode;
    final status = statusCode == null ? err.type.name : statusCode.toString();
    KazumiLogger().w(
      'HTTP: <-- $status ${err.requestOptions.method} ${_origin(err.requestOptions)}'
      '${elapsed == null ? '' : ' ${elapsed}ms'}',
    );
    handler.next(err);
  }

  String _origin(RequestOptions options) {
    final uri = options.uri;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  int? _elapsed(RequestOptions options) {
    final startedAt = options.extra[_startedAtExtraKey];
    if (startedAt is! DateTime) {
      return null;
    }
    return DateTime.now().difference(startedAt).inMilliseconds;
  }
}

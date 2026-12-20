import 'package:dio/dio.dart';

/// Only a connection failure before the resolve response is eligible.
/// Never replay room changes, votes or writes.
Future<T> sendSourceRequest<T>(
  String action,
  bool Function() current,
  Future<T> Function() send,
) async {
  try {
    return await send();
  } on DioException catch (error) {
    if (action != 'resolve' ||
        (error.type != DioExceptionType.connectionTimeout &&
            error.type != DioExceptionType.connectionError) ||
        !current())
      rethrow;
    return send();
  }
}

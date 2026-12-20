import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/source_request.dart';

void main() {
  for (final action in ['resolve', 'list', 'configure', 'resolve-version']) {
    test('only resolve retries one failed connection: $action', () async {
      var calls = 0;
      final result = sendSourceRequest(action, () => true, () async {
        if (++calls == 1)
          throw DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.connectionTimeout,
          );
        return 42;
      });
      if (action == 'resolve') {
        expect(await result, 42);
        expect(calls, 2);
      } else {
        await expectLater(result, throwsA(isA<DioException>()));
        expect(calls, 1);
      }
    });
  }
  for (final current in [true, false]) {
    test('no retry loop or stale replay: $current', () async {
      var calls = 0;
      await expectLater(
        sendSourceRequest('resolve', () => current, () async {
          calls++;
          throw DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.connectionTimeout,
          );
        }),
        throwsA(isA<DioException>()),
      );
      expect(calls, current ? 2 : 1);
    });
  }
}

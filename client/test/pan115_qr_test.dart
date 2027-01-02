import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/pan115_qr.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final ResponseBody Function(RequestOptions) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object value, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(value), status);

void main() {
  test('115 token and status contract is validated and mapped', () async {
    final adapter = _Adapter((request) {
      if (request.uri.path.endsWith('/token/')) {
        return _json({
          'state': 1,
          'uid': 'uid_token_123',
          'time': 123,
          'sign': 'sign_token_123',
          'qrcode': 'https://115.com/scan?token=1',
        });
      }
      return _json({
        'state': 1,
        'data': {'status': 1},
      });
    });
    final client = Pan115QrClient(adapter: adapter);
    final session = await client.start();
    expect(session.uid, 'uid_token_123');
    expect(await client.poll(session), Pan115QrStatus.scanned);
    expect(adapter.requests[1].uri.queryParameters['uid'], session.uid);
    expect(adapter.requests[1].uri.queryParameters['sign'], session.sign);
  });

  test('invalid token and expired status are rejected safely', () async {
    final invalid = _Adapter(
      (_) => _json({
        'state': 1,
        'uid': 'bad token',
        'time': 1,
        'sign': 'valid_sign_123',
        'qrcode': 'https://115.com/scan',
      }),
    );
    expect(
      () => Pan115QrClient(adapter: invalid).start(),
      throwsA(isA<FormatException>()),
    );
    final expired = _Adapter((_) => _json({'state': 0}));
    final session = const Pan115QrSession(
      uid: 'uid_token_123',
      time: 1,
      sign: 'sign_token_123',
      qrcode: 'https://115.com/scan',
    );
    expect(
      await Pan115QrClient(adapter: expired).poll(session),
      Pan115QrStatus.expired,
    );
  });
}

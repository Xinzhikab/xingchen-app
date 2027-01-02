import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/pan115_qr.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final FutureOr<ResponseBody> Function(RequestOptions, Future<void>?) reply;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return await reply(options, cancelFuture);
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

ResponseBody _json(Object value, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(value), status);

const _session = Pan115QrSession(
  uid: 'uid_token_123',
  time: 1700000000,
  sign: 'sign_token_123',
  qrcode: 'https://115.com/scan/dg-abc123',
);

void main() {
  test('start() unwraps nested data and poll() sends 40s long-poll options', () async {
    final adapter = _Adapter((request, _) {
      if (request.uri.path.endsWith('/token/')) {
        return _json({
          'state': 1,
          'code': 0,
          'message': '',
          'data': {
            'uid': 'uid_token_123',
            'time': 1700000000,
            'sign': 'sign_token_123',
            'qrcode': 'https://115.com/scan/dg-abc123',
          },
        });
      }
      return _json({
        'state': 1,
        'code': 0,
        'message': '',
        'data': {'status': 1},
      });
    });
    final client = Pan115QrClient(adapter: adapter);
    final session = await client.start();
    expect(session.uid, 'uid_token_123');
    expect(session.time, 1700000000);
    expect(session.sign, 'sign_token_123');
    expect(session.qrcode, 'https://115.com/scan/dg-abc123');

    expect(await client.poll(session), Pan115QrStatus.scanned);
    final pollReq = adapter.requests[1];
    expect(pollReq.uri.queryParameters['uid'], session.uid);
    expect(pollReq.uri.queryParameters['sign'], session.sign);
    expect(pollReq.uri.queryParameters['time'], '${session.time}');
    expect(pollReq.receiveTimeout, const Duration(seconds: 40));
    expect(pollReq.followRedirects, isFalse);
    expect(pollReq.maxRedirects, 0);

    client.close(force: true);
    expect(adapter.closed, isTrue);
  });

  test('start() accepts boolean state=true and valid 115.com subdomains', () async {
    final adapter = _Adapter(
      (_, _) => _json({
        'state': true,
        'code': 0,
        'data': {
          'uid': 'uid_token_123',
          'time': 123,
          'sign': 'sign_token_123',
          'qrcode': 'https://web.115.com/scan/dg-sub',
        },
      }),
    );
    final session = await Pan115QrClient(adapter: adapter).start();
    expect(session.qrcode, 'https://web.115.com/scan/dg-sub');
  });

  test('start() rejects non-1 state, missing data, bad fields, and unsafe qrcode URIs', () async {
    final badPayloads = <Object>[
      // state != 1
      {
        'state': 0,
        'code': 0,
        'data': {
          'uid': 'uid_token_123',
          'time': 1,
          'sign': 'sign_token_123',
          'qrcode': 'https://115.com/scan/dg-1',
        },
      },
      {
        'state': false,
        'data': {
          'uid': 'uid_token_123',
          'time': 1,
          'sign': 'sign_token_123',
          'qrcode': 'https://115.com/scan/dg-1',
        },
      },
      // missing or non-Map data (including legacy flat layout)
      {
        'state': 1,
        'uid': 'uid_token_123',
        'time': 1,
        'sign': 'sign_token_123',
        'qrcode': 'https://115.com/scan/dg-1',
      },
      {'state': 1, 'data': []},
      {'state': 1, 'data': null},
      // bad uid / sign / time
      {
        'state': 1,
        'data': {
          'uid': 'bad token',
          'time': 1,
          'sign': 'sign_token_123',
          'qrcode': 'https://115.com/scan/dg-1',
        },
      },
      {
        'state': 1,
        'data': {
          'uid': 'uid_token_123',
          'time': 0,
          'sign': 'sign_token_123',
          'qrcode': 'https://115.com/scan/dg-1',
        },
      },
      // bad qrcode URIs
      for (final badQr in [
        'http://115.com/scan/dg-1',
        'https://evil.invalid/scan/dg-1',
        'https://115.com.evil.invalid/scan/dg-1',
        'https://.115.com/scan/dg-1',
        'https://user:pass@115.com/scan/dg-1',
        'https://115.com/scan/dg 1',
        'https://115.com/scan/dg\n1',
        'https://115.com/scan/${'a' * 200}',
      ])
        {
          'state': 1,
          'data': {
            'uid': 'uid_token_123',
            'time': 1,
            'sign': 'sign_token_123',
            'qrcode': badQr,
          },
        },
    ];

    for (final payload in badPayloads) {
      final client = Pan115QrClient(adapter: _Adapter((_, _) => _json(payload)));
      await expectLater(client.start(), throwsA(isA<FormatException>()));
    }
  });

  test('poll() maps all statuses and handles long-poll empty data cleanly', () async {
    final waitingPayloads = <Map<String, Object?>>[
      {'state': 1, 'code': 0, 'data': <String, Object?>{}},
      {'state': 1, 'code': 0, 'data': <Object>[]},
      {'state': 1, 'code': 0, 'data': null},
      {'state': 1, 'data': <String, Object?>{'msg': ''}},
      {'state': true, 'data': <Object>[]},
      {'state': 1, 'code': 0, 'data': {'status': 0}},
    ];
    for (final payload in waitingPayloads) {
      final client = Pan115QrClient(adapter: _Adapter((_, _) => _json(payload)));
      expect(await client.poll(_session), Pan115QrStatus.waiting);
    }

    final statusExpectations = <(Map<String, Object?>, Pan115QrStatus)>[
      ({'state': 0}, Pan115QrStatus.expired),
      ({'state': false}, Pan115QrStatus.expired),
      ({'state': 1, 'data': {'status': -2}}, Pan115QrStatus.canceled),
      ({'state': 1, 'data': {'status': -1}}, Pan115QrStatus.expired),
      ({'state': 1, 'data': {'status': 1}}, Pan115QrStatus.scanned),
      ({'state': 1, 'data': {'status': 2}}, Pan115QrStatus.confirmed),
    ];
    for (final (payload, expected) in statusExpectations) {
      final client = Pan115QrClient(adapter: _Adapter((_, _) => _json(payload)));
      expect(await client.poll(_session), expected);
    }

    final invalidPayloads = <Object>[
      {'state': 2, 'data': {'status': 0}},
      {'code': 0, 'data': {'status': 0}},
      {'state': 1, 'code': 401001, 'data': <String, Object?>{}},
      {'state': 1, 'code': 0, 'data': ['unexpected']},
      {'state': 1, 'code': 0, 'data': {'status': 99}},
    ];
    for (final payload in invalidPayloads) {
      final client = Pan115QrClient(adapter: _Adapter((_, _) => _json(payload)));
      await expectLater(client.poll(_session), throwsA(isA<FormatException>()));
    }
  });

  test('poll() respects CancelToken without leaking errors', () async {
    final started = Completer<void>();
    final adapter = _Adapter((options, cancelFuture) async {
      started.complete();
      final completer = Completer<ResponseBody>();
      if (cancelFuture != null) {
        unawaited(
          cancelFuture.then<void>(
            (_) {
              if (!completer.isCompleted) {
                completer.completeError(
                  DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'cancelled',
                  ),
                );
              }
            },
            onError: (Object error) {
              if (!completer.isCompleted) {
                completer.completeError(error);
              }
            },
          ),
        );
      }
      return completer.future;
    });
    final client = Pan115QrClient(adapter: adapter);
    final token = CancelToken();
    final pending = client.poll(_session, cancelToken: token);
    await started.future;
    token.cancel('user aborted');
    await expectLater(
      pending,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
  });
}

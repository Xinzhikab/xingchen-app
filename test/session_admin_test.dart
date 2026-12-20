import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/session_admin.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  test(
    'administrator token is independent, bounded to server and never forwarded',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var base = 'http://127.0.0.1:${server.port}';
        var requestCount = 0;
        server.listen((request) async {
          requestCount++;
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          if (request.uri.path.endsWith('/login')) {
            expect(request.headers.value('authorization'), isNull);
            expect(body['username'], 'synthetic');
          } else {
            expect(
              request.headers.value('authorization'),
              'Bearer admin-test-token',
            );
            expect(request.headers.value('cookie'), isNull);
          }
          request.response.headers.contentType = ContentType.json;
          if (request.uri.path.endsWith('/ban')) {
            request.response.statusCode = 302;
            request.response.headers.set('location', '/must-not-follow');
          }
          request.response.write(
            jsonEncode({
              'success': true,
              if (request.uri.path.endsWith('/login'))
                'token': 'admin-test-token',
              'accounts': [],
              'error': 'sensitive detail',
            }),
          );
          await request.response.close();
        });
        final admin = SessionAdmin(() => base);
        expect((await admin.accounts())['success'], isFalse);
        expect(requestCount, 0);
        expect(
          (await admin.login(
            username: 'synthetic',
            password: 'synthetic',
          ))['success'],
          isTrue,
        );
        expect(admin.authenticated, isTrue);
        final accounts = await admin.accounts();
        expect(accounts.containsKey('token'), isFalse);
        expect(accounts.containsKey('error'), isFalse);
        expect((await admin.banAccount('synthetic'))['success'], isFalse);
        expect(requestCount, 3);
        expect(admin.authenticated, isFalse);
        base = 'http://remote.invalid';
        expect(
          (await admin.login(
            username: 'synthetic',
            password: 'synthetic',
          ))['success'],
          isFalse,
        );
        expect(requestCount, 3);
      }, _LocalHttp());
    },
  );

  test(
    'switching server rejects an administrator response already in flight',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var base = 'http://127.0.0.1:${server.port}';
        final received = Completer<void>(), release = Completer<void>();
        server.listen((request) async {
          await request.drain<void>();
          received.complete();
          await release.future;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'success': true, 'token': 'synthetic'}),
          );
          await request.response.close();
        });
        final admin = SessionAdmin(() => base);
        final pending = admin.login(
          username: 'synthetic',
          password: 'synthetic',
        );
        await received.future;
        base = 'https://different.invalid';
        admin.clear();
        release.complete();
        expect((await pending)['code'], 'STALE_REQUEST');
        expect(admin.authenticated, isFalse);
      }, _LocalHttp());
    },
  );

  test('HTTP400 expired auth clears identity and network failure keeps stable code', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        final login = request.uri.path.endsWith('/login');
        request.response.statusCode = login ? 200 : 400;
        request.response.write(
          jsonEncode(
            login
                ? {'success': true, 'token': 'synthetic'}
                : {'success': false, 'error': 'UNAUTHORIZED'},
          ),
        );
        await request.response.close();
      });
      final admin = SessionAdmin(() => 'http://127.0.0.1:${server.port}');
      await admin.login(username: 'synthetic', password: 'synthetic');
      expect(admin.authenticated, isTrue);
      await admin.accounts();
      expect(admin.authenticated, isFalse);
      final broken = SessionAdmin(() => 'http://127.0.0.1:1');
      expect(
        (await broken.login(
          username: 'synthetic',
          password: 'synthetic',
        ))['code'],
        'ADMIN_CONNECTION_FAILED',
      );
    }, _LocalHttp());
  });

  test('old administrator logout cannot clear a newer login', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final started = Completer<void>(), release = Completer<void>();
      server.listen((request) async {
        await request.drain<void>();
        if (request.uri.path.endsWith('/logout')) {
          started.complete();
          await release.future;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({'success': true, 'token': 'synthetic'}),
        );
        await request.response.close();
      });
      final admin = SessionAdmin(() => 'http://127.0.0.1:${server.port}');
      await admin.login(username: 'synthetic', password: 'synthetic');
      final oldLogout = admin.logout();
      await started.future;
      await admin.login(username: 'synthetic', password: 'synthetic');
      release.complete();
      await oldLogout;
      expect(admin.authenticated, isTrue);
    }, _LocalHttp());
  });
}

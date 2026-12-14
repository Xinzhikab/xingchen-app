import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/session.dart';

void main() {
  const direct = 'http://direct.test:20311';
  const tunnel = 'https://tunnel.test';

  test('direct primary prefers HTTPS and limits fallback to two origins', () {
    expect(
      buildConnectCandidates(' direct.test:20311/ ', [
        direct,
        'http://second.test',
        '$tunnel/',
        tunnel,
        'http://third.test',
      ]),
      [direct, tunnel, 'http://second.test'],
    );
  });

  test('duplicates and empty entries cannot create a fallback', () {
    expect(buildConnectCandidates(tunnel, ['', '$tunnel/', '$tunnel/path']), [
      tunnel,
    ]);
  });

  test('tunnel primary can fall back to direct', () {
    expect(buildConnectCandidates(tunnel, [direct]), [tunnel, direct]);
  });

  test('diagnostics retain DNS reason and errno without credentials', () {
    const e = SocketException(
      'Failed host lookup Cookie: secret Token: private',
      osError: OSError('sensitive', 7),
    );
    expect(
      formatConnectError(e),
      'SocketException (failed host lookup) errno=7',
    );
    expect(formatConnectError('Authorization: Bearer secret'), 'String');
  });
  test('duplicate handshake is shared and superseded failure cannot replace status', () async {
    final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final next = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    addTearDown(() => next.close(force: true));
    final started = Completer<void>();
    slow.listen((_) => started.complete());
    next.listen((request) {
      request.response.statusCode = 403;
      request.response.close();
    });
    final session = AppSession.I;
    final url = 'http://127.0.0.1:${slow.port}';
    final old = session.connectServer(url, allowFallback: false);
    await started.future.timeout(const Duration(seconds: 5));
    expect(identical(old, session.connectServer('$url/')), isTrue);
    final current = session.connectServer(
      'http://127.0.0.1:${next.port}',
      allowFallback: false,
    );
    expect(await current, isFalse);
    expect(await old, isFalse);
    expect(session.lastError, '服务器返回 403');
    expect(session.busy, isFalse);
    expect(session.status, isEmpty);
  });

  for (final headStatus in [200, 405, 501]) {
    test(
      'HEAD $headStatus uses the expected requests and preferred route',
      () async {
        SharedPreferences.setMockInitialValues({});
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final active = 'http://127.0.0.1:${server.port}';
        final methods = <String>[];
        String? cookie;
        server.listen((request) async {
          if (request.uri.path == '/') {
            methods.add(request.method);
            request.response.statusCode = request.method == 'HEAD'
                ? headStatus
                : 200;
            request.response.cookies.add(Cookie('sid', 'test'));
            await request.response.close();
          } else if (WebSocketTransformer.isUpgradeRequest(request)) {
            cookie = request.headers.value('cookie');
            final ws = await WebSocketTransformer.upgrade(request);
            ws.add(
              '0{"sid":"test","upgrades":[],"pingInterval":25000,"pingTimeout":20000}',
            );
            ws.listen((packet) {
              if (packet.toString().startsWith('40')) {
                ws.add('40{"sid":"test"}');
              }
            });
          } else {
            request.response.write('{}');
            await request.response.close();
          }
        });
        final session = AppSession.I;
        addTearDown(() async {
          session.socket?.dispose();
          session.socket = null;
          session.dio?.close(force: true);
          await server.close(force: true);
        });
        var preferred = active;
        if (headStatus == 200) {
          final unused = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          preferred = 'http://127.0.0.1:${unused.port}';
          await unused.close();
        }
        session.recents = [active, '$active/'];
        expect(await session.connectServer(preferred), isTrue);
        expect(methods, headStatus == 200 ? ['HEAD'] : ['HEAD', 'GET']);
        expect(cookie, contains('sid=test'));
        expect(session.baseUrl, active);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('server_url'), preferred);
        expect(prefs.getString('baseUrl'), preferred);
        expect(prefs.getStringList('recents'), {preferred, active}.toList());
      },
    );
  }
}

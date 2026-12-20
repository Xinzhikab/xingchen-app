import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/session_admin.dart';

class _Http extends HttpOverrides {}

void main() {
  test('new admin operations whitelist payloads and project invite separately from errors', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sent = <(String, Map)>[];
      var malformed = false;
      server.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        sent.add((request.uri.path, body));
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'success': true,
            'token': 'synthetic-admin',
            'code': malformed
                ? 'not-a-valid-ticket'
                : List.filled(64, 'a').join(),
            'kind': body['kind'],
            'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
            'secret': 'never-project',
          }),
        );
        await request.response.close();
      });
      final admin = SessionAdmin(() => 'http://127.0.0.1:${server.port}');
      expect((await admin.approveAccount('synthetic'))['success'], isFalse);
      expect(sent, isEmpty);
      final revision = admin.identityRevision;
      await admin.login(username: 'synthetic', password: 'synthetic');
      expect(admin.identityRevision, greaterThan(revision));
      final count = sent.length;
      expect(
        (await admin.generateInvite('join'))['code'],
        'INVALID_INVITE_KIND',
      );
      expect((await admin.setRoomLimit('SYNTHETIC', 0))['success'], isFalse);
      expect(
        (await admin.setRoomLimit('SYNTHETIC', 10001))['success'],
        isFalse,
      );
      expect(sent.length, count);
      expect((await admin.approveAccount('synthetic'))['success'], isTrue);
      expect(sent.last.$1, '/api/admin/approve');
      expect(sent.last.$2, {'username': 'synthetic'});
      for (final kind in ['register', 'create']) {
        final result = await admin.generateInvite(kind);
        expect(result.keys.toSet(), {'success', 'code', 'kind', 'expiresAt'});
        expect(result['success'], isTrue);
        expect(result['kind'], kind);
        expect(result['code'], matches(RegExp(r'^[a-f0-9]{64}$')));
        expect(result['expiresAt'], isA<int>());
      }
      malformed = true;
      expect(
        (await admin.generateInvite('register'))['code'],
        'INVALID_INVITE_RESPONSE',
      );
      expect((await admin.setRoomLimit('SYNTHETIC', 10000))['success'], isTrue);
      expect(sent.last.$1, '/api/admin/set-room-limit');
      expect(sent.last.$2, {'roomId': 'SYNTHETIC', 'maxUsers': 10000});
      final beforeClear = admin.identityRevision;
      admin.clear();
      expect(admin.identityRevision, greaterThan(beforeClear));
    }, _Http());
  });

  test(
    'A to B to A rejects an old invite after a new administrator login',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => http.close(force: true));
        final arrived = Completer<void>(), release = Completer<void>();
        http.listen((request) async {
          await request.drain<void>();
          final invite = request.uri.path.endsWith('/generate-invite');
          if (invite) {
            arrived.complete();
            await release.future;
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'success': true,
              'token': 'synthetic-admin',
              'code': List.filled(64, 'b').join(),
              'kind': 'register',
              'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
            }),
          );
          await request.response.close();
        });
        final origin = 'http://127.0.0.1:${http.port}';
        var base = origin;
        final admin = SessionAdmin(() => base);
        await admin.login(username: 'synthetic', password: 'synthetic');
        final previous = admin.identityRevision;
        final pending = admin.generateInvite('register');
        await arrived.future;
        base = 'https://different.invalid';
        admin.clear();
        base = origin;
        await admin.login(username: 'synthetic', password: 'synthetic');
        expect(admin.identityRevision, greaterThan(previous));
        release.complete();
        expect(await pending, {'success': false, 'code': 'STALE_REQUEST'});
        expect(admin.authenticated, isTrue);
      }, _Http());
    },
  );
}

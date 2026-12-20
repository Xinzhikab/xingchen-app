import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/session.dart';

class _LoopbackHttp extends HttpOverrides {}

Future<void> _eventually(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Protocol state did not converge');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void _success(Map result) => expect(
  result['success'],
  isTrue,
  reason: '${result['code'] ?? 'ACK_REJECTED'}',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final withSources in [false]) {
    test(
      'quickwin real session moderation growth admin and password reset',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          SharedPreferences.setMockInitialValues({});
          final directory = await Directory.systemTemp.createTemp(
            'xc-app-protocol-',
          );
          final fixture = File('test/fixtures/session_quickwin_peer.cjs')
              .absolute
              .path;
          final root = '${Directory.current.parent.path}/xingchen-server';
          Process? process;
          final session = AppSession.forTesting();
          StreamSubscription<String>? output;
          StreamSubscription<String>? errors;
          final pending = <int, Completer<dynamic>>{};
          final ready = Completer<Map<String, dynamic>>();
          var nextId = 0;
          addTearDown(() async {
            session.socket?.dispose();
            session.dio?.close(force: true);
            if (process != null) {
              process.stdin.writeln(jsonEncode({'command': 'stop'}));
              try {
                await process.exitCode.timeout(const Duration(seconds: 5));
              } on TimeoutException {
                process.kill();
                await process.exitCode.timeout(const Duration(seconds: 5));
              }
            }
            await output?.cancel();
            await errors?.cancel();
            if (await directory.exists()) {
              await directory.delete(recursive: true);
            }
          });
          process = await Process.start('node', [
            fixture,
            root,
            directory.path,
            if (withSources) 'sources',
          ]);
          output = process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen((line) {
                final message = jsonDecode(line) as Map<String, dynamic>;
                if (message['failed'] == true) {
                  final error = StateError(message['code'] as String);
                  if (!ready.isCompleted) ready.completeError(error);
                  for (final waiter in pending.values) {
                    if (!waiter.isCompleted) waiter.completeError(error);
                  }
                } else if (message['ready'] == true) {
                  ready.complete(message);
                } else {
                  pending.remove(message['id'])?.complete(message['result']);
                }
              });
          // Consume warnings without echoing server output or private payloads.
          errors = process.stderr.transform(utf8.decoder).listen((_) {});
          unawaited(
            process.exitCode.then((code) {
              if (!ready.isCompleted) {
                ready.completeError(StateError('Fixture exited $code'));
              }
            }),
          );
          Future<dynamic> control(Map<String, dynamic> request) async {
            final id = ++nextId;
            final done = Completer<dynamic>();
            pending[id] = done;
            process!.stdin.writeln(jsonEncode({'id': id, ...request}));
            try {
              return await done.future.timeout(const Duration(seconds: 5));
            } finally {
              pending.remove(id);
            }
          }

          Future<Map> peer(
            String event,
            Map<String, dynamic> payload, {
            String name = 'bob',
          }) async =>
              await control({'peer': name, 'event': event, 'payload': payload})
                  as Map;

          final boot = await ready.future.timeout(const Duration(seconds: 15));
          expect(
            await session.connectServer(
              boot['url'] as String,
              allowFallback: false,
            ),
            isTrue,
          );
          _success(
            await session.login(
              username: 'alice',
              password: 'synthetic-password',
              roomId: 'SMK218',
            ),
          );
          expect(session.roomModerationEnabled, isTrue);
          final resetRejected = await session.socket!.timeout(3000).emitWithAckAsync(
            'password-reset-request', {'username': 'alice', 'email': 'alice@example.invalid'});
          expect(resetRejected['code'], 'AUTHENTICATED_RESET_FORBIDDEN');
          final confirmRejected = await session.socket!.timeout(3000).emitWithAckAsync(
            'password-reset-confirm', {'username': 'alice', 'email': 'alice@example.invalid',
              'emailVerificationCode': 'synthetic-invalid', 'password': 'synthetic'});
          expect(confirmRejected['code'], 'AUTHENTICATED_RESET_FORBIDDEN');
          expect(session.socket!.connected, isTrue);
          expect(session.growthEnabled, isTrue);
          _success(
            await session.moderateRoom('announce', text: 'Synthetic notice'),
          );
          await _eventually(
            () => session.roomState['marqueeText'] == 'Synthetic notice',
          );
          _success(await session.moderateRoom('mute', username: 'bob'));
          await _eventually(
            () => session.users.any(
              (u) => u['username'] == 'bob' && u['muted'] == true,
            ),
          );
          expect(
            (await peer('chat-message', {
              'text': 'synthetic-muted',
            }))['success'],
            isFalse,
          );
          _success(await session.moderateRoom('unmute', username: 'bob'));
          _success(await session.moderateRoom('grant', username: 'bob'));
          await _eventually(
            () => session.users.any(
              (u) => u['username'] == 'bob' && u['isRoomAdmin'] == true,
            ),
          );
          expect(
            (await peer('room-moderate', {
              'action': 'kick',
              'username': 'alice',
              'operationId': 'reject-owner',
            }))['success'],
            isFalse,
          );
          _success(await session.moderateRoom('revoke', username: 'bob'));
          final checked = await session.growth('check-in');
          _success(checked);
          expect(checked['profile']['xp'], 5);
          expect((await session.growth('check-in'))['profile']['xp'], 5);
          final ranking = await session.growth('ranking');
          _success(ranking);
          expect(
            (ranking['ranking'] as List).map((e) => e['username']).toSet(),
            {'alice', 'bob'},
          );
          _success(
            await session.adminSession.login(
              username: 'synthetic_admin',
              password: 'synthetic-admin-password',
            ),
          );
          expect(session.adminSession.authenticated, isTrue);
          _success(await session.adminSession.accounts());
          _success(await session.adminSession.rooms());
          _success(
            await session.adminSession.siteSettings(
              siteNotice: 'Synthetic site',
              maintenance: true,
            ),
          );
          final config = await session.fetchPublicConfig();
          _success(config);
          expect(config['siteNotice'], 'Synthetic site');
          expect(config['maintenance'], isTrue);
          _success(await session.sendChat('synthetic-still-online'));
          _success(await session.adminSession.siteSettings(maintenance: false));
          _success(await session.adminSession.logout());
          expect(session.adminSession.authenticated, isFalse);
          _success(await session.switchRoom('RTWO'));
          expect(session.roomState['id'], 'RTWO');
          expect(
            (await session.moderateRoom(
              'announce',
              text: 'forbidden',
            ))['success'],
            isFalse,
          );
          _success(await session.switchRoom('SMK218'));
          expect(session.roomState['id'], 'SMK218');
          _success(await session.moderateRoom('kick', username: 'bob'));
          await _eventually(() => session.users.length == 1);
          final token = session.sessionToken;
          final resetSession = AppSession.forTesting();
          addTearDown(() {
            resetSession.socket?.dispose();
            resetSession.dio?.close(force: true);
          });
          expect(
            await resetSession.connectServer(
              boot['url'] as String,
              allowFallback: false,
            ),
            isTrue,
          );
          _success(
            await resetSession.requestRegistrationCode(
              username: 'pending',
              email: 'pending@example.invalid',
            ),
          );
          var deliveredRegistration = await control({'command': 'mail'}) as Map;
          final pendingRegistration = await resetSession.registerAccount(
            username: 'pending',
            email: 'pending@example.invalid',
            password: 'synthetic-password',
            emailVerificationCode: deliveredRegistration['code'] as String,
          );
          _success(pendingRegistration);
          expect(pendingRegistration['status'], 'pending');
          expect(
            (await resetSession.login(
              username: 'pending',
              password: 'synthetic-password',
            ))['success'],
            isFalse,
          );
          _success(
            await resetSession.requestRegistrationCode(
              username: 'registered',
              email: 'registered@example.invalid',
            ),
          );
          deliveredRegistration = await control({'command': 'mail'}) as Map;
          final join = await session.shareRoom();
          _success(join);
          final wrongKind = await resetSession.registerAccount(
            username: 'registered',
            email: 'registered@example.invalid',
            password: 'synthetic-password',
            emailVerificationCode: deliveredRegistration['code'] as String,
            registrationCode: join['code'] as String,
          );
          expect(wrongKind['success'], isFalse);
          final registerCode =
              await control({'command': 'register-code'}) as Map;
          final registered = await resetSession.registerAccount(
            username: 'registered',
            email: 'registered@example.invalid',
            password: 'synthetic-password',
            emailVerificationCode: deliveredRegistration['code'] as String,
            registrationCode: registerCode['code'] as String,
          );
          _success(registered);
          expect(registered['status'], 'active');
          _success(
            await resetSession.login(
              username: 'registered',
              password: 'synthetic-password',
            ),
          );
          await resetSession.logout();
          expect(
            await resetSession.connectServer(
              boot['url'] as String,
              allowFallback: false,
            ),
            isTrue,
          );
          _success(
            await resetSession.requestPasswordReset(
              username: 'alice',
              email: 'alice@example.invalid',
            ),
          );
          final delivered = await control({'command': 'mail'}) as Map;
          expect(
            (await resetSession.confirmPasswordReset(
              username: 'alice',
              email: 'alice@example.invalid',
              emailVerificationCode: (delivered['code'] == '00000000'
                  ? '11111111'
                  : '00000000'),
              password: 'new-synthetic-password',
            ))['success'],
            isFalse,
          );
          _success(
            await resetSession.confirmPasswordReset(
              username: 'alice',
              email: 'alice@example.invalid',
              emailVerificationCode: delivered['code'] as String,
              password: 'new-synthetic-password',
            ),
          );
          await _eventually(() => session.roomGeneration == null);
          expect(session.socket?.connected, isFalse);
          _success(
            await resetSession.login(
              username: 'alice',
              password: 'new-synthetic-password',
            ),
          );
          expect(resetSession.me['username'], 'alice');
          _success(
            await resetSession.adminSession.login(
              username: 'synthetic_admin',
              password: 'synthetic-admin-password',
            ),
          );
          expect(
            (await resetSession.adminSession.banAccount('missing'))['success'],
            isFalse,
          );
          _success(await resetSession.adminSession.banAccount('carol'));
          expect(
            (await resetSession.adminSession.deleteRoom('MISSING'))['success'],
            isFalse,
          );
          _success(await resetSession.adminSession.deleteRoom('RTWO'));
          final accounts = await resetSession.adminSession.accounts();
          _success(accounts);
          expect(
            (accounts['accounts'] as List).any(
              (a) => a['username'] == 'carol' && a['status'] == 'banned',
            ),
            isTrue,
          );
          final rooms = await resetSession.adminSession.rooms();
          _success(rooms);
          expect(
            (rooms['rooms'] as List).any((r) => r['id'] == 'RTWO'),
            isFalse,
          );
          await resetSession.logout();
          expect(resetSession.adminSession.authenticated, isFalse);
          expect(token, isNotEmpty);
        }, _LoopbackHttp());
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}

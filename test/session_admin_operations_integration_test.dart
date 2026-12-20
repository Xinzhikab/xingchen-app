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
    test('administrator third batch approves accounts, consumes typed codes and persists room capacity', () async {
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

        final boot = await ready.future.timeout(const Duration(seconds: 15));
        final administrator = AppSession.forTesting()
          ..baseUrl = boot['url'] as String;
        addTearDown(() {
          administrator.adminSession.clear();
          administrator.dispose();
        });
        expect(
          await session.connectServer(
            boot['url'] as String,
            allowFallback: false,
          ),
          isTrue,
        );
        _success(
          await administrator.adminSession.login(
            username: 'synthetic_admin',
            password: 'synthetic-admin-password',
          ),
        );
        _success(
          await session.requestRegistrationCode(
            username: 'pendingthird',
            email: 'pendingthird@example.invalid',
          ),
        );
        var delivered = await control({'command': 'mail'}) as Map;
        final pendingAccount = await session.registerAccount(
          username: 'pendingthird',
          email: 'pendingthird@example.invalid',
          password: 'synthetic-password',
          emailVerificationCode: delivered['code'] as String,
        );
        _success(pendingAccount);
        expect(pendingAccount['status'], 'pending');
        expect(
          (await session.login(
            username: 'pendingthird',
            password: 'synthetic-password',
          ))['success'],
          isFalse,
        );
        _success(
          await administrator.adminSession.approveAccount('pendingthird'),
        );
        expect(
          (await administrator.adminSession.approveAccount(
            'pendingthird',
          ))['success'],
          isFalse,
        );
        expect(
          (await administrator.adminSession.approveAccount(
            'missingthird',
          ))['success'],
          isFalse,
        );
        _success(
          await session.login(
            username: 'pendingthird',
            password: 'synthetic-password',
          ),
        );
        expect(session.me['username'], 'pendingthird');

        final registration = await administrator.adminSession.generateInvite(
          'register',
        );
        _success(registration);
        final creation = await administrator.adminSession.generateInvite(
          'create',
        );
        _success(creation);
        expect(registration['kind'], 'register');
        expect(creation['kind'], 'create');
        expect(registration['expiresAt'], isA<int>());
        expect(creation['expiresAt'], isA<int>());
        expect(
          (await administrator.adminSession.generateInvite('join'))['success'],
          isFalse,
        );
        final accountSession = AppSession.forTesting();
        addTearDown(() {
          accountSession.socket?.dispose();
          accountSession.dio?.close(force: true);
        });
        expect(
          await accountSession.connectServer(
            boot['url'] as String,
            allowFallback: false,
          ),
          isTrue,
        );
        _success(
          await accountSession.requestRegistrationCode(
            username: 'activethird',
            email: 'activethird@example.invalid',
          ),
        );
        delivered = await control({'command': 'mail'}) as Map;
        final wrongKind = await accountSession.registerAccount(
          username: 'activethird',
          email: 'activethird@example.invalid',
          password: 'synthetic-password',
          emailVerificationCode: delivered['code'] as String,
          registrationCode: creation['code'] as String,
        );
        expect(wrongKind['success'], isFalse);
        final active = await accountSession.registerAccount(
          username: 'activethird',
          email: 'activethird@example.invalid',
          password: 'synthetic-password',
          emailVerificationCode: delivered['code'] as String,
          registrationCode: registration['code'] as String,
        );
        _success(active);
        expect(active['status'], 'active');
        _success(
          await accountSession.requestRegistrationCode(
            username: 'reusedthird',
            email: 'reusedthird@example.invalid',
          ),
        );
        delivered = await control({'command': 'mail'}) as Map;
        expect(
          (await accountSession.registerAccount(
            username: 'reusedthird',
            email: 'reusedthird@example.invalid',
            password: 'synthetic-password',
            emailVerificationCode: delivered['code'] as String,
            registrationCode: registration['code'] as String,
          ))['success'],
          isFalse,
        );
        _success(
          await accountSession.login(
            username: 'activethird',
            password: 'synthetic-password',
          ),
        );
        expect(
          (await accountSession.createRoom(
            roomName: 'synthetic',
            customRoomId: 'NEWTHIRD',
            inviteCode: registration['code'] as String,
          ))['success'],
          isFalse,
        );
        _success(
          await accountSession.createRoom(
            roomName: 'synthetic',
            customRoomId: 'NEWTHIRD',
            inviteCode: creation['code'] as String,
          ),
        );
        expect(accountSession.roomState['id'], 'NEWTHIRD');
        expect(
          (await session.createRoom(
            roomName: 'synthetic',
            customRoomId: 'REUSEDTHIRD',
            inviteCode: creation['code'] as String,
          ))['success'],
          isFalse,
        );

        for (final limit in [1, 10000, 7]) {
          _success(
            await administrator.adminSession.setRoomLimit('NEWTHIRD', limit),
          );
          final listing = await administrator.adminSession.rooms();
          _success(listing);
          final room = (listing['rooms'] as List).singleWhere(
            (r) => r['id'] == 'NEWTHIRD',
          ) as Map;
          expect(room['maxUsers'], limit);
          if (limit == 1) {
            final previousRoom = session.roomState['id'];
            expect((await session.switchRoom('NEWTHIRD'))['success'], isFalse);
            expect(session.roomState['id'], previousRoom);
          } else if (limit == 10000) {
            _success(await session.switchRoom('NEWTHIRD'));
            expect(session.roomState['id'], 'NEWTHIRD');
          }
        }
        for (final limit in [0, 10001]) {
          expect(
            (await administrator.adminSession.setRoomLimit(
              'NEWTHIRD',
              limit,
            ))['success'],
            isFalse,
          );
        }
        expect(
          (await administrator.adminSession.setRoomLimit(
            'MISSING',
            9,
          ))['success'],
          isFalse,
        );
        final accountListing = await administrator.adminSession.accounts();
        _success(accountListing);
        expect(
          (accountListing['accounts'] as List).any(
            (a) => a['username'] == 'pendingthird' && a['status'] == 'active',
          ),
          isTrue,
        );

        final disconnected = Completer<void>();
        accountSession.socket!.once(
          'disconnect',
          (_) => disconnected.complete(),
        );
        _success(await control({'command': 'restart'}) as Map);
        await disconnected.future.timeout(const Duration(seconds: 4));
        await _eventually(
          () =>
              accountSession.roomGeneration != null &&
              accountSession.socket?.connected == true,
        );
        final persisted = await administrator.adminSession.rooms();
        _success(persisted);
        expect(
          (persisted['rooms'] as List).singleWhere(
            (r) => r['id'] == 'NEWTHIRD',
          )['maxUsers'],
          7,
        );
        expect(accountSession.roomState['id'], 'NEWTHIRD');
        await administrator.adminSession.logout();
        expect(
          (await administrator.adminSession.approveAccount(
            'pendingthird',
          ))['success'],
          isFalse,
        );
        expect(administrator.adminSession.authenticated, isFalse);
      }, _LoopbackHttp());
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}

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
      'four rooms real AppSession WS and JS polling',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          SharedPreferences.setMockInitialValues({});
          final directory = await Directory.systemTemp.createTemp(
            'xc-app-protocol-',
          );
          final fixture = File('test/fixtures/session_four_room_peer.cjs')
              .absolute
              .path;
          final root = '${Directory.current.parent.path}/xingchen-server';
          Process? process;
          final session = AppSession.forTesting(); final sessions = [session];
          StreamSubscription<String>? output;
          StreamSubscription<String>? errors;
          final pending = <int, Completer<dynamic>>{};
          final ready = Completer<Map<String, dynamic>>();
          var nextId = 0;
          addTearDown(() async {
            for (final item in sessions) { item.socket?.dispose(); item.dio?.close(force: true); }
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
          const rooms = ['RONE', 'RTWO', 'CONE', 'CTWO'];
          const owners = ['a', 'c', 'e', 'g'];
          const peers = ['b', 'd', 'f', 'h'];
          for (var i = 0; i < rooms.length; i++) {
            final current = i == 0 ? session : AppSession.forTesting();
            if (i > 0) sessions.add(current);
            expect(await current.connectServer(boot['url'] as String, allowFallback: false), isTrue);
            _success(await current.login(username: owners[i], password: 'synthetic-password', roomId: rooms[i]));
            expect(current.users.length, 2);
            expect(current.roomState['type'], i < 2 ? 'ordinary' : 'couple');
            expect(current.myPermissions['control'], isTrue);
            expect(current.chat, isEmpty);
          }
          for (var i = 0; i < rooms.length; i++) {
            _success(await peer('chat-message', {'text': 'synthetic-room-$i'}, name: peers[i]));
            _success(await sessions[i].sendChat('synthetic-owner-$i'));
          }
          await _eventually(() => sessions.every((s) => s.chat.length == 2));
          for (var i = 0; i < rooms.length; i++) {
            expect(sessions[i].chat.every((m) => m['roomId'] == rooms[i]), isTrue);
            expect(sessions[i].danmaku.length, 2);
            final events = await control({'command': 'events', 'peer': peers[i]}) as List;
            expect(events.where((dynamic e) => e['roomId'] != null).every((dynamic e) => e['roomId'] == rooms[i]), isTrue);
            final current = sessions[i];
            final candidate = current.files.single['id'] as String;
            final version = current.selectionVersion!;
            _success(await current.proposeSelection(candidate, selectionVersion: version, operationId: 'veto-start-$i'));
            await _eventually(() => current.roomState['activeVote'] is Map);
            var active = current.roomState['activeVote'] as Map;
            _success(await peer('selection-vote-cast', {'operationId': 'veto-$i',
              'voteId': active['voteId'], 'selectionVersion': version, 'choice': 'reject'}, name: peers[i]));
            await _eventually(() => current.roomState['activeVote'] == null);
            expect(current.playback['fileId'], isEmpty);
            _success(await current.proposeSelection(candidate, selectionVersion: version, operationId: 'approve-start-$i'));
            await _eventually(() => current.roomState['activeVote'] is Map);
            active = current.roomState['activeVote'] as Map;
            _success(await peer('selection-vote-cast', {'operationId': 'approve-$i',
              'voteId': active['voteId'], 'selectionVersion': version, 'choice': 'agree'}, name: peers[i]));
            await _eventually(() => current.playback['fileId'] == candidate);
            _success(await current.playbackCommand('seek', currentTime: 12, operationId: 'seek-$i'));
            _success(await current.startTemporaryRate(2, operationId: 'hold-$i'));
            _success(await current.restoreTemporaryRate('hold-$i', operationId: 'release-$i'));
            expect(current.playback['playbackRate'], 1);
            final oldGeneration = current.roomGeneration;
            current.socket!.disconnect();
            await _eventually(() => current.roomGeneration == null);
            current.socket!.connect();
            await _eventually(() => current.socket!.connected);
            await _eventually(() => current.roomGeneration != null && current.roomGeneration != oldGeneration);
            expect(current.roomState['id'], rooms[i]);
            expect(current.playback['fileId'], candidate);
            expect(current.roomState['chat'], isEmpty);
            await _eventually(() => current.chat.length == 2);
            final stale = await current.socket!.timeout(3000).emitWithAckAsync('chat-message',
              {'roomId': rooms[i], 'generation': oldGeneration, 'text': 'synthetic-stale'});
            expect(stale['code'], 'STALE_REQUEST');
          }
          final before = session.roomGeneration;
          _success(await session.switchRoom('RTWO'));
          expect(session.chat, isEmpty);
          expect(session.myPermissions['control'], isFalse);
          _success(await session.switchRoom('RONE'));
          await _eventually(() => session.chat.length == 2);
          expect(session.roomGeneration, isNot(before));
          expect(session.decodeRoomEvent(session.socket!, {'roomId': 'RONE',
            'generation': before, 'payload': []}), isNull);
          for (var i = 0; i < owners.length; i++) {
            _success(await control({'command': 'revoke', 'account': owners[i]}) as Map);
            await _eventually(() => sessions[i].roomGeneration == null);
            expect(sessions[i].playback, isEmpty);
            expect(sessions[i].myPermissions, isEmpty);
          }
        }, _LoopbackHttp());
      }, timeout: const Timeout(Duration(seconds: 60)));
    }
}

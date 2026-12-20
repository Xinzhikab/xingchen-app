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

  for (final withSources in [false, true]) {
    test(
      'real AppSession Dart WS / JS polling, votes, rates, sources=$withSources',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          SharedPreferences.setMockInitialValues({});
          final directory = await Directory.systemTemp.createTemp(
            'xc-app-protocol-',
          );
          final fixture = File('test/fixtures/session_protocol_peer.cjs')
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
          session.rememberAccount = false;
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
          expect(session.socket!.io.engine!.transport!.name, 'websocket');
          expect(session.roomEventEnvelopeEnabled, isTrue);
          expect(session.roomGeneration, isA<int>());
          expect(session.roomState['id'], 'SMK218');
          expect(session.roomState['chat'], isEmpty);
          expect(session.users.length, 2);
          expect(session.files.length, 1);
          expect(session.sourceV2Enabled, withSources);
          final localId = session.files.single['id'] as String;
          // A short app switch can leave the socket disconnected before automatic retry.
          final beforePause = session.roomGeneration;
          final originalToken = session.sessionToken;
          expect(session.savedPassword, isEmpty);
          session.reportForeground(false);
          session.socket!.disconnect();
          await _eventually(() => session.roomGeneration == null);
          session.reportForeground(true);
          await Future.wait([session.ensureConnected(), session.ensureConnected()]);
          expect(session.connected, isTrue);
          expect(session.roomGeneration, isNotNull);
          expect(session.roomGeneration, isNot(beforePause));
          expect(session.sessionToken == originalToken, isTrue);
          expect(session.roomState['id'], 'SMK218');
          expect(session.files.single['id'], localId);
          if (withSources) {
            // The transport can recover while the first room resume fails.
            _success(await control({'command': 'fail-next-resume'}) as Map);
            _success(await control({
              'command': 'drop-transport',
              'socketId': session.socket!.id,
            }) as Map);
            await _eventually(() => session.connected &&
                session.lastError == '暂时无法恢复登录，请稍后重试');
            expect(session.roomGeneration, isNull);
            expect(session.recoveringRoom, isTrue);
            final recoveredSocket = session.socket!.id;
            await session.maintainConnection();
            expect(session.socket!.id, recoveredSocket);
            expect(session.recoveringRoom, isFalse);
            expect(session.roomState['id'], 'SMK218');
            expect(session.roomGeneration, isNotNull);
            expect(session.sessionToken, originalToken);
            expect(session.files.single['id'], localId);

            // Network comes back only after the foreground handshake failed.
            // Socket.IO must restore membership without a second foreground event.
            final generation = session.roomGeneration;
            session.socket!.disconnect();
            _success(await control({'command': 'reject-next-websocket'}) as Map);
            await session.ensureConnected();
            expect(session.connected, isFalse);
            await _eventually(() => session.connected);
            await _eventually(() => session.roomGeneration != null);
            expect(session.roomGeneration, isNot(generation));
            expect(session.roomState['id'], 'SMK218');
            expect(session.sessionToken == originalToken, isTrue);
            expect(session.sourceV2Enabled, isTrue);
            await _eventually(() => session.files.isNotEmpty);
            expect(session.files.single['id'], localId);
            // Files may already be in the room snapshot while the restore's
            // HTTP refresh is still running. Drain it before stalling probes.
            await session.ensureConnected();
            // The first profile read after a brief app switch can be slow.
            final healthy = session.socket!.id;
            final membership = session.roomGeneration;
            _success(await control({'command': 'delay-profile', 'socketId': healthy}) as Map);
            session.reportForeground(false);
            session.reportForeground(true);
            await session.ensureConnected();
            expect(session.socket!.id, healthy);
            expect(session.roomGeneration, membership);
            final stalled = session.socket!.id;
            _success(await control({'command': 'stall-profile', 'socketId': stalled}) as Map);
            await session.maintainConnection();
            expect(session.socket!.id, stalled);
            await session.maintainConnection();
            expect(session.socket!.id, isNot(stalled));
            expect(session.roomState['id'], 'SMK218');
            expect(session.sessionToken, originalToken);
            expect(session.files.single['id'], localId);
          }
          final ticket = await session.mediaTicket(localId);
          _success(ticket);
          expect(ticket.containsKey('headers'), isFalse);
          final ticketUrl = Uri.parse(ticket['url'] as String);
          expect(ticketUrl.path, '/api/files/$localId/download');
          final client = HttpClient();
          try {
            final request = await client.getUrl(ticketUrl);
            request.headers.set('Range', 'bytes=0-3');
            final response = await request.close();
            expect(response.statusCode, 206);
            expect((await response.fold<List<int>>([], (all, data) => all..addAll(data))).length, 4);
          } finally { client.close(force: true); }
          expect(session.myPermissions['control'], isTrue);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(session.chat, isEmpty);

          _success(await peer('chat-message', {'text': 'synthetic-live'}));
          await _eventually(() => session.chat.length == 1);
          final messageId = session.chat.single['id'];
          expect(session.danmaku.length, 1);
          _success(await session.sendChat('synthetic-app-live'));
          await _eventually(() => session.chat.length == 2);
          _success(
            await peer('chat-message', {
              'text': 'synthetic-other-room',
            }, name: 'carol'),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
          expect(session.chat.length, 2);
          final foreignEvents =
              await control({'command': 'events', 'peer': 'carol'}) as List;
          expect(
            foreignEvents.where((dynamic e) => e['event'] == 'chat-message'),
            hasLength(1),
          );

          var candidate = session.files.single['id'] as String;
          if (withSources) {
            _success(
              await session.sourceV2Post(
                'configure',
                body: {
                  'platform': 'iptv',
                  'credentials': {'grant': 'synthetic-initial'},
                },
              ),
            );
            final catalog = await session.sourceV2Post(
              'catalog',
              body: {'providerId': 'live'},
            );
            _success(catalog);
            final resource = (catalog['entries'] as List).single as Map;
            expect(resource['isLive'], isTrue);
            candidate = resource['id'] as String;
          }
          final version = session.selectionVersion!;
          _success(
            await session.proposeSelection(
              candidate,
              selectionVersion: version,
              operationId: 'proposal-veto',
            ),
          );
          await _eventually(() => session.roomState['activeVote'] is Map);
          var vote = session.roomState['activeVote'] as Map;
          _success(
            await peer('selection-vote-cast', {
              'operationId': 'veto',
              'voteId': vote['voteId'],
              'selectionVersion': version,
              'choice': 'reject',
            }),
          );
          await _eventually(() => session.roomState['activeVote'] == null);
          expect(session.playback['fileId'], isEmpty);
          _success(
            await session.proposeSelection(
              candidate,
              selectionVersion: version,
              operationId: 'proposal-approve',
            ),
          );
          await _eventually(() => session.roomState['activeVote'] is Map);
          vote = session.roomState['activeVote'] as Map;
          _success(
            await peer('selection-vote-cast', {
              'operationId': 'approve',
              'voteId': vote['voteId'],
              'selectionVersion': version,
              'choice': 'agree',
            }),
          );
          await _eventually(() => session.playback['fileId'] == candidate);
          expect(session.selectionVersion, version + 1);
          expect(session.roomState['activeVote'], isNull);
          expect(session.isLivePlayback, withSources);
          if (withSources) {
            final resolved = await session.sourceV2Post(
              'resolve',
              body: {'resourceId': candidate},
            );
            _success(resolved);
            expect(resolved['mode'], 'authorized-direct');
            expect(resolved['expiresAt'], isA<int>());
          }

          _success(
            await session.playbackCommand(
              'rate',
              rate: 1.5,
              operationId: 'baseline-rate',
            ),
          );
          _success(
            await session.startTemporaryRate(2, operationId: 'rate-hold'),
          );
          await _eventually(() => session.playback['playbackRate'] == 2);
          _success(
            await session.restoreTemporaryRate(
              'rate-hold',
              operationId: 'rate-release',
            ),
          );
          await _eventually(() => session.playback['playbackRate'] == 1.5);
          _success(
            await session.startTemporaryRate(2, operationId: 'superseded-hold'),
          );
          _success(
            await session.playbackCommand(
              'rate',
              rate: 1.25,
              operationId: 'newer-rate',
            ),
          );
          final staleRate = await session.restoreTemporaryRate(
            'superseded-hold',
            operationId: 'late-release',
          );
          expect(staleRate['code'] ?? staleRate['error'], 'STALE_RATE');
          expect(session.playback['playbackRate'], 1.25);
          if (withSources) {
            _success(
              await session.sourceV2Post(
                'configure',
                body: {
                  'platform': 'iptv',
                  'credentials': {'grant': 'synthetic-rotation'},
                },
              ),
            );
            await _eventually(() => session.playback['fileId'] == '');
            expect(session.isLivePlayback, isFalse);
            final revoked = await session.sourceV2Post(
              'resolve',
              body: {'resourceId': candidate},
            );
            expect(revoked['success'], isFalse);
          }

          final oldGeneration = session.roomGeneration;
          _success(await session.switchRoom('RTWO'));
          expect(session.myPermissions['control'], isFalse);
          expect(session.isLivePlayback, isFalse);
          expect(session.chat, isEmpty);
          expect(session.danmaku, isEmpty);
          _success(await session.switchRoom('SMK218'));
          expect(session.myPermissions['control'], isTrue);
          expect(session.roomGeneration, isNot(oldGeneration));
          expect(session.roomState['chat'], isEmpty);
          await _eventually(() => session.chat.length == 2);
          expect(session.chat.any((m) => m['id'] == messageId), isTrue);
          expect(session.danmaku, isEmpty);
          final stale = await session.socket!.timeout(3000).emitWithAckAsync(
            'chat-message',
            {
              'roomId': 'SMK218',
              'generation': oldGeneration,
              'text': 'synthetic-stale',
            },
          );
          expect(stale['code'], 'STALE_REQUEST');
          expect(
            session.decodeRoomEvent(session.socket!, {
              'roomId': 'SMK218',
              'generation': oldGeneration,
              'payload': [],
            }),
            isNull,
          );
          expect(session.savedUsername, isEmpty);
          expect(session.savedPassword, isEmpty);
          final token = session.sessionToken;
          final previousSocket = session.socket!.id;
          final previousGeneration = session.roomGeneration;
          final historyIds = session.chat.map((m) => m['id']).toList();
          _success(await control({
            'command': 'drop-transport',
            'socketId': previousSocket,
          }) as Map);
          await _eventually(() =>
              session.socket!.connected &&
              session.socket!.id != previousSocket &&
              session.roomGeneration != null &&
              session.roomGeneration != previousGeneration);
          await session.currentHistoryReady.timeout(const Duration(seconds: 4));
          expect(session.sessionToken == token, isTrue);
          expect(session.roomState['id'], 'SMK218');
          expect(session.chat.map((m) => m['id']), historyIds);
          expect(session.danmaku, isEmpty);
          _success(await peer('chat-message', {'text': 'other-after-drop'}, name: 'carol'));
          _success(await peer('chat-message', {'text': 'local-after-drop'}));
          await _eventually(() => session.chat.length >= historyIds.length + 1);
          expect(session.chat.last['text'] == 'local-after-drop', isTrue);
          expect(session.chat.length, historyIds.length + 1);
          expect(session.chat.take(historyIds.length).map((m) => m['id']), historyIds);
          final beforeRestart = session.roomGeneration;
          _success(await control({'command': 'restart'}) as Map);
          await _eventually(() => session.roomGeneration != null &&
              session.roomGeneration != beforeRestart && session.users.isNotEmpty);
          expect(session.roomState['id'], 'SMK218');
          expect(session.sessionToken, token);
          expect(session.myPermissions['control'], isTrue);
          expect(session.playback, isNotEmpty);
          _success(await session.login(username: 'alice', password: 'synthetic-password'));
          expect(session.roomState['id'], 'SMK218');
          // A changed room password invalidates remembered-room access on the server.
          _success(await control({'command': 'protect'}) as Map);
          _success(await session.login(username: 'alice', password: 'synthetic-password'));
          expect(session.roomState['id'], 'LOBBY');
          _success(await control({
            'command': 'end-session',
            'socketId': session.socket!.id,
          }) as Map);
          await _eventually(() => !session.connected);
          await session.maintainConnection();
          await session.ensureConnected();
          expect(session.serverDisconnected, isTrue);
          expect(session.recoveringRoom, isFalse);
          expect(session.connected, isFalse);
          expect(session.roomGeneration, isNull);
          await session.reconnectManually();
          expect(session.connected, isTrue);
          expect(session.roomState['id'], 'LOBBY');
          expect(session.serverDisconnected, isFalse);
          await session.logout();
          expect(session.sessionToken, isNull);
          expect(session.roomGeneration, isNull);
          expect(session.me, isEmpty);
          expect(await session.connectServer(boot['url'] as String, allowFallback: false), isTrue);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(session.roomGeneration, isNull);
          expect(session.me, isEmpty);
          _success(await session.login(username: 'alice', password: 'synthetic-password'));
          final alternative = (boot['url'] as String).replaceFirst('127.0.0.1', 'localhost');
          expect(await session.connectServer(alternative, allowFallback: false), isTrue);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(session.roomGeneration, isNull);
          expect(session.sessionToken, isNull);
          expect(session.me, isEmpty);
        }, _LoopbackHttp());
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}

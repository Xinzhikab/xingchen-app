import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:socket_io_client/src/manager.dart';
import 'package:sw_app/session.dart';

class _Socket extends io.Socket {
  _Socket()
    : super(
        Manager(uri: 'http://test.invalid', options: {'autoConnect': false}),
        '/',
        {},
      ) {
    connected = true;
  }
  final sent = <String>[];
  Function? held;
  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    sent.add(event);
    if (event == 'user-login' || event == 'room-switch') {
      ack?.call({
        'success': true,
        'roomEventEnvelope': 1,
        'chatHistoryMode': 'local',
        'generation': sent.length,
        'room': {
          'id': data['roomId'],
          'chat': [],
          'capabilities': {'growth': true, 'roomModeration': true},
        },
        'user': {'username': 'synthetic'},
      });
    } else if (event == 'growth' || event == 'room-moderate') {
      held = ack;
    } else {
      ack?.call({'success': false});
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'quickwin requests require capabilities and cannot return old-room state',
    () async {
      final session = AppSession.forTesting()..baseUrl = 'http://test.invalid';
      final socket = _Socket();
      session.bindSocketForTesting(socket);
      expect((await session.growth('get'))['success'], isFalse);
      expect(
        (await session.moderateRoom('kick', username: 'synthetic'))['success'],
        isFalse,
      );
      expect(socket.sent, isEmpty);
      await session.login(
        username: 'synthetic',
        password: 'synthetic',
        roomId: 'ROOMA',
      );
      final oldGrowth = session.growth('ranking');
      final held = socket.held!;
      await session.switchRoom('ROOMB');
      held({
        'success': true,
        'profile': {'xp': 500},
        'ranking': [],
      });
      expect((await oldGrowth)['code'], 'STALE_REQUEST');
      expect(session.roomState['id'], 'ROOMB');
      expect(session.sessionToken, isNull);
    },
  );
}

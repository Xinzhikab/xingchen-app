// Run explicitly against a patched server checkout with XC_SERVER_DIR set.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';

void main() {
  test('删房后重连保留登录，释放房主名额，允许重新建房', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await Process.start('node', [
      '../server-patches/room-detach/fixture.cjs',
      Platform.environment['XC_SERVER_DIR']!,
    ]);
    final auth = AuthService.instance;
    addTearDown(() async {
      await auth.logout();
      await server.stdin.close();
      await server.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          server.kill();
          return -1;
        },
      );
    });
    final line = await server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    final config = jsonDecode(line);
    final result = await auth.login(
      serverUrl: config['url'],
      username: 'tester',
      password: config['password'],
    );
    expect(result.success, isTrue);
    expect(auth.room.value, isNull);
    expect(
      await auth.changeRoom(
        'One',
        '',
        create: true,
        creationCode: config['first'],
        customRoomId: 'FIRST',
      ),
      isNull,
    );
    expect(auth.ownedRoomId, 'FIRST');
    auth.reportPlayer(true);
    final recovered = Completer<void>();
    var dropped = false;
    void observe() {
      if (!auth.signedIn.value) dropped = true;
      if (!auth.recovering.value &&
          auth.room.value == null &&
          !recovered.isCompleted) {
        recovered.complete();
      }
    }

    auth.recovering.addListener(observe);
    auth.signedIn.addListener(observe);
    addTearDown(() {
      auth.recovering.removeListener(observe);
      auth.signedIn.removeListener(observe);
    });
    server.stdin.writeln('delete');
    await recovered.future.timeout(const Duration(seconds: 8));
    expect(dropped, isFalse);
    expect(auth.signedIn.value, isTrue);
    expect(auth.room.value, isNull);
    expect(auth.ownsRoom, isFalse);
    expect(
      await auth.changeRoom(
        'Two',
        '',
        create: true,
        creationCode: config['second'],
        customRoomId: 'SECOND',
      ),
      isNull,
    );
    expect(auth.room.value?.id, 'SECOND');
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/log.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/smoke_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('小测日志仅写允许的字段，冷启动轮转，拒绝上传', () async {
    final dir = await Directory.systemTemp.createTemp('xc-diagnostics-');
    addTearDown(() => dir.delete(recursive: true));
    await Log.init(directory: dir);
    const secret = 'private-value';
    Log.i('chat', secret);
    Log.e('player', StateError(secret), StackTrace.fromString(secret));
    Log.event(
      Diag.sourceError,
      op: secret,
      code: secret,
      error: FormatException(secret),
    );
    Log.event(
      Diag.sourceError,
      op: 'rules',
      code: 'STALE_REQUEST',
      status: 401,
      ms: 370,
    );
    final result = await AppSession.forTesting().sourceV2Post(
      'room-drive',
      body: {'action': 'list', 'token': secret, 'name': secret},
    );
    expect(result['success'], false);
    final current = await Log.readCurrentTextTail();
    expect(current, isNot(contains(secret)));
    expect(current, contains('STALE_REQUEST'));
    expect(current, contains('status=401'));
    expect(current, contains('ms=370'));
    expect(current, contains('room-drive'));
    expect(current, contains('op=list'));
    expect(current, contains('FORBIDDEN'));
    await Log.init(directory: dir);
    expect(await Log.readCurrentTextTail(previous: true), current);
    expect(await Log.readCurrentTextTail(), isNot(contains('STALE_REQUEST')));
    expect(await Log.readGzippedCurrent(), isNull);
    expect(await Log.readGzippedPrev(), isNull);
  }, skip: !kSmokeBuild);
}

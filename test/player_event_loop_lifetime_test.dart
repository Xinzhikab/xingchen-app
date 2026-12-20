import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
// This regression intentionally exercises the patched internal lifecycle API.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/isolate_event_loop_lifetime.dart';

// Real Dart isolate using the production pump. Native poll is replaced only
// by deterministic NONE/event results; no libmpv, device or network required.
Future<void> worker(List<Object> args) async {
  final parent = args[0] as SendPort;
  final emit = args[1] as bool;
  final input = ReceivePort();
  var stopped = false;
  var sent = false;
  var ack = Completer<void>();
  input.listen((message) {
    if (message == 'stop') stopped = true;
    if (message == 'ack' && !ack.isCompleted) ack.complete();
  });
  parent.send(input.sendPort);
  await runIsolateEventLoop(
    stopped: () => stopped,
    poll: () => emit && !sent ? 42 : null,
    dispatch: (address) {
      sent = true;
      ack = Completer<void>();
      parent.send(address);
      return ack.future;
    },
  );
  input.close();
}

void main() {
  test(
    'NONE yields so a real worker receives stop and exits without kill',
    () async {
      for (var i = 0; i < 20; i++) {
        final life = IsolateEventLoopLifetime();
        final input = ReceivePort();
        await Isolate.spawn(worker, [
          input.sendPort,
          false,
        ], onExit: life.exitPort.sendPort);
        final port = await input.first as SendPort;
        var destroyed = false;
        await life
            .stop(() => port.send('stop'))
            .timeout(const Duration(seconds: 3));
        destroyed = true;
        expect(destroyed, isTrue);
      }
    },
  );

  test('stop during last async callback waits for ACK then onExit, disposal is idempotent', () async {
    final life = IsolateEventLoopLifetime();
    final input = ReceivePort();
    final ready = Completer<SendPort>();
    final entered = Completer<void>();
    final release = Completer<void>();
    final order = <String>[];
    late SendPort port;
    input.listen((message) {
      if (message is SendPort) {
        port = message;
        ready.complete(port);
      } else {
        unawaited(
          life.dispatch(() async {
            entered.complete();
            await release.future;
            order.add('callback');
            port.send('ack');
          }),
        );
      }
    });
    await Isolate.spawn(worker, [
      input.sendPort,
      true,
    ], onExit: life.exitPort.sendPort);
    await ready.future;
    await entered.future;
    var requests = 0;
    final first = life.stop(() {
      requests++;
      port.send('stop');
    });
    final second = life.stop(() {
      requests++;
    });
    expect(identical(first, second), isTrue);
    var destroyed = false;
    final joined = first.then((_) {
      order.add('destroy');
      destroyed = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(destroyed, isFalse);
    release.complete();
    await joined.timeout(const Duration(seconds: 3));
    expect(requests, 1);
    expect(order, ['callback', 'destroy']);
    input.close();
  });

  test('onExit alone cannot release a still-running callback; exit before stop is captured', () async {
    final life = IsolateEventLoopLifetime();
    final release = Completer<void>();
    final callback = life.dispatch(() => release.future);
    await Isolate.spawn(
      (SendPort _) {},
      life.exitPort.sendPort,
      onExit: life.exitPort.sendPort,
    );
    await life.exited;
    var joined = false;
    final stopping = life.stop(() {}).then((_) => joined = true);
    await Future<void>.delayed(Duration.zero);
    expect(joined, isFalse);
    release.complete();
    await callback;
    await stopping;
    expect(joined, isTrue);
  });
}

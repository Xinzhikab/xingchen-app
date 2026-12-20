// Local lifecycle repair for media_kit 1.1.11. See LOCAL_PATCH.md and LICENSE.
import 'dart:async';
import 'dart:isolate';

/// Registers onExit before spawn and joins both the worker and its callbacks.
/// No timer or Isolate.kill can establish that native pointers are unused.
class IsolateEventLoopLifetime {
  IsolateEventLoopLifetime() {
    exitPort.listen((_) {
      if (!_exited.isCompleted) _exited.complete();
    });
  }

  final ReceivePort exitPort = ReceivePort();
  final Completer<void> _exited = Completer<void>();
  final Set<Future<void>> _callbacks = {};
  Future<void>? _stopFuture;

  Future<void> get exited => _exited.future;

  Future<void> dispatch(Future<void> Function() callback) {
    final done = Completer<void>();
    _callbacks.add(done.future);
    () async {
      try {
        await callback();
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      } finally {
        _callbacks.remove(done.future);
      }
    }();
    return done.future;
  }

  Future<void> stop(void Function() requestStop) => _stopFuture ??= () async {
        requestStop();
        await exited;
        // Includes an asynchronous callback active when the worker exited.
        while (_callbacks.isNotEmpty) {
          await Future.wait(_callbacks.toList());
        }
        exitPort.close();
      }();
}

/// Poll must use a finite native timeout. NONE must yield to the event queue,
/// rather than only scheduling a microtask, so stop/ack messages can run.
Future<void> runIsolateEventLoop({
  required bool Function() stopped,
  required int? Function() poll,
  required Future<void> Function(int address) dispatch,
}) async {
  while (!stopped()) {
    final address = poll();
    if (address == null) {
      await Future<void>.delayed(Duration.zero);
    } else {
      // Do not call wait_event again (invalidating its pointer) until the
      // asynchronous consumer has acknowledged this event, even during stop.
      await dispatch(address);
    }
  }
}

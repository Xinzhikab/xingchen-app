import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:socket_io_client/src/manager.dart';
import 'package:sw_app/session.dart';

class _Socket extends io.Socket {
  _Socket() : super(Manager(uri: 'http://test.invalid', options: {'autoConnect': false}), '/', {}) {
    connected = true;
  }
  void push(String text, bool maintenance) => emitEvent([
    'site-settings', {'siteNotice': text, 'maintenance': maintenance},
  ]);
}
class _Http extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('server change and clear discard notice immediately, same server retains push', () {
    final session = AppSession.forTesting()..baseUrl = 'https://a.invalid';
    final old = _Socket(); session.bindSocketForTesting(old);
    old.push('synthetic-a', true);
    expect(session.siteNotice, 'synthetic-a');
    session.baseUrl = 'https://a.invalid';
    expect(session.maintenance, isTrue);
    session.baseUrl = 'https://b.invalid';
    expect(session.siteNotice, isEmpty); expect(session.maintenance, isFalse);
    session.baseUrl = 'https://a.invalid';
    old.push('retired-a', true);
    expect(session.siteNotice, isEmpty);
    final current = _Socket(); session.bindSocketForTesting(current);
    current.push('fresh-a', true);
    old.push('retired-connection', false);
    expect(session.siteNotice, 'fresh-a'); expect(session.maintenance, isTrue);
    session.baseUrl = '';
    expect(session.siteNotice, isEmpty); expect(session.maintenance, isFalse);
  });

  test('late GET after A B A or newer push never replaces current notice', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = StreamController<HttpRequest>();
      final iterator = StreamIterator(requests.stream);
      server.listen(requests.add);
      addTearDown(() async { await iterator.cancel(); await requests.close(); });
      final base = 'http://127.0.0.1:${server.port}';
      final session = AppSession.forTesting()..baseUrl = base;
      var source = _Socket(); session.bindSocketForTesting(source);
      Future<void> reply(HttpRequest request, String text) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'siteNotice': text, 'maintenance': true}));
        await request.response.close();
      }
      final first = session.fetchPublicConfig();
      await iterator.moveNext(); final old = iterator.current;
      session.baseUrl = 'https://b.invalid'; session.baseUrl = base;
      source = _Socket(); session.bindSocketForTesting(source);
      source.push('current', false);
      await reply(old, 'old-get');
      expect((await first)['code'], 'STALE_REQUEST');
      expect(session.siteNotice, 'current'); expect(session.maintenance, isFalse);

      final second = session.fetchPublicConfig();
      await iterator.moveNext(); final pending = iterator.current;
      source.push('newer-push', false);
      await reply(pending, 'older-than-push');
      expect((await second)['code'], 'STALE_REQUEST');
      expect(session.siteNotice, 'newer-push'); expect(session.maintenance, isFalse);

      final third = session.fetchPublicConfig();
      await iterator.moveNext(); await reply(iterator.current, 'fresh-get');
      expect((await third)['success'], isTrue);
      expect(session.siteNotice, 'fresh-get'); expect(session.maintenance, isTrue);

      final fourth = session.fetchPublicConfig();
      await iterator.moveNext(); final earlier = iterator.current;
      final fifth = session.fetchPublicConfig();
      await iterator.moveNext(); await reply(iterator.current, 'newest-get');
      expect((await fifth)['success'], isTrue);
      await reply(earlier, 'retired-get');
      expect((await fourth)['code'], 'STALE_REQUEST');
      expect(session.siteNotice, 'newest-get');
    }, _Http());
  });
}

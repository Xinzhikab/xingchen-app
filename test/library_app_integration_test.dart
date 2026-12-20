import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/source_v2_session.dart';

class _Http extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('双端真实会话：收藏、房间片单、历史删除、换房隔离', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('xc-library-peer-');
      final peer = await Process.start('node', [
        'test/fixtures/library_peer.cjs',
        dir.path,
      ]);
      final sessions = <AppSession>[], models = <LibrarySources>[];
      peer.stderr.drain<void>();
      addTearDown(() async {
        for (final m in models) {
          m.dispose();
          m.source.dispose();
        }
        for (final s in sessions) {
          s.socket?.dispose();
          s.dio?.close(force: true);
        }
        peer.stdin.writeln('stop');
        await peer.exitCode.timeout(
          const Duration(seconds: 6),
          onTimeout: () {
            peer.kill();
            return -1;
          },
        );
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final url = await peer.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 10));
      for (final name in ['owner', 'reader']) {
        final s = AppSession.forTesting();
        sessions.add(s);
        expect(await s.connectServer(url, allowFallback: false), true);
        expect(
          (await s.login(
            username: name,
            password: 'synthetic-password',
            roomId: 'RONE',
          ))['success'],
          true,
        );
        final model = LibrarySources(SessionSourceV2Controller(s))
          ..bindIdentity(url, name, 'RONE');
        models.add(model);
        await model.refresh();
        expect(model.source.libraryActivity, true);
      }
      final owner = models.first, reader = models.last;
      final resource = owner.resources.single;
      expect(await owner.setFavorite(resource, true), true);
      await owner.loadFavorites();
      expect(owner.favoriteCount, 1);
      expect(reader.favoriteCount, 0);
      final created = await owner.activity('playlist-create', {
        'name': '双端',
        'scope': 'room',
      });
      expect(created?['success'], true);
      final list = await reader.activity('playlists');
      final row = (list!['items'] as List).single;
      expect(row['canEdit'], false);
      final change = {
        'id': row['id'],
        'revision': row['revision'],
        'add': [resource.work],
      };
      expect(
        (await reader.activity('playlist-edit', {
          'changes': [change],
        }))?['success'],
        true,
      );
      expect(
        (await owner.activity('playlist-edit', change))?['code'],
        'REVISION_CONFLICT',
      );
      expect(owner.episodeHistory.length, 2);
      final last = owner.episodeHistory.first;
      final account = sessions.first;
      final snapshot = <String, dynamic>{
        'libraryEpisode': true,
        'roomId': 'RONE',
        'membership': account.roomMembershipEpoch,
        'seriesKey': last['work'],
        'episodeId': last['episodeId'],
        'lastWatchTime': last['updated'],
      };
      account.replaceLibraryHistory([snapshot]);
      account.onEpisodesRemoved = owner.forgetHistory;
      expect(
        (await account.deleteWatchHistory(
          items: [
            {...snapshot, 'lastWatchTime': 0},
          ],
        ))['success'],
        false,
      );
      expect(
        (await account.deleteWatchHistory(
          items: [
            {...snapshot},
          ],
        ))['success'],
        true,
      );
      expect(account.history, isEmpty);
      expect(owner.historyRows, isEmpty);
      await owner.loadHistory();
      expect(owner.historyRows, isEmpty);
      expect(owner.episodeHistory.length, 1);
      expect((await sessions.last.switchRoom('RTWO'))['success'], true);
      reader.bindIdentity(url, 'reader', 'RTWO');
      await reader.refresh();
      expect(reader.resources, isEmpty);
      expect((await reader.activity('playlists'))?['items'], isEmpty);
    }, _Http());
  });
}

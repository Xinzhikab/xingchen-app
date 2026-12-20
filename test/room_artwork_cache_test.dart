import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/room_artwork_cache.dart';
import 'package:sw_app/source_v2.dart';

import 'source_v2_test.dart' show bind, resource;

class MemoryDisk implements RoomArtworkCache {
  final entries = <String, Uint8List>{};
  @override
  Future<Uint8List?> read(String key) async => entries[key];
  @override
  Future<void> write(String key, Uint8List bytes) async {
    entries[key] = bytes;
  }

  @override
  Future<void> remove(String key) async {
    entries.remove(key);
  }
}

void main() {
  test('re-login reuses only authorized images for this account, server, room and artwork', () async {
    final disk = MemoryDisk();
    int images = 0;
    Future<SourceV2Controller> login(
      String user,
      String room, {
      String server = 'server',
      String title = 'A',
    }) async {
      final source = SourceV2Controller(
        artworkCache: disk,
        artworkAccount: () => [server, user, room],
        post: (action, body) async {
          if (action == 'metadata') {
            images++;
            return {'success': true, 'data': 'AQID'};
          }
          return {
            'success': true,
            'entries': [
              {...resource(), 'work': 'film'},
            ],
            'works': [
              {
                'uid': 'film',
                'title': title,
                'artwork': ['poster', 'backdrop'],
              },
            ],
          };
        },
      );
      addTearDown(source.dispose);
      bind(source, scope: 'login');
      expect(await source.loadArtwork('film', 'poster'), isNull);
      await source.list();
      expect(await source.loadArtwork('film', 'poster'), [1, 2, 3]);
      return source;
    }

    await login('alice', 'a');
    final again = await login('alice', 'a');
    expect(images, 1);
    await again.loadArtwork('film', 'backdrop');
    expect(images, 2);
    await login('bob', 'a');
    await login('alice', 'b');
    await login('alice', 'a', server: 'other');
    await login('alice', 'a', title: 'B');
    expect(images, 6);
    expect(disk.entries.keys.every((key) => !key.contains('alice')), isTrue);
    bind(again, scope: 'gone', enabled: false);
    expect(await again.loadArtwork('film', 'poster'), isNull);
  });
}

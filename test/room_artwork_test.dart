import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/screens/home_playback_card.dart';
import 'package:sw_app/screens/source_discovery.dart';
import 'package:sw_app/source_v2.dart';

import 'source_v2_test.dart' show bind, resource, resourceId;

const image = {
  'success': true,
  'data': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SourceV2Controller source;
  late LibrarySources library;
  late Future<Map<String, dynamic>> Function(String) respond;
  final requests = <String>[];
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    requests.clear();
    respond = (_) async => image;
    source = SourceV2Controller(
      post: (action, body) async {
        if (action == 'metadata') {
          final slot = body['slot'] as String;
          requests.add(slot);
          return respond(slot);
        }
        return {
          'success': true,
          'entries': [
            {...resource(), 'work': 'film'},
          ],
          'works': [
            {
              'uid': 'film',
              'title': '合成作品',
              'artwork': ['poster', 'backdrop'],
            },
          ],
        };
      },
    );
    bind(source, scope: 'A');
    library = LibrarySources(source)..bindIdentity('server', 'user', 'A');
    await library.refresh();
  });
  tearDown(() {
    library.dispose();
    source.dispose();
  });

  Widget card({String room = 'A', String id = resourceId}) => MaterialApp(
    home: Scaffold(
      body: HomePlaybackCard(
        library: library,
        room: {'id': room},
        playback: {'fileId': id, 'roomId': room},
        files: [
          {'id': id, 'title': '合成作品'},
        ],
        onEnter: () {},
        onPick: () {},
        onJoin: () {},
      ),
    ),
  );

  testWidgets('首页只取本房正在播放的授权文件，已有横图首帧复用，切房立即隐藏', (tester) async {
    await source.loadArtwork('film', 'backdrop');
    await tester.pumpWidget(card());
    expect(find.byType(RoomArtwork), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<ResizeImage>());
    await tester.pumpWidget(card(id: 'different'));
    expect(find.byType(RoomArtwork), findsNothing);
    await tester.pumpWidget(card(room: 'B'));
    expect(find.byType(RoomArtwork), findsNothing);
    await tester.pumpWidget(card());
    bind(source, scope: 'B');
    await tester.pump();
    expect(find.byType(RoomArtwork), findsNothing);
    expect(requests, ['backdrop']);
  });

  testWidgets('首页横图不可用时显示同作品海报', (tester) async {
    respond = (slot) async => slot == 'poster' ? image : {'success': false};
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    expect(requests, ['backdrop', 'poster']);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<ResizeImage>());
  });

  test('并发共用一次请求，切房后旧结果不可写回，相同作品重新取图', () async {
    final wait = Completer<Map<String, dynamic>>();
    respond = (_) => wait.future;
    final old = source.loadArtwork('film', 'poster');
    final duplicate = source.loadArtwork('film', 'poster');
    expect(requests, ['poster']);
    bind(source, scope: 'B');
    library.bindIdentity('server', 'user', 'B');
    await library.refresh();
    respond = (_) async => image;
    final fresh = await source.loadArtwork('film', 'poster');
    wait.complete(image);
    expect(await old, isNull);
    expect(await duplicate, isNull);
    expect(fresh, isNotNull);
    expect(
      identical(fresh, await source.loadArtwork('film', 'poster')),
      isTrue,
    );
    expect(requests, ['poster', 'poster']);
    await library.refresh();
    expect(source.cachedArtwork('film', 'poster'), isNull);
  });

  test('失败不缓存，重试可恢复，撤权后不再取图', () async {
    respond = (_) async => {'success': true, 'data': 'invalid!'};
    expect(await source.loadArtwork('film', 'poster'), isNull);
    respond = (_) async => image;
    expect(await source.loadArtwork('film', 'poster'), isNotNull);
    bind(source, scope: 'A', enabled: false);
    expect(await source.loadArtwork('film', 'poster'), isNull);
    expect(requests, ['poster', 'poster']);
  });
}

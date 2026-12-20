import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/platform_content_open.dart';
import 'package:sw_app/player/player_official_content.dart';
import 'package:sw_app/player/player_source_playback.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  testWidgets(
    'device fallback opens fixed official page only after explicit component tap',
    (tester) async {
      const channel = MethodChannel('top.syncwe.sw_app/update');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerOfficialContent(
              content: const SourceAppAuthorization(
                'bilibili-app',
                'BV1234567890',
                false,
              ),
              opener: OfficialContentOpener.forDevice(),
            ),
          ),
        ),
      );
      expect(calls, isEmpty);
      await tester.tap(find.text('在官方应用中打开'));
      await tester.pump();
      expect(calls.single.method, 'openUrl');
      expect(calls.single.arguments, {
        'url': 'https://www.bilibili.com/video/BV1234567890/',
      });
      expect(find.textContaining('已请求官方入口打开'), findsOneWidget);
    },
  );
  testWidgets('late official open result cannot annotate another content ID', (
    tester,
  ) async {
    final ack = Completer<bool>();
    final opener = OfficialContentOpener(
      adapters: {'bilibili-app': (_) => ack.future},
    );
    Widget content(String id) => MaterialApp(
      home: Scaffold(
        body: PlayerOfficialContent(
          content: SourceAppAuthorization('bilibili-app', id, false),
          opener: opener,
        ),
      ),
    );
    await tester.pumpWidget(content('first_synthetic'));
    await tester.tap(find.text('在官方应用中打开'));
    await tester.pump();
    await tester.pumpWidget(content('second_synthetic'));
    ack.complete(true);
    await tester.pump();
    expect(find.textContaining('已请求官方入口打开'), findsNothing);
    expect(find.text('内容 ID second_synthetic'), findsOneWidget);
  });
  test('app/feed modes carry IDs without opening any media stream', () async {
    for (final mode in ['app-sync', 'feed-sync']) {
      var opens = 0;
      final player = PlayerSourcePlayback(
        resolve: (_) async => {
          'success': true,
          'mode': mode,
          'provider': mode == 'app-sync' ? 'bilibili-app' : 'douyin-feed',
          'contentId': 'synthetic_id',
        },
        open: (_, _, _, _) async {
          opens++;
          return true;
        },
        stop: () {},
        invalidate: () {},
      );
      await player.sync(
        scope: Object(),
        mediaId: 'opaque-id',
        selectionVersion: 1,
        enabled: true,
        isLive: false,
      );
      expect(player.appContent!.contentId, 'synthetic_id');
      expect(opens, 0);
      player.clear();
      expect(player.appContent, isNull);
      player.dispose();
    }
  });

  testWidgets(
    'official opener requires explicit tap and missing adapter offers manual fallback',
    (tester) async {
      var calls = 0;
      final opener = OfficialContentOpener(
        adapters: {
          'bilibili-app': (_) async {
            calls++;
            return true;
          },
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerOfficialContent(
              content: const SourceAppAuthorization(
                'bilibili-app',
                'synthetic_id',
                false,
              ),
              opener: opener,
            ),
          ),
        ),
      );
      expect(calls, 0);
      await tester.tap(find.text('在官方应用中打开'));
      await tester.pump();
      expect(calls, 1);
      expect(find.textContaining('已请求官方入口打开'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerOfficialContent(
              key: const ValueKey('missing'),
              content: const SourceAppAuthorization(
                'hongguo-app',
                'synthetic_id',
                false,
              ),
              opener: OfficialContentOpener(),
            ),
          ),
        ),
      );
      await tester.tap(find.text('在官方应用中打开'));
      await tester.pump();
      expect(find.textContaining('搜索内容 ID'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

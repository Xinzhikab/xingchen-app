import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/platform_stream.dart';
import 'package:sw_app/platform_content_open.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  test(
    'feed opens public content only through an explicit device adapter',
    () async {
      var calls = 0;
      final opener = OfficialContentOpener(
        adapters: {
          'douyin-feed': (content) async {
            expect(content.contentId, '123456');
            expect(content.feed, isTrue);
            calls++;
            return true;
          },
        },
      );
      expect(
        (await opener.open(
          const SourceAppAuthorization('douyin-feed', '123456', true),
          roomGeneration: 0,
        )).status,
        OfficialContentOpenStatus.opened,
      );
      expect(
        (await opener.open(
          const SourceAppAuthorization('douyin-feed', '123456', false),
          roomGeneration: 0,
        )).status,
        OfficialContentOpenStatus.denied,
      );
      expect(calls, 1);
    },
  );
  const id = '00000000-0000-4000-8000-000000000001';
  final now = DateTime(2026);
  PlatformStreamRequest request(int generation, {String contentId = id}) =>
      PlatformStreamRequest(
        type: PlatformContentType.bilibiliLive,
        contentId: contentId,
        roomGeneration: generation,
        qualityKey: '400',
      );
  Map<String, dynamic> direct() => {
    'success': true,
    'mode': 'authorized-direct',
    'url': 'https://media.synthetic.invalid/live',
    'expiresAt': now.add(const Duration(seconds: 60)).millisecondsSinceEpoch,
  };

  test(
    'licensed public direct preserves non-revocable status without expiry',
    () async {
      final resolver = createLivePlatformStreamResolver(
        authorize: (_) async => true,
        now: () => now,
        post: (_, _) async => {
          'success': true,
          'mode': 'licensed-public-direct',
          'url': 'https://public.synthetic.invalid/live.m3u8',
          'expiresAt': null,
          'revocable': false,
        },
      );
      final result = await resolver.resolve(request(0));
      expect(result.status, PlatformStreamStatus.ready);
      expect(result.expiresAt, isNull);
      expect(result.authorization, isA<SourcePublicAuthorization>());
      expect(
        (result.authorization as SourcePublicAuthorization).revocable,
        isFalse,
      );
      expect(result.streams.single.headers, isEmpty);
    },
  );

  test('missing trusted source HTTP has no legacy resolver fallback', () async {
    final resolver = createLivePlatformStreamResolver(
      authorize: (_) async => true,
    );
    expect(
      (await resolver.resolve(request(0))).status,
      PlatformStreamStatus.unsupported,
    );
  });

  test(
    'authorized direct resolves opaque resource ID with no private headers',
    () async {
      final calls = <(String, Map<String, dynamic>)>[];
      final resolver = createLivePlatformStreamResolver(
        authorize: (_) async => true,
        now: () => now,
        post: (action, body) async {
          calls.add((action, body));
          return direct();
        },
      );
      final result = await resolver.resolve(request(0));
      expect(result.status, PlatformStreamStatus.ready);
      expect(result.streams.single.headers, isEmpty);
      expect(result.expiresAt, now.add(const Duration(seconds: 60)));
      expect(calls.single.$1, 'resolve');
      expect(calls.single.$2, {'resourceId': id});
      expect(
        (await resolver.resolve(request(0, contentId: '12345'))).status,
        PlatformStreamStatus.failed,
      );
      expect(calls, hasLength(1));
    },
  );

  test('expired or invalid authorization cannot reach playback', () async {
    for (final expiry in [
      now.millisecondsSinceEpoch,
      now.add(const Duration(seconds: 121)).millisecondsSinceEpoch,
      'invalid',
    ]) {
      final resolver = createLivePlatformStreamResolver(
        authorize: (_) async => true,
        now: () => now,
        post: (_, _) async => {...direct(), 'expiresAt': expiry},
      );
      expect(
        (await resolver.resolve(request(0))).status,
        PlatformStreamStatus.failed,
      );
    }
  });

  test('late private resolve is dropped after room changes', () async {
    final pending = Completer<Map<String, dynamic>>();
    final resolver = createLivePlatformStreamResolver(
      authorize: (_) async => true,
      now: () => now,
      post: (_, _) => pending.future,
    );
    final result = resolver.resolve(request(0));
    await Future<void>.delayed(Duration.zero);
    resolver.invalidateRoom();
    pending.complete(direct());
    expect((await result).status, PlatformStreamStatus.cancelled);
  });

  test(
    'official open defaults to honest fallback and blocks feed operations',
    () async {
      final opener = OfficialContentOpener();
      expect(
        (await opener.open(
          const SourceAppAuthorization('bilibili-app', 'BVsynthetic', false),
          roomGeneration: 0,
        )).status,
        OfficialContentOpenStatus.unsupported,
      );
      expect(
        (await opener.open(
          const SourceAppAuthorization('douyin-feed', '123', true),
          roomGeneration: 0,
        )).status,
        OfficialContentOpenStatus.unsupported,
      );
    },
  );

  test(
    'device adapter receives only public content and reports open or failure',
    () async {
      var calls = 0;
      var opened = true;
      final opener = OfficialContentOpener(
        adapters: {
          'bilibili-app': (content) async {
            expect(content.contentId, 'BVsynthetic');
            calls++;
            return opened;
          },
        },
      );
      const content = SourceAppAuthorization(
        'bilibili-app',
        'BVsynthetic',
        false,
      );
      expect(
        (await opener.open(content, roomGeneration: 0)).status,
        OfficialContentOpenStatus.opened,
      );
      opened = false;
      expect(
        (await opener.open(content, roomGeneration: 0)).status,
        OfficialContentOpenStatus.failed,
      );
      expect(
        (await opener.open(
          const SourceAppAuthorization(
            'bilibili-app',
            'https://private.invalid',
            false,
          ),
          roomGeneration: 0,
        )).status,
        OfficialContentOpenStatus.denied,
      );
      expect(calls, 2);
    },
  );

  test('official adapter exceptions are fixed text and late outcomes are cancelled', () async {
    final pending = Completer<bool>();
    final opener = OfficialContentOpener(
      adapters: {
        'bilibili-app': (_) => pending.future,
        'hongguo-app': (_) async => throw StateError('private-address'),
      },
    );
    final failed = await opener.open(
      const SourceAppAuthorization('hongguo-app', '123', false),
      roomGeneration: 0,
    );
    expect(failed.status, OfficialContentOpenStatus.failed);
    expect(failed.message, isNot(contains('private-address')));
    final result = opener.open(
      const SourceAppAuthorization('bilibili-app', '123', false),
      roomGeneration: 0,
    );
    opener.invalidateRoom();
    pending.complete(true);
    expect((await result).status, OfficialContentOpenStatus.cancelled);
    expect(
      (await opener.open(
        const SourceAppAuthorization('bilibili-app', '123', false),
        roomGeneration: 0,
      )).status,
      OfficialContentOpenStatus.cancelled,
    );
  });
}

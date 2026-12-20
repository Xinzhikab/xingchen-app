import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/platform_stream.dart';
import 'package:sw_app/player/player_platform_stream.dart';

void main() {
  test(
    'missing or denied per-device authorization never invokes an adapter',
    () async {
      final absent = await resolvePlayerLiveStream(
        resolver: null,
        platform: LivePlatform.bilibili,
        contentId: 'synthetic-room',
      );
      expect(absent.status, PlatformStreamStatus.denied);
      var calls = 0;
      final resolver = PlatformStreamResolver(
        authorize: (_) async => false,
        adapters: {
          PlatformContentType.bilibiliLive: (_) async {
            calls++;
            return PlatformStreamResult(PlatformStreamStatus.ready);
          },
        },
      );
      final denied = await resolvePlayerLiveStream(
        resolver: resolver,
        platform: LivePlatform.bilibili,
        contentId: 'synthetic-room',
      );
      expect(denied.status, PlatformStreamStatus.denied);
      expect(calls, 0);
    },
  );

  test(
    'refresh and quality each reauthorize and preserve device-local streams',
    () async {
      final requests = <PlatformStreamRequest>[];
      final resolver = PlatformStreamResolver(
        authorize: (request) async {
          requests.add(request);
          return true;
        },
        adapters: {
          PlatformContentType.douyinLive: (_) async => PlatformStreamResult(
            PlatformStreamStatus.ready,
            streams: [
              LiveStreamCandidate(
                url: 'https://synthetic.invalid/live',
                headers: const {},
                format: 'flv',
                label: '合成',
              ),
            ],
          ),
        },
      );
      for (final quality in ['', '', 'HD1']) {
        final result = await resolvePlayerLiveStream(
          resolver: resolver,
          platform: LivePlatform.douyin,
          contentId: 'synthetic-room',
          qualityKey: quality,
        );
        expect(result.status, PlatformStreamStatus.ready);
        expect(result.streams.single.format, 'flv');
      }
      expect(requests.map((r) => r.qualityKey), ['', '', 'HD1']);
    },
  );

  test(
    'room/account invalidation drops late authorization and stream result',
    () async {
      for (final invalidateDuringAuthorization in [true, false]) {
        final authorized = Completer<bool>();
        final stream = Completer<PlatformStreamResult>();
        var calls = 0;
        final resolver = PlatformStreamResolver(
          authorize: (_) => authorized.future,
          adapters: {
            PlatformContentType.bilibiliLive: (_) {
              calls++;
              return stream.future;
            },
          },
        );
        final pending = resolvePlayerLiveStream(
          resolver: resolver,
          platform: LivePlatform.bilibili,
          contentId: 'old-synthetic-room',
        );
        if (invalidateDuringAuthorization) resolver.invalidateRoom();
        authorized.complete(true);
        await Future<void>.delayed(Duration.zero);
        if (!invalidateDuringAuthorization) resolver.invalidateRoom();
        stream.complete(
          PlatformStreamResult(
            PlatformStreamStatus.ready,
            streams: [
              LiveStreamCandidate(
                url: 'https://synthetic.invalid/late',
                headers: const {},
                format: 'flv',
                label: '',
              ),
            ],
          ),
        );
        expect((await pending).status, PlatformStreamStatus.cancelled);
        expect(calls, invalidateDuringAuthorization ? 0 : 1);
      }
    },
  );
}

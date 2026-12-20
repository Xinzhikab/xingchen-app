import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/playable_source.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  final now = DateTime.utc(2026, 12, 20);
  final url = Uri.parse('https://media.invalid/a.M3U8?ticket=private');
  test(
    'authorized rule VOD enables native HLS prebuffer without exposing the URL',
    () {
      final source = PlayableSource.authorized(
        SourcePublicAuthorization(url),
        live: false,
      );
      expect(source.hls, isTrue);
      expect(source.canUseRanges, isFalse);
      expect(source.cacheOptions()['cache-pause-initial'], 'yes');
      expect(source.cacheOptions()['demuxer-readahead-secs'], '45');
      expect(
        source.cacheOptions(lowMemory: true)['demuxer-readahead-secs'],
        '20',
      );
      expect(source.toString(), isNot(contains('private')));
      expect(source.headers, isEmpty);
      expect(
        () => PlayableSource.authorized(
          const SourceAppAuthorization('feed', '1', true),
          live: false,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'live, file and ordinary URLs clear a previous HLS buffering policy',
    () {
      final headers = {'Referer': 'https://example.invalid/view'};
      final live = PlayableSource(
        'https://media.invalid/live',
        live: true,
        format: 'hls',
        headers: headers,
      );
      headers.clear();
      expect(live.headers, isNotEmpty);
      expect(() => live.headers.clear(), throwsUnsupportedError);
      expect(live.cacheOptions()['cache-pause-initial'], 'no');
      expect(live.cacheOptions()['demuxer-readahead-secs'], '3');
      expect(PlayableSource('file:///local.m3u8').local, isTrue);
      final file = PlayableSource('https://media.invalid/a.mp4?q=x.m3u8');
      expect(file.hls, isFalse);
      expect(file.cacheOptions()['cache-pause-initial'], 'no');
      expect(file.cacheOptions()['cache-pause-wait'], '1');
    },
  );
  test('refresh hint, actual expiry and relay capabilities stay distinct', () {
    final file = Uri.parse('https://media.invalid/file.mp4');
    final hint = PlayableSource.authorized(
      SourceDirectAuthorization.providerDirect(file, now),
      live: false,
    );
    expect(hint.canUseRanges, isTrue);
    expect(hint.canOpen(now), isTrue);
    expect(hint.refreshAt, now);
    expect(hint.expiresAt, isNull);
    final relay = hint.relay(Uri.parse('http://127.0.0.1:5123/token'));
    expect(relay.headers, isEmpty);
    expect(relay.cacheOptions()['cache-pause-wait'], '3');
    expect(() => hint.relay(file), throwsFormatException);
    for (final grant in [
      SourceDirectAuthorization(file, now),
      SourceRoomFileAuthorization(file, now),
    ]) {
      final source = PlayableSource.authorized(grant, live: false);
      expect(source.canOpen(now), isFalse);
      expect(source.canUseRanges, isFalse);
      expect(source.refreshAt, isNull);
    }
    expect(
      PlayableSource.authorized(
        SourceDirectAuthorization.providerDirect(url, now),
        live: false,
      ).canUseRanges,
      isFalse,
    );
  });
}

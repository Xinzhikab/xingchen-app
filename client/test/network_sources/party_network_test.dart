import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/party_source.dart';
import 'package:xingchen/party_covers.dart';
import 'package:xingchen/party_favorite_button.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/video_danmaku.dart';

import 'ui_test_support.dart';

Map<String, dynamic> playback(PartySource source) => {
  'fileId': 'remote:${source.descriptor}',
  'remote': source.fields,
};

void main() {
  test('公网 URL 确定性 ID、字段序列化与解析', () {
    const url = 'https://media.example/video.m3u8?signature=synthetic';
    final source = PartySource.network(
      url: url,
      title: ' 合成影片 ',
      referer: 'https://rules.example/play?q=private#fragment',
    );
    expect(
      source.descriptor,
      'net://${sha256.convert(utf8.encode(url)).toString().substring(0, 16)}',
    );
    expect(source.fields, {
      'quarkPath': source.descriptor,
      'url': url,
      'name': '合成影片',
      'referer': 'https://rules.example/play',
      'isLive': false,
    });
    final restored = PartySource.parse(playback(source))!;
    expect(restored.isNetwork, isTrue);
    expect(restored.video, isNull);
    expect(restored.platform, isNull);
    expect(restored.networkUrl, url);
    expect(restored.networkReferer, 'https://rules.example/play');
    expect(restored.fields, source.fields);
    expect(source.descriptor, isNot(contains('signature')));
    expect(
      PartySource.network(url: 'http://8.8.8.8/video.mp4', title: '').title,
      '网络影片',
    );
  });

  for (final url in [
    'file:///tmp/video.mp4',
    'ftp://example.com/a',
    'https://user:pass@example.com/a',
    'http://localhost/a',
    'http://127.0.0.1/a',
    'http://10.1.1.1/a',
    'http://172.16.1.1/a',
    'http://192.168.1.1/a',
    'http://169.254.169.254/a',
    'http://[::1]/a',
    'http://[fc00::1]/a',
    'http://[::ffff:127.0.0.1]/a',
    'http://0x7f000001/a',
    'http://2130706433/a',
  ]) {
    test(
      '拒绝不安全播放 URL $url',
      () => expect(
        () => PartySource.network(url: url, title: '合成'),
        throwsFormatException,
      ),
    );
  }
  test('限制 URL / referer 长度并拒绝凭据标题', () {
    expect(
      () => PartySource.network(
        url: 'https://media.example/${'x' * 2048}',
        title: '合成',
      ),
      throwsFormatException,
    );
    for (final title in [
      'cookie=synthetic',
      'TOKEN=synthetic',
      'Authorization: marker',
      'https://private.example/x',
      'title\nheader',
    ]) {
      expect(
        () => PartySource.network(
          url: 'https://media.example/video.mp4',
          title: title,
        ),
        throwsFormatException,
      );
    }
    for (final referer in [
      'http://127.0.0.1/',
      'file:///tmp/test',
      'https://rules.example/${'x' * 512}',
    ]) {
      expect(
        PartySource.network(
          url: 'https://media.example/video.mp4',
          title: '合成',
          referer: referer,
        ).networkReferer,
        isNull,
      );
    }
    expect(
      PartySource.network(
        url: 'https://media.example/video.mp4',
        title: '星' * 300,
      ).title.runes.length,
      256,
    );
  });
  test('远程快照 URL/ID 篡改或敏感标题安全拒绝', () {
    final source = PartySource.network(
      url: 'https://media.example/movie.mp4',
      title: '影片',
    );
    for (final remote in [
      {...source.fields, 'url': 'http://127.0.0.1/a'},
      {...source.fields, 'url': 'https://other.example/movie.mp4'},
      {...source.fields, 'name': 'cookie=synthetic'},
      {...source.fields, 'isLive': true},
    ]) {
      expect(
        PartySource.parse({
          'fileId': 'remote:${source.descriptor}',
          'remote': remote,
        }),
        isNull,
      );
    }
    expect(
      PartySource.parse({
        'fileId': 'remote:net://bad',
        'remote': source.fields,
      }),
      isNull,
    );
    expect(
      PartySource.parse({'fileId': 'remote:${source.descriptor}'}),
      isNull,
    );
    expect(
      PartySource.parse({'fileId': 'remote:bili://BV1xx411c7mD/12/1'})!
          .video!
          .cid,
      12,
    );
    expect(
      PartySource.parse({'fileId': 'remote:live://huya/33'})!.roomId,
      '33',
    );
  });

  for (final (scheme, ip) in [
    ('http', '8.8.8.8'),
    ('https', '8.8.8.8'),
    ('https', '198.18.0.1'),
    ('https', '198.19.1.2'),
    ('https', 'fc00::1'),
    ('https', '::ffff:198.18.0.1'),
  ]) {
    test('$scheme / $ip 网络片源直接交给 RoomInterface，不调用 B站或直播解析', () async {
      final auth = NetworkTestAuth();
      final source = PartySource.network(
        url: '$scheme://media.example/video.mp4',
        title: '影片',
        referer: 'https://rules.example/',
      );
      final room = Room.parse({
        ...auth.room.value!.data,
        'playback': {...playback(source), 'isPlaying': true, 'currentTime': 12},
      })!;
      auth.room.value = room;
      final link = RoomInterface(
        auth,
        room,
        room.files,
        dnsLookup: (host) async {
          expect(host, 'media.example');
          return [InternetAddress(ip)];
        },
      );
      addTearDown(link.dispose);
      final params = await link.resolve(bangumiId: 1);
      expect(params.videoUrl, source.networkUrl);
      expect(
        params.httpHeaders.keys,
        unorderedEquals(['user-agent', 'referer']),
      );
      expect(params.httpHeaders['referer'], 'https://rules.example/');
      expect(params.external, isTrue);
      expect(params.isLive, isFalse);
      expect(params.startPositionMs, 12000);
      expect(laneFor(room), VideoLane.none);
      expect(auth.requests, isEmpty);
    });
  }

  testWidgets('网络片源不挂载收藏操作，不触发封面平台空指针', (tester) async {
    final source = PartySource.network(
      url: 'https://media.example/video.mp4',
      title: '影片',
    );
    await tester.pumpWidget(
      networkTestApp(
        PartyFavoriteButton(
          source: source,
          current: () => true,
          liveDetail: () => null,
          videoDetail: () => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('收藏视频'), findsNothing);
    final cover = PartyCovers();
    expect(cover.watch(source).value, '');
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  for (final ips in [
    <String>[],
    ['127.0.0.1'],
    ['10.0.0.1'],
    ['169.254.169.254'],
    ['0.0.0.0'],
    ['::1'],
    ['fc40::1'],
    ['fd00::1'],
    ['172.16.0.1'],
    ['192.168.1.1'],
    ['100.64.0.1'],
    ['198.18.0.1', '10.0.0.1'],
    ['fe80::1'],
    ['::'],
    ['::ffff:192.168.1.1'],
    ['8.8.8.8', '192.168.1.1'],
  ]) {
    test('网络播放 DNS 拒绝非全公网结果 $ips', () async {
      final auth = NetworkTestAuth();
      final source = PartySource.network(
        url: 'https://media.example/video.mp4',
        title: '合成',
      );
      final room = Room.parse({
        ...auth.room.value!.data,
        'playback': playback(source),
      })!;
      auth.room.value = room;
      final link = RoomInterface(
        auth,
        room,
        room.files,
        dnsLookup: (_) async => ips.map(InternetAddress.new).toList(),
      );
      addTearDown(link.dispose);
      var delivered = false;
      await expectLater(
        link.resolve(bangumiId: 1, onResolvedFile: (_) => delivered = true),
        throwsFormatException,
      );
      expect(delivered, isFalse);
    });
  }

  test('网络播放 DNS 等待期间房间变化阻止迟到 URL', () async {
    final auth = NetworkTestAuth();
    final source = PartySource.network(
      url: 'https://media.example/video.mp4',
      title: '合成',
    );
    final room = Room.parse({
      ...auth.room.value!.data,
      'playback': playback(source),
    })!;
    auth.room.value = room;
    final pending = Completer<List<InternetAddress>>();
    final link = RoomInterface(
      auth,
      room,
      room.files,
      dnsLookup: (_) => pending.future,
    );
    addTearDown(link.dispose);
    final work = link.resolve(bangumiId: 1);
    auth.room.value = Room.parse({...room.data, 'generation': 2});
    pending.complete([InternetAddress('8.8.8.8')]);
    await expectLater(work, throwsStateError);
  });
}

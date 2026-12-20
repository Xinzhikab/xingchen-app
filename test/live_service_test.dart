import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/session.dart';

Uint8List _buildSingleEntryZip(String fileName, Uint8List payload) {
  final nameBytes = utf8.encode(fileName);
  final compressed = ZLibCodec(raw: true).encode(payload);
  final out = BytesBuilder();

  // Local file header (30 + nameLen)
  final lfh = ByteData(30);
  lfh.setUint32(0, 0x04034b50, Endian.little);
  lfh.setUint16(4, 20, Endian.little);
  lfh.setUint16(8, 8, Endian.little); // deflate
  lfh.setUint32(18, compressed.length, Endian.little);
  lfh.setUint32(22, payload.length, Endian.little);
  lfh.setUint16(26, nameBytes.length, Endian.little);
  out.add(lfh.buffer.asUint8List());
  out.add(nameBytes);
  out.add(compressed);

  final cdOffset = out.length;
  // Central directory header (46 + nameLen)
  final cd = ByteData(46);
  cd.setUint32(0, 0x02014b50, Endian.little);
  cd.setUint16(4, 20, Endian.little);
  cd.setUint16(6, 20, Endian.little);
  cd.setUint16(10, 8, Endian.little);
  cd.setUint32(20, compressed.length, Endian.little);
  cd.setUint32(24, payload.length, Endian.little);
  cd.setUint16(28, nameBytes.length, Endian.little);
  cd.setUint32(42, 0, Endian.little);
  out.add(cd.buffer.asUint8List());
  out.add(nameBytes);

  final cdSize = out.length - cdOffset;
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, 1, Endian.little);
  eocd.setUint16(10, 1, Endian.little);
  eocd.setUint32(12, cdSize, Endian.little);
  eocd.setUint32(16, cdOffset, Endian.little);
  out.add(eocd.buffer.asUint8List());

  return out.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('LiveService descriptors and URL parsing', () {
    test('fakeUrl and quarkDescriptor round-trip via parseDescriptor', () {
      final bUrl = LiveService.fakeUrl(LivePlatform.bilibili, '21452505');
      expect(bUrl, 'https://live.syncwe/bilibili/21452505');
      final bp = LiveService.parseDescriptor(bUrl);
      expect(bp?.platform, LivePlatform.bilibili);
      expect(bp?.roomId, '21452505');

      final dDesc = LiveService.quarkDescriptor(LivePlatform.douyin, '646454278948');
      expect(dDesc, 'live://douyin/646454278948');
      final dp = LiveService.parseDescriptor(dDesc);
      expect(dp?.platform, LivePlatform.douyin);
      expect(dp?.roomId, '646454278948');

      expect(LiveService.parseDescriptor('https://hongguo.cdn/1/2'), isNull);
    });

    test('parseUserInput parses direct URLs, IDs, and share copy without network', () async {
      final svc = LiveService.I;

      final b = await svc.parseUserInput('https://live.bilibili.com/h5/7734200?from=share');
      expect(b?.platform, LivePlatform.bilibili);
      expect(b?.roomId, '7734200');

      final d = await svc.parseUserInput('我正在看主播直播 https://live.douyin.com/80017709309 快来一起看！');
      expect(d?.platform, LivePlatform.douyin);
      expect(d?.roomId, '80017709309');

      final rawNum = await svc.parseUserInput('998877', preferredPlatform: LivePlatform.douyin);
      expect(rawNum?.platform, LivePlatform.douyin);
      expect(rawNum?.roomId, '998877');

      final mobileDy = await svc.parseUserInput('https://m.live.douyin.com/h5/507939628780?from=share');
      expect(mobileDy?.platform, LivePlatform.douyin);
      expect(mobileDy?.roomId, '507939628780');

      expect(
        LiveService.matchDouyinReflowRoomId(
          'https://webcast.amemv.com/douyin/webcast/reflow/7713253420884085544?sec_user_id=MS4wLjAB',
        ),
        '7713253420884085544',
      );
      expect(
        LiveService.matchDouyinReflowRoomId(
          'https://www.iesdouyin.com/share/live/7713253420884085544?u_code=abc',
        ),
        '7713253420884085544',
      );
    });

    test('parseSimpleLiveFollowBytes parses JSON and ZIP while keeping only Bilibili and Douyin', () {
      final sample = jsonEncode({
        'follows': [
          {
            'id': 'bilibili_21452505',
            'siteId': 'bilibili',
            'roomId': '21452505',
            'userName': 'B站测试主播',
            'face': 'https://i0.hdslb.com/a.jpg',
          },
          {
            'id': 'douyin_646454278948',
            'siteId': 'douyin',
            'roomId': '646454278948',
            'userName': '抖音测试主播',
          },
          {
            'id': 'huya_998877',
            'siteId': 'huya',
            'roomId': '998877',
            'userName': '虎牙应被过滤',
          },
          {
            'id': 'douyu_112233',
            'siteId': 'douyu',
            'roomId': '112233',
            'userName': '斗鱼应被过滤',
          },
        ],
      });

      final jsonRes = LiveService.parseSimpleLiveFollowBytes(
        Uint8List.fromList(utf8.encode(sample)),
      );
      expect(jsonRes.error, isEmpty);
      expect(jsonRes.biliCount, 1);
      expect(jsonRes.douyinCount, 1);
      expect(jsonRes.skippedOther, 2);
      expect(jsonRes.rooms.map((e) => e.platform), [
        LivePlatform.bilibili,
        LivePlatform.douyin,
      ]);

      final zipBytes = _buildSingleEntryZip(
        'follow.json',
        Uint8List.fromList(utf8.encode(sample)),
      );
      final zipRes = LiveService.parseSimpleLiveFollowBytes(zipBytes);
      expect(zipRes.error, isEmpty);
      expect(zipRes.biliCount, 1);
      expect(zipRes.douyinCount, 1);
      expect(zipRes.skippedOther, 2);
    });

    test('sharing preserves follows and never transfers credentials', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = LiveService.I;
      await svc.ensureLoaded();
      svc.favorites = [
        const LiveRoomInfo(
          platform: LivePlatform.bilibili,
          roomId: '21452505',
          title: '测试直播间',
          anchorName: '测试君',
          living: true,
        ),
      ];
      await svc.saveWebDavConfig(
        url: 'https://dav.example.com/dav',
        dir: '/simple_live_app',
        user: 'u1',
        pass: 'p1',
      );
      await svc.saveCookies(bilibili: 'SESSDATA=abc', douyin: 'ttwid=xyz');

      final code = await svc.exportShareCode();
      expect(code.startsWith('SWLIVE1:'), isTrue);
      final payload = LiveService.previewShareCode(code)!;
      expect(payload.containsKey('cookies'), isFalse);
      expect(payload.containsKey('webdav'), isFalse);
      final oldOptions = LiveService.previewShareCode(await svc.exportShareCode(
        includeCookies: true, includeWebDav: true,
      ))!;
      expect(oldOptions.containsKey('cookies'), isFalse);
      expect(oldOptions.containsKey('webdav'), isFalse);

      // Simulate partner phone importing the share code
      svc.favorites = [];
      await svc.saveWebDavConfig(url: '', dir: '/simple_live_app', user: '', pass: '');
      await svc.saveCookies(bilibili: 'local-bili', douyin: 'local-douyin');

      // Old share codes may carry credentials. Only public follows are imported.
      final legacyPayload = {...payload,
        'cookies': {'bilibili': 'foreign-bili', 'douyin': 'foreign-douyin'},
        'webdav': {'url': 'https://synthetic.invalid', 'user': 'foreign', 'pass': 'foreign'},
      };
      final legacyCode = 'SWLIVE1:${base64UrlEncode(zlib.encode(utf8.encode(jsonEncode(legacyPayload))))}';

      final imported = await svc.importShareCode('快复制这段：$legacyCode');
      expect(imported.error, isEmpty);
      expect(imported.hasWebDav, isFalse);
      expect(imported.hasCookies, isFalse);
      expect(imported.summary?.biliCount, 1);
      expect(svc.biliCookie, 'local-bili');
      expect(svc.douyinCookie, 'local-douyin');
      expect(svc.webdavUrl, isEmpty);
      expect(svc.favorites.single.roomId, '21452505');

      final backup = await svc.importFromSimpleLiveBytes(Uint8List.fromList(
        utf8.encode(jsonEncode(legacyPayload)),
      ));
      expect(backup.summary?.cookiesImported, isNot(isTrue));
      expect(svc.biliCookie, 'local-bili');
      expect(svc.douyinCookie, 'local-douyin');
      final saved = await SharedPreferences.getInstance();
      expect(saved.getString('live_cookie_bilibili'), isNull);
      expect(saved.getString('live_cookie_douyin'), isNull);
    });

    test('AppSession detects live playback and preserves live title', () {
      final s = AppSession.I;
      s.remotePlayback = {
        'url': 'https://live.syncwe/douyin/80017709309',
        'quarkPath': 'live://douyin/80017709309',
        'name': '📺 [抖音] Mr.Bean · 聊天室',
      };
      s.playback = {'fileId': 'remote:uuid-test'};

      expect(s.isLivePlayback, isTrue);
      expect(s.currentTitle, '📺 [抖音] Mr.Bean · 聊天室');

      s.remotePlayback = {};
      s.playback = {};
      expect(s.isLivePlayback, isFalse);
    });

    test('parseDouyinRoomFromHtml handles nested stream_url and stream_data without truncation', () {
      const sampleHtml = r'self.__next_f.push([1,"26:{\"roomInfo\":{\"room\":{\"id_str\":\"7713253420884085544\",\"status\":2,\"title\":\"进来学习五分钟\",\"owner\":{\"nickname\":\"夜风解说\"},\"cover\":{\"url_list\":[\"https://img.example.com/a.jpg?x=1\u0026y=2\"]},\"stream_url\":{\"flv_pull_url\":{\"FULL_HD1\":\"http://pull-flv.example.com/uhd.flv?expire=1\u0026sign=abc\",\"HD1\":\"http://pull-flv.example.com/hd.flv?expire=1\u0026sign=def\"},\"hls_pull_url_map\":{\"FULL_HD1\":\"http://pull-hls.example.com/uhd.m3u8?expire=1\u0026sign=ghi\"},\"stream_data\":\"$13\"}}}})"]);';
      final parsed = LiveService.parseDouyinRoomFromHtml(sampleHtml, '507939628780');
      expect(parsed, isNotNull);
      expect(parsed!['status'], 2);
      expect(parsed['title'], '进来学习五分钟');
      expect((parsed['owner'] as Map)['nickname'], '夜风解说');
      final su = parsed['stream_url'] as Map;
      expect((su['flv_pull_url'] as Map)['FULL_HD1'],
          'http://pull-flv.example.com/uhd.flv?expire=1&sign=abc');
      expect((su['hls_pull_url_map'] as Map)['FULL_HD1'],
          'http://pull-hls.example.com/uhd.m3u8?expire=1&sign=ghi');
    });

    test('parseDouyinRoomFromHtml preserves triple-escaped nested JSON strings inside roomInfo', () {
      const sampleHtml =
          r'self.__next_f.push([1,"26:{\"roomInfo\":{\"room\":{\"id_str\":\"7713253420884085544\",\"status\":2,\"title\":\"上分教学\",\"extra\":\"{\\\"id\\\":463,\\\"name\\\":\\\"小心心\\\"}\",\"owner\":{\"nickname\":\"世一露娜\"},\"stream_url\":{\"flv_pull_url\":{\"HD1\":\"http://pull-flv.example.com/hd.flv?a=1\u0026b=2\"},\"hls_pull_url_map\":{\"HD1\":\"http://pull-hls.example.com/hd.m3u8?a=1\u0026b=2\"}}}}})"]);';
      final parsed = LiveService.parseDouyinRoomFromHtml(sampleHtml, '507939628780');
      expect(parsed, isNotNull);
      expect(parsed!['id_str'], '7713253420884085544');
      expect(parsed['title'], '上分教学');
      expect((parsed['owner'] as Map)['nickname'], '世一露娜');
      expect(parsed['extra'], '{"id":463,"name":"小心心"}');
      final su = parsed['stream_url'] as Map;
      expect((su['flv_pull_url'] as Map)['HD1'],
          'http://pull-flv.example.com/hd.flv?a=1&b=2');
    });

    test('AppSession partnerOnline trusts explicit offline in couplePartnerProfile over stale friends/users', () {
      final s = AppSession.I;
      s.couplePartner = 'yechen';
      s.couplePartnerProfile = {'username': 'yechen', 'online': false};
      s.users = [
        {'username': 'yechen', 'connectionState': 'online'},
      ];
      s.me = {
        'friends': [
          {'username': 'yechen', 'online': true},
        ],
      };

      expect(s.partnerOnline, isFalse);

      s.couplePartnerProfile = {'username': 'yechen', 'online': true};
      expect(s.partnerOnline, isTrue);

      s.couplePartner = '';
      s.couplePartnerProfile = {};
      s.users = [];
      s.me = {};
    });
  });
}

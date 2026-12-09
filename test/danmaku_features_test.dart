import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/player/danmaku_sticker_store.dart';
import 'package:sw_app/player/live_danmaku_client.dart';

void main() {
  group('Adaptive sticker danmaku sizing', () {
    test('scales conservatively on portrait and larger on landscape', () {
      final portrait = computeAdaptiveStickerBox(
        viewportWidth: 360,
        viewportHeight: 202,
        fontSize: 14,
      );
      final landscape = computeAdaptiveStickerBox(
        viewportWidth: 840,
        viewportHeight: 390,
        fontSize: 18,
      );

      expect(portrait.maxHeight, inInclusiveRange(36.0, 50.0));
      expect(landscape.maxHeight, greaterThan(portrait.maxHeight));
      expect(landscape.maxHeight, lessThanOrEqualTo(96.0));
      expect(portrait.maxWidth, lessThanOrEqualTo(360 * 0.36 + 0.01));
      expect(portrait.spanLanes, greaterThanOrEqualTo(2));
    });

    test('adapts estimatedWidth to aspect ratio within maxWidth clamp', () {
      final wide = computeAdaptiveStickerBox(
        viewportWidth: 800,
        viewportHeight: 400,
        fontSize: 16,
        imageAspectRatio: 2.0,
      );
      final tall = computeAdaptiveStickerBox(
        viewportWidth: 800,
        viewportHeight: 400,
        fontSize: 16,
        imageAspectRatio: 0.5,
      );
      expect(wide.estimatedWidth, greaterThan(tall.estimatedWidth));
      expect(wide.estimatedWidth, lessThanOrEqualTo(wide.maxWidth));
    });
  });

  group('LiveDanmakuClient protocol helpers', () {
    test('md5Hex matches RFC 1321 test vectors', () {
      expect(LiveDanmakuClient.md5Hex(''), 'd41d8cd98f00b204e9800998ecf8427e');
      expect(LiveDanmakuClient.md5Hex('abc'), '900150983cd24fb0d6963f7d28e17f72');
    });

    test('decodes Bilibili zlib-compressed DANMU_MSG packet', () {
      final innerJson = jsonEncode({
        'cmd': 'DANMU_MSG',
        'info': [
          [0, 1, 25, 0xFF80AB],
          '666这波操作太秀了',
          [12345, '星辰观众'],
        ],
      });
      final innerPkt = LiveDanmakuClient.encodeBiliPacket(
        op: 5,
        protoVer: 0,
        body: Uint8List.fromList(utf8.encode(innerJson)),
      );
      final compressed = Uint8List.fromList(zlib.encode(innerPkt));
      final outerPkt = LiveDanmakuClient.encodeBiliPacket(
        op: 5,
        protoVer: 2,
        body: compressed,
      );

      final msgs = LiveDanmakuClient.decodeBiliPackets(outerPkt);
      expect(msgs, hasLength(1));
      expect(msgs.first.sender, '星辰观众');
      expect(msgs.first.text, '666这波操作太秀了');
      expect(msgs.first.color, const Color(0xFFFF80AB));
    });

    test('decodes Douyin gzip Protobuf PushFrame with WebcastChatMessage', () {
      Uint8List pbVarint(int v) {
        final b = BytesBuilder();
        var x = v;
        while (x >= 0x80) {
          b.addByte((x & 0x7F) | 0x80);
          x >>= 7;
        }
        b.addByte(x & 0x7F);
        return b.takeBytes();
      }

      Uint8List pbLen(int field, List<int> data) {
        final b = BytesBuilder();
        b.add(pbVarint((field << 3) | 2));
        b.add(pbVarint(data.length));
        b.add(data);
        return b.takeBytes();
      }

      final userPb = pbLen(3, utf8.encode('抖音老铁'));
      final chatPb = BytesBuilder()
        ..add(pbLen(2, userPb))
        ..add(pbLen(3, utf8.encode('主播真厉害')));
      final msgPb = BytesBuilder()
        ..add(pbLen(1, utf8.encode('WebcastChatMessage')))
        ..add(pbLen(2, chatPb.takeBytes()));
      final respPb = BytesBuilder()
        ..add(pbLen(1, msgPb.takeBytes()))
        ..add(pbLen(5, utf8.encode('ext_token_1')))
        ..add(pbVarint((9 << 3) | 0))
        ..add(pbVarint(1));
      final gz = Uint8List.fromList(gzip.encode(respPb.takeBytes()));
      final frame = LiveDanmakuClient.encodeDouyinPushFrame(
        logId: 98765,
        payloadType: 'msg',
        payload: gz,
      );

      final decoded = LiveDanmakuClient.decodeDouyinPushFrame(frame);
      expect(decoded.logId, 98765);
      expect(decoded.needAck, isTrue);
      expect(decoded.internalExt, 'ext_token_1');
      expect(decoded.messages, hasLength(1));
      expect(decoded.messages.first.sender, '抖音老铁');
      expect(decoded.messages.first.text, '主播真厉害');
    });

    test('computeDouyinMsStub matches SimpleLive MD5 parameter layout', () {
      const roomId = '7300000000000000001';
      const uniqueId = '7311111111111111111';
      final expected = LiveDanmakuClient.md5Hex(
        'live_id=1,aid=6383,version_code=180800,webcast_sdk_version=1.3.0,'
        'room_id=$roomId,sub_room_id=,sub_channel_id=,did_rule=3,'
        'user_unique_id=$uniqueId,device_platform=web,device_type=,ac=,'
        'identity=audience',
      );
      expect(LiveDanmakuClient.computeDouyinMsStub(roomId, uniqueId), expected);
    });
  });

  group('Live danmaku shield words & SimpleLive sync', () {
    test('matches plain keywords case-insensitively and /regex/ safely', () {
      const words = ['广告', 'BOT', r'/^6{3,}$/', '/[unclosed/'];
      expect(LiveDanmakuPrefs.matchShieldWords('加群看广告', words), isTrue);
      expect(LiveDanmakuPrefs.matchShieldWords('hello bot!', words), isTrue);
      expect(LiveDanmakuPrefs.matchShieldWords('66666', words), isTrue);
      expect(LiveDanmakuPrefs.matchShieldWords('66', words), isFalse);
      expect(LiveDanmakuPrefs.matchShieldWords('正常弹幕', words), isFalse);
    });

    test('extractShieldWordsFromBackupBytes parses SimpleLive JSON formats', () {
      final simpleLiveBlocked = Uint8List.fromList(
        utf8.encode(jsonEncode({
          'data': ['刷屏', r'/^6+$/', '  刷屏  ', ''],
        })),
      );
      expect(
        LiveService.extractShieldWordsFromBackupBytes(simpleLiveBlocked),
        ['刷屏', r'/^6+$/'],
      );

      final profileJson = Uint8List.fromList(
        utf8.encode(jsonEncode({
          'shieldList': ['违禁词', '机器人'],
        })),
      );
      expect(
        LiveService.extractShieldWordsFromBackupBytes(profileJson),
        ['违禁词', '机器人'],
      );

      final rawArray = Uint8List.fromList(
        utf8.encode(jsonEncode(['词A', '词B'])),
      );
      expect(
        LiveService.extractShieldWordsFromBackupBytes(rawArray),
        ['词A', '词B'],
      );
    });
  });
}

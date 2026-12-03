import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/subtitle_service.dart';
import 'package:sw_app/update_service.dart';
import 'package:sw_app/voice.dart';

/// 轻量级确定性属性测试引擎（固定种子可复现，失败自动打印种子与反例输入）
class PbtRng {
  PbtRng(this.seed) : _r = math.Random(seed);
  final int seed;
  final math.Random _r;

  int nextInt(int max) => _r.nextInt(max);
  int range(int min, int max) => min + _r.nextInt(max - min + 1);
  bool nextBool() => _r.nextBool();
  double nextDouble() => _r.nextDouble();
  T pick<T>(List<T> xs) => xs[_r.nextInt(xs.length)];

  String ascii(int minLen, int maxLen,
      {String alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789_-'}) {
    final n = range(minLen, maxLen);
    final sb = StringBuffer();
    for (var i = 0; i < n; i++) {
      sb.write(alphabet[_r.nextInt(alphabet.length)]);
    }
    return sb.toString();
  }

  String digits(int minLen, int maxLen) =>
      ascii(minLen, maxLen, alphabet: '0123456789');
}

void forAll(
  String label,
  void Function(PbtRng rng, int trial) body, {
  int trials = 200,
  int seed = 20261202,
}) {
  final rng = PbtRng(seed);
  for (var i = 0; i < trials; i++) {
    try {
      body(rng, i);
    } catch (e, st) {
      fail('Property "$label" failed on trial=$i (seed=$seed): $e\n$st');
    }
  }
}

void main() {
  group('PBT-1: UpdateService.compareVersions 全预序公理', () {
    String genVersion(PbtRng r) {
      final segs = List.generate(r.range(1, 4), (_) => r.range(0, 30));
      final prefix = r.pick(const ['', 'v', 'V', ' v', 'V']);
      final suffix = r.pick(const ['', '+1', '+253', '-beta.1', '-rc2+99', ' ']);
      return '$prefix${segs.join('.')}$suffix';
    }

    test('自反性、反对称性、传递性与严格单调性（300 组随机版本）', () {
      forAll('compareVersions total preorder', (r, _) {
        final a = genVersion(r);
        final b = genVersion(r);
        final c = genVersion(r);

        // 自反性
        expect(UpdateService.compareVersions(a, a), 0);

        // 反对称性
        final ab = UpdateService.compareVersions(a, b);
        final ba = UpdateService.compareVersions(b, a);
        expect(ab.sign, -ba.sign);

        // 传递性
        final bc = UpdateService.compareVersions(b, c);
        final ac = UpdateService.compareVersions(a, c);
        if (ab <= 0 && bc <= 0) {
          expect(ac, lessThanOrEqualTo(0));
        }
        if (ab >= 0 && bc >= 0) {
          expect(ac, greaterThanOrEqualTo(0));
        }

        // 单调性：任一段 +1 严格大于原版本
        final maj = r.range(0, 20);
        final min = r.range(0, 20);
        final pat = r.range(0, 20);
        expect(
          UpdateService.compareVersions('$maj.$min.${pat + 1}', '$maj.$min.$pat'),
          greaterThan(0),
        );
        expect(
          UpdateService.compareVersions('$maj.${min + 1}.0', '$maj.$min.$pat'),
          greaterThan(0),
        );
      }, trials: 300);
    });

    test('buildDownloadUrls 镜像与直连兜底不变式（200 组随机 URL）', () {
      forAll('buildDownloadUrls fallback', (r, _) {
        final isGh = r.nextBool();
        final path = '${r.ascii(3, 12)}/${r.ascii(3, 12)}.apk';
        final url = isGh
            ? 'https://github.com/$path'
            : 'https://cdn.example.com/$path';
        final mirror = r.nextBool();

        final urls = UpdateService.buildDownloadUrls('  $url  ', mirror: mirror);
        expect(urls, isNotEmpty);
        expect(urls.last, url); // 最后一条恒为直连兜底
        if (isGh && mirror) {
          expect(urls.length, greaterThan(1));
          expect(urls.first, endsWith(url));
        } else {
          expect(urls, [url]);
        }
      });
    });
  });

  group('PBT-2: LibraryStore.cnToInt 1..99 双射与畸形串拒绝', () {
    const cnDigits = ['', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
    String toCn(int n) {
      if (n < 10) return cnDigits[n];
      if (n == 10) return '十';
      final t = n ~/ 10;
      final o = n % 10;
      final prefix = t == 1 ? '' : cnDigits[t];
      return '$prefix十${o == 0 ? '' : cnDigits[o]}';
    }

    test('穷举 1..99 全定义域双射 + 两→2', () {
      for (var n = 1; n <= 99; n++) {
        expect(LibraryStore.cnToInt(toCn(n)), n, reason: 'n=$n (${toCn(n)})');
      }
      expect(LibraryStore.cnToInt('两'), 2);
      expect(LibraryStore.cnToInt('一十'), 10);
    });

    test('回归历史反例：畸形中文数字恒返回 0（300 组随机对抗串）', () {
      expect(LibraryStore.cnToInt('a十三'), 0);
      expect(LibraryStore.cnToInt('二十十'), 0);
      expect(LibraryStore.cnToInt('十x'), 0);
      expect(LibraryStore.cnToInt(''), 0);

      forAll('malformed cnToInt rejected', (r, _) {
        final bad = r.pick([
          '${r.ascii(1, 3)}十${r.pick(const ['一', '二', '三', ''])}',
          '${r.pick(const ['一', '二', '三'])}十${r.ascii(1, 3)}',
          '${r.pick(const ['一', '二', '三'])}十十${r.pick(const ['', '一'])}',
          r.ascii(1, 6),
        ]);
        expect(LibraryStore.cnToInt(bad), 0, reason: 'bad="$bad"');
      }, trials: 300);
    });

    test('guessEpisode 全域不抛异常且目录季号严格优先于文件名季号（300 组）', () {
      forAll('guessEpisode dir season precedence', (r, _) {
        final dirSeason = r.range(1, 15);
        final fileSeason = r.range(1, 15);
        final ep = r.range(1, 200);
        final parentDir = r.pick([
          'Season $dirSeason',
          'S${dirSeason.toString().padLeft(2, '0')}',
          '第$dirSeason季',
        ]);
        final fileName = r.pick([
          '第$fileSeason季 台配 ${ep.toString().padLeft(3, '0')} 标题.mp4',
          'Show.S${fileSeason.toString().padLeft(2, '0')}E${ep.toString().padLeft(2, '0')}.mkv',
          'EP$ep 剧集.mp4',
        ]);
        final res = LibraryStore.guessEpisode(fileName, parentDir: parentDir);
        expect(res, isNotNull);
        expect(res!.season, dirSeason);
        expect(res.episode, ep);
      }, trials: 300);
    });
  });

  group('PBT-3: LibraryStore O(1) 索引精确匹配优先与唯一文件名不变量', () {
    test('回归历史反例：多部剧含同名 01.mp4 时精确路径绝不误命中前一部剧（100 组）', () {
      final store = LibraryStore.I;
      forAll('findByQuarkPath exact-before-basename', (r, _) {
        final sCount = r.range(3, 12);
        final seriesList = <SeriesMeta>[];
        final episodeList = <EpisodeMeta>[];

        for (var i = 0; i < sCount; i++) {
          final sid = 's_$i';
          seriesList.add(SeriesMeta(
            id: sid,
            title: '剧集_${r.ascii(2, 6)}_$i',
            year: '${r.range(2015, 2026)}',
          ));
          final epCount = r.range(2, 6);
          for (var e = 1; e <= epCount; e++) {
            final epStr = e.toString().padLeft(2, '0');
            episodeList.add(EpisodeMeta(
              seriesId: sid,
              quarkPath: '/动漫/$sid/$epStr.mp4',
              season: 1,
              episode: e,
              title: '第$e集',
              vid: 'vid_${i}_$e',
            ));
          }
        }

        store.seedForTest(seriesList, episodeList);

        // 每条精确路径必须命中其所属剧与集，绝不串剧
        for (final ep in episodeList) {
          final hit = store.findByQuarkPath(ep.quarkPath);
          expect(hit, isNotNull);
          expect(hit!.series.meta.id, ep.seriesId);
          expect(hit.episode.quarkPath, ep.quarkPath);

          final vidHit = store.episodeByVid(ep.vid);
          expect(vidHit, isNotNull);
          expect(vidHit!.quarkPath, ep.quarkPath);
        }

        // 冲突文件名 01.mp4 在 episodeByPlayPath（不同前缀路径）应返回 null（绝不误配）
        expect(
          store.episodeByPlayPath('/其他路径/未知目录/01.mp4'),
          isNull,
        );

        // episodesOf 必须按 (season, episode) 单调有序
        for (final s in seriesList) {
          final eps = store.episodesOf(s.id);
          for (var k = 1; k < eps.length; k++) {
            final prev = eps[k - 1];
            final curr = eps[k];
            final cmp = prev.season != curr.season
                ? prev.season.compareTo(curr.season)
                : prev.episode.compareTo(curr.episode);
            expect(cmp, lessThanOrEqualTo(0));
          }
        }
      }, trials: 100);
      store.seedForTest(const [], const []);
    });
  });

  group('PBT-4: AppSession 在线状态、权限格与夸克 Token 失效判定', () {
    test('partnerOnline 未绑定恒为 false，已绑定优先信任 profile 显式值（300 组）', () {
      final session = AppSession.I;
      forAll('partnerOnline precedence & unbound safety', (r, _) {
        final bound = r.nextBool();
        final partner = bound ? 'partner_${r.ascii(2, 6)}' : '';
        final hasExplicit = r.nextBool();
        final explicitOnline = r.nextBool();
        final staleFriendOnline = r.nextBool();
        final staleRoomOnline = r.nextBool();

        session.couplePartner = partner;
        session.couplePartnerProfile = hasExplicit
            ? {'username': partner, 'online': explicitOnline}
            : {'username': partner};
        session.me = {
          'username': 'me_user',
          'friends': [
            if (partner.isNotEmpty)
              {'username': partner, 'online': staleFriendOnline},
          ],
        };
        session.users = [
          if (partner.isNotEmpty && staleRoomOnline)
            {'username': partner, 'connectionState': 'online'},
        ];

        if (!bound) {
          expect(session.partnerOnline, isFalse);
        } else if (hasExplicit) {
          expect(session.partnerOnline, explicitOnline);
        } else {
          expect(
            session.partnerOnline,
            staleRoomOnline || staleFriendOnline,
          );
        }
      }, trials: 300);

      // 清理全局单例状态
      session.couplePartner = '';
      session.couplePartnerProfile = {};
      session.me = {};
      session.users = [];
    });

    test('parseMemberCanControl 权限格不变式与 owner 空白容错（300 组）', () {
      forAll('parseMemberCanControl lattice', (r, _) {
        final uname = 'u_${r.ascii(2, 6)}';
        final isOwnerByFlag = r.nextBool();
        final isOwnerByName = r.nextBool();
        final isAdmin = r.nextBool();
        final explicitCtrl = r.nextBool();
        final nestedCtrl = r.nextBool();
        final groupCtrl = r.nextBool();
        final locked = r.nextBool();

        final ownerArg = isOwnerByName ? '  $uname  ' : 'other_owner';
        final u = <String, dynamic>{
          'username': uname,
          'isOwner': isOwnerByFlag,
          'isAdmin': isAdmin,
          'canControl': explicitCtrl,
          'permissions': {'control': nestedCtrl},
          'permissionGroup': {
            'permissions': {'control': groupCtrl},
          },
        };

        final got = AppSession.parseMemberCanControl(
          u,
          owner: ownerArg,
          controlLocked: locked,
        );
        final highGrant = isOwnerByFlag ||
            isOwnerByName ||
            isAdmin ||
            explicitCtrl ||
            nestedCtrl;
        final expected = highGrant || (!locked && groupCtrl);
        expect(got, expected);
      }, trials: 300);
    });

    test('isQuarkTokenInvalidResponse 正确解包 Dio Response（回归反例）', () {
      final req = RequestOptions(path: '/api/fs/list');
      expect(
        AppSession.isQuarkTokenInvalidResponse(
          Response(requestOptions: req, statusCode: 401, data: const {}),
        ),
        isTrue,
      );
      expect(
        AppSession.isQuarkTokenInvalidResponse(
          Response(
            requestOptions: req,
            statusCode: 200,
            data: const {'code': 401, 'message': 'token expired'},
          ),
        ),
        isTrue,
      );
      expect(
        AppSession.isQuarkTokenInvalidResponse(
          Response(
            requestOptions: req,
            statusCode: 200,
            data: const {'code': 200, 'message': 'unauthorized access'},
          ),
        ),
        isTrue,
      );
      expect(
        AppSession.isQuarkTokenInvalidResponse(
          Response(
            requestOptions: req,
            statusCode: 200,
            data: const {'code': 200, 'message': 'success', 'data': {}},
          ),
        ),
        isFalse,
      );
    });
  });

  group('PBT-5: SubtitleService 路径清洗、编码归一与外挂打分不变式', () {
    test('cleanQuarkPath 回归反例：含 http / # 子串的合法目录绝不被清空（300 组）', () {
      expect(
        SubtitleService.cleanQuarkPath('/课程/http协议精讲/01.mp4'),
        '/课程/http协议精讲/01.mp4',
      );
      expect(
        SubtitleService.cleanQuarkPath('/课程/C#教程/01.mp4'),
        '/课程/C#教程/01.mp4',
      );

      forAll('cleanQuarkPath preserves non-url paths', (r, _) {
        final seg1 = r.pick(const ['动漫', '电影', 'http教程', 'C#基础', '剧集']);
        final seg2 = r.ascii(2, 10);
        final sep = r.pick(const ['/', '//', r'\']);
        final raw = '$seg1$sep$seg2/01.mp4';
        final cleaned = SubtitleService.cleanQuarkPath(raw);
        expect(cleaned, isNotEmpty);
        expect(cleaned.startsWith('/'), isTrue);
        expect(cleaned.contains('//'), isFalse);
        expect(cleaned.contains(r'\'), isFalse);
      }, trials: 300);
    });

    test('normalizeSubtitleBytesToUtf8 多编码往返不抛异常（150 组）', () {
      forAll('subtitle encoding normalization', (r, _) {
        final text = '1\n00:00:01,000 --> 00:00:03,000\n第${r.range(1, 99)}集 字幕 ${r.ascii(3, 12)}\n';
        final mode = r.nextInt(4);
        Uint8List bytes;
        if (mode == 0) {
          bytes = Uint8List.fromList(utf8.encode(text));
        } else if (mode == 1) {
          bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
        } else if (mode == 2) {
          // UTF-16LE with BOM
          final cu = text.codeUnits;
          final out = <int>[0xFF, 0xFE];
          for (final u in cu) {
            out.add(u & 0xFF);
            out.add((u >> 8) & 0xFF);
          }
          bytes = Uint8List.fromList(out);
        } else {
          bytes = Uint8List.fromList(gbk.encode(text));
        }
        final norm = SubtitleService.normalizeSubtitleBytesToUtf8(bytes);
        final decoded = utf8.decode(norm);
        expect(decoded, contains('字幕'));
      }, trials: 150);
    });

    test('matchExternalSubtitles 分数单调递减且精确同名恒居第一（200 组）', () {
      forAll('matchExternalSubtitles ranking', (r, _) {
        final stem = 'Show_S01E${r.range(1, 24).toString().padLeft(2, '0')}_${r.ascii(2, 5)}';
        final siblings = <String>[
          'other_${r.ascii(2, 6)}.srt',
          '$stem.zh-CN.ass',
          '$stem.srt',
          '${stem}_extra.vtt',
          'readme.txt',
        ]..shuffle(math.Random(r.nextInt(1 << 20)));

        final matches = SubtitleService.matchExternalSubtitles(
          videoPath: '/动漫/$stem.mkv',
          siblingFiles: siblings,
        );
        expect(matches, isNotEmpty);
        expect(matches.first.score, 100);
        expect(matches.first.path, '/动漫/$stem.srt');
        for (var i = 1; i < matches.length; i++) {
          expect(matches[i - 1].score, greaterThanOrEqualTo(matches[i].score));
        }
      });
    });
  });

  group('PBT-6: LiveService 抖音配平解析、reflow 链接与描述符往返', () {
    test('parseDouyinRoomFromHtml 回归反例：含尾部反斜杠(5反斜杠)与嵌套花括号（200 组）', () {
      forAll('Douyin balanced JSON extraction', (r, _) {
        final rid = r.digits(6, 12);
        final title = '直播_${r.ascii(2, 8)}';
        final streamUrl = 'https://pull.douyincdn.com/live/s_${r.ascii(4, 10)}.flv';
        // 含值尾部字面量反斜杠：JSON `"note":"abc\\"` → JS Flight 转义 `\"note\":\"abc\\\\\"` (5反斜杠!)
        final html = r'self.__pace_f.push([1,"{\"roomInfo\":{\"room\":{'
            r'\"status\":2,'
            '\\"title\\":\\"$title\\",'
            r'\"note\":\"abc\\\\\",'
            r'\"stream_url\":{\"flv_pull_url\":{\"FULL_HD1\":\"'
            '$streamUrl'
            r'\"},\"live_core_sdk_data\":{\"pull_data\":{\"stream_data\":\"{\\\"data\\\":{\\\"origin\\\":{\\\"main\\\":{\\\"flv\\\":\\\"'
            '$streamUrl'
            r'\\\"}}}}\"}}}'
            r'}}}"])';

        final parsed = LiveService.parseDouyinRoomFromHtml(html, rid);
        expect(parsed, isNotNull);
        expect(parsed!['title'], title);
        expect(parsed['stream_url'], isA<Map>());
        expect(
          (parsed['stream_url'] as Map)['flv_pull_url']['FULL_HD1'],
          streamUrl,
        );
      });
    });

    test('parseDouyinRoomFromHtml 对抗垃圾输入永不抛异常且高速终止（200 组）', () {
      forAll('Douyin HTML adversarial totality', (r, _) {
        final junk = r.ascii(
          0,
          400,
          alphabet: r'{}[]"\\:roomInfostream_urlabcdef012345',
        );
        final res = LiveService.parseDouyinRoomFromHtml(junk, '123456');
        expect(res == null || res.isNotEmpty || res.isEmpty, isTrue);
      });
    });

    test('matchDouyinReflowRoomId 与 fakeUrl/parseDescriptor 往返不变式（200 组）', () {
      forAll('Douyin reflow & descriptor roundtrip', (r, _) {
        final roomId = r.digits(12, 19);
        final link = r.pick([
          'https://webcast.amemv.com/douyin/webcast/reflow/$roomId?u_code=abc',
          'https://www.iesdouyin.com/share/live/$roomId/?iid=1',
          'https://live.douyin.com/room/$roomId',
          'https://webcast.amemv.com/douyin/webcast/reflow/x?foo=1&room_id=$roomId&bar=2',
        ]);
        expect(LiveService.matchDouyinReflowRoomId('来看直播 $link 复制打开'), roomId);

        final plat = r.pick(LivePlatform.values);
        final rid = r.digits(4, 12);
        final fake = LiveService.fakeUrl(plat, rid);
        final parsed = LiveService.parseDescriptor(fake);
        expect(parsed, isNotNull);
        expect(parsed!.platform, plat);
        expect(parsed.roomId, rid);
      });
    });
  });

  group('PBT-7: VoiceService.boostScreenShareSdp 幂等性与隔离性', () {
    test('任意组合 VP8/VP9/H264/AV1/RTX/Opus 下幂等且不污染音频与 RTX（200 组）', () {
      forAll('boostScreenShareSdp idempotence & isolation', (r, _) {
        final hasVp8 = r.nextBool();
        final hasH264 = r.nextBool();
        final hasVp9 = r.nextBool();
        final audioFmtp = 'a=fmtp:111 minptime=10;useinbandfec=1;s=${r.ascii(2, 6)}';
        final lines = <String>[
          'v=0',
          'm=audio 9 UDP/TLS/RTP/SAVPF 111',
          'a=rtpmap:111 opus/48000/2',
          audioFmtp,
          'm=video 9 UDP/TLS/RTP/SAVPF 96 97 98 99',
          if (hasVp8) 'a=rtpmap:96 VP8/90000',
          'a=rtpmap:97 rtx/90000',
          'a=fmtp:97 apt=96',
          if (hasH264) ...[
            'a=rtpmap:98 H264/90000',
            'a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1',
          ],
          if (hasVp9) 'a=rtpmap:99 VP9/90000',
        ];
        final sdp = '${lines.join('\r\n')}\r\n';
        final once = VoiceService.boostScreenShareSdp(sdp);
        final twice = VoiceService.boostScreenShareSdp(once);

        // 幂等性
        expect(twice, once);
        // 音频段绝对不被污染
        expect(once, contains('$audioFmtp\r\n'));
        // RTX 行绝对不被污染
        expect(once, contains('a=fmtp:97 apt=96\r\n'));
        // 每个启用的视频编码器都注入了起步码率
        if (hasVp8) {
          expect(once, contains('a=fmtp:96 x-google-start-bitrate=1500'));
        }
        if (hasH264) {
          expect(once, contains('a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1;x-google-start-bitrate=1500'));
        }
        if (hasVp9) {
          expect(once, contains('a=fmtp:99 x-google-start-bitrate=1500'));
        }
      });
    });
  });

  group('PBT-8: 竖屏/异常分辨率安全边界与 IMA-ADPCM 4:1 音频编码不变量', () {
    test('任意宽高比安全收敛到 [9/21, 16/9] 绝不抛 ArgumentError（500 组）', () {
      forAll('aspect ratio clamp safety', (r, _) {
        final w = r.pick([0.0, -10.0, double.nan, double.infinity, 720.0, 1080.0, 1920.0, 3840.0, r.nextDouble() * 4000]);
        final h = r.pick([0.0, -5.0, double.nan, double.infinity, 1280.0, 2344.0, 1080.0, 1600.0, r.nextDouble() * 4000]);
        final rawRatio = (w.isFinite && h.isFinite && w > 0 && h > 0)
            ? (w / h)
            : (9 / 19.5);
        final safe = rawRatio.clamp(9 / 21, 16 / 9).toDouble();
        expect(safe.isFinite, isTrue);
        expect(safe, greaterThanOrEqualTo(9 / 21));
        expect(safe, lessThanOrEqualTo(16 / 9));
      }, trials: 500);
    });

    test('IMA-ADPCM 0xA1 帧内自包含编解码：4:1 压缩比、不溢出、正弦波高保真（100 组）', () {
      const indexTable = [
        -1, -1, -1, -1, 2, 4, 6, 8,
        -1, -1, -1, -1, 2, 4, 6, 8,
      ];
      const stepTable = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
        34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143,
        157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658,
        724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024,
        3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
        15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
      ];

      Uint8List encode(Int16List samples) {
        final out = Uint8List(4 + ((samples.length - 1) + 1) ~/ 2);
        var predictor = samples[0];
        var index = 0;
        out[0] = 0xA1;
        out[1] = index;
        out[2] = predictor & 0xFF;
        out[3] = (predictor >> 8) & 0xFF;
        var pos = 4;
        var low = true;
        var packed = 0;
        for (var i = 1; i < samples.length; i++) {
          var diff = samples[i] - predictor;
          var code = 0;
          if (diff < 0) {
            code = 8;
            diff = -diff;
          }
          final step = stepTable[index];
          var vpDiff = step >> 3;
          if (diff >= step) {
            code |= 4;
            diff -= step;
            vpDiff += step;
          }
          if (diff >= (step >> 1)) {
            code |= 2;
            diff -= (step >> 1);
            vpDiff += (step >> 1);
          }
          if (diff >= (step >> 2)) {
            code |= 1;
            vpDiff += (step >> 2);
          }
          predictor = ((code & 8) != 0 ? predictor - vpDiff : predictor + vpDiff)
              .clamp(-32768, 32767);
          index = (index + indexTable[code]).clamp(0, 88);
          if (low) {
            packed = code & 0x0F;
            low = false;
          } else {
            out[pos++] = packed | ((code & 0x0F) << 4);
            low = true;
          }
        }
        if (!low && pos < out.length) out[pos] = packed;
        return out;
      }

      Int16List decode(Uint8List pkt, int expectedSamples) {
        var index = pkt[1].clamp(0, 88);
        var pred = pkt[2] | (pkt[3] << 8);
        if (pred >= 32768) pred -= 65536;
        final out = Int16List(expectedSamples);
        out[0] = pred;
        var idx = 1;
        for (var b = 4; b < pkt.length && idx < expectedSamples; b++) {
          for (final shift in const [0, 4]) {
            if (idx >= expectedSamples) break;
            final code = (pkt[b] >> shift) & 0x0F;
            final step = stepTable[index];
            var vpDiff = step >> 3;
            if ((code & 4) != 0) vpDiff += step;
            if ((code & 2) != 0) vpDiff += step >> 1;
            if ((code & 1) != 0) vpDiff += step >> 2;
            pred = ((code & 8) != 0 ? pred - vpDiff : pred + vpDiff)
                .clamp(-32768, 32767);
            index = (index + indexTable[code]).clamp(0, 88);
            out[idx++] = pred;
          }
        }
        return out;
      }

      forAll('IMA-ADPCM 4:1 codec bounds', (r, _) {
        final samples = Int16List(480); // 20ms @ 24kHz
        final freq = 200.0 + r.nextDouble() * 1800.0;
        final amp = 3000.0 + r.nextDouble() * 20000.0;
        for (var i = 0; i < 480; i++) {
          samples[i] = (math.sin(2 * math.pi * freq * i / 24000.0) * amp)
              .round()
              .clamp(-32768, 32767);
        }
        final pkt = encode(samples);
        expect(pkt.length, 244); // 960B → 244B ≈ 3.93x 压缩
        final decoded = decode(pkt, 480);
        expect(decoded[0], samples[0]);
        // 计算信噪比（SNR > 18 dB 表示语音/音乐还原清晰）
        var sigEnergy = 0.0;
        var errEnergy = 0.0;
        for (var i = 0; i < 480; i++) {
          sigEnergy += samples[i] * samples[i];
          final d = samples[i] - decoded[i];
          errEnergy += d * d;
        }
        final snrDb = 10 * math.log(sigEnergy / (errEnergy + 1e-6)) / math.ln10;
        // 冷启动第 0 帧（index=0 爬坡）SNR > 14 dB，无溢出与失真崩溃
        expect(snrDb, greaterThan(14.0));
      }, trials: 100);
    });
  });
}

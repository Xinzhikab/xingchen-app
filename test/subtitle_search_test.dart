import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/subtitle_service.dart';

void main() {
  group('SubtitleService online search helpers', () {
    test('parseSearchContext preserves Chinese episode and extracts SxxExx hint', () {
      final ctx = SubtitleService.parseSearchContext(
        '瑞克和莫蒂 · 第1集',
        fileHint:
            '/https:/pan.quark.cn/list#/list/all/abc/video/动漫/瑞克和莫蒂/S01E01.1080p.mkv',
      );
      expect(ctx.cleanQuery, '瑞克和莫蒂 第1集');
      expect(ctx.baseTitle, '瑞克和莫蒂');
      expect(ctx.season, 1);
      expect(ctx.episode, 1);
      expect(ctx.latinQuery, isEmpty);
    });

    test('parseSearchContext builds latinQuery only for real Latin title', () {
      final ctx = SubtitleService.parseSearchContext('Rick and Morty S01E01');
      expect(ctx.baseTitle, 'Rick and Morty');
      expect(ctx.season, 1);
      expect(ctx.episode, 1);
      expect(ctx.latinQuery, 'Rick and Morty S01E01');
    });

    test('relevanceScore rejects unrelated OpenSubtitles results', () {
      const junk = OnlineSubtitleCandidate(
        id: 'os_1',
        title: 'The Odyssey',
        fileName: 'The.Odyssey.2026.zh-CN.srt',
        ext: 'srt',
        language: '简体中文',
        source: 'OpenSub',
        downloadUrl: 'https://example.com/1.srt.gz',
        downloadsCount: 700000,
      );
      const valid = OnlineSubtitleCandidate(
        id: 'xl_1',
        title: '简体[ASS]瑞克和莫蒂S01E01',
        fileName: 'Rick.and.Morty.S01E01.ass',
        ext: 'ass',
        language: '简体',
        source: '迅雷字幕',
        downloadUrl: 'https://example.com/2.ass',
      );

      expect(
        SubtitleService.relevanceScore(
          junk,
          baseTitle: '瑞克和莫蒂',
          season: 1,
          episode: 1,
        ),
        lessThan(-500),
      );
      expect(
        SubtitleService.relevanceScore(
          valid,
          baseTitle: '瑞克和莫蒂',
          season: 1,
          episode: 1,
        ),
        greaterThanOrEqualTo(200),
      );
    });

    test('normalizeSubtitleBytesToUtf8 transcodes GBK and UTF-16LE cleanly', () {
      const sample = '1\n00:00:01,000 --> 00:00:03,000\n瑞克和莫蒂测试字幕\n';
      final gbkBytes = gbk.encode(sample);
      final outFromGbk = SubtitleService.normalizeSubtitleBytesToUtf8(gbkBytes);
      expect(outFromGbk.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(utf8.decode(outFromGbk.sublist(3)), sample);

      // UTF-16LE with BOM
      final units = sample.codeUnits;
      final le = BytesBuilder()..add([0xFF, 0xFE]);
      for (final u in units) {
        le.add([u & 0xFF, (u >> 8) & 0xFF]);
      }
      final outFromUtf16 =
          SubtitleService.normalizeSubtitleBytesToUtf8(le.toBytes());
      expect(outFromUtf16.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(utf8.decode(outFromUtf16.sublist(3)), sample);
    });
  });
}

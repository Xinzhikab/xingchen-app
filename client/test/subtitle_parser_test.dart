import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_models.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_parser.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const srt = '1\n00:00:01,000 --> 00:00:03,250\n<i>你好</i>\n<b>Hello</b>\n\n';
  List<SubtitleCue> parse(String text, String ext) =>
      SubtitleParser.parseBytes(utf8.encode(text), extension: ext);
  Matcher safeError(String message) =>
      isA<SubtitleException>().having((e) => e.toString(), '安全文案', message);

  test('SRT 标签清理并保留双语换行，UTF-8 BOM', () {
    for (final input in [srt, '\uFEFF$srt']) {
      final cues = parse(input, '.SRT');
      expect(cues.single.startMs, 1000);
      expect(cues.single.endMs, 3250);
      expect(cues.single.text, '你好\nHello');
    }
  });
  test('VTT 短时间戳、设置、标签与 NOTE/STYLE 元数据', () {
    const text =
        'WEBVTT\n\nNOTE ignore\n00:00.000 --> 00:01.000\nignored\n\nSTYLE\n::cue { color: red }\n\nidentifier\n01:02.003 --> 01:04.005 align:start\n<c.zh><u>中文</u></c> &amp; <font color="red">English</font>\n';
    final cue = parse(text, 'vtt').single;
    expect(cue.startMs, 62003);
    expect(cue.endMs, 64005);
    expect(cue.text, '中文 & English');
  });
  test('ASS/SSA Format 字段任意排序且 Text 可含逗号与特效', () {
    for (final ext in ['ass', 'ssa']) {
      const text = r'''[Script Info]
Title: ignored
[Events]
Format: Layer, Text, End, Start, Style
Dialogue: 0,{\i1}第一行\NSecond, line\nthird\hword{\i0},0:00:03.50,0:00:01.25,Default
Comment: 0,ignored,0:00:03.00,0:00:01.00,Default
Dialogue: 0,{\p1}m 0 0 l 20 20{\p0},0:00:03.00,0:00:01.00,Default
Dialogue: 0,{\p1}m 0 0{\p0}正常文本,0:00:05.00,0:00:04.00,Default
''';
      final cues = parse(text, ext);
      expect(cues, hasLength(2));
      expect(cues.first.startMs, 1250);
      expect(cues.first.text, '第一行\nSecond, line\nthird word');
      expect(cues.last.text, '正常文本');
    }
  });
  test('ASS 标准格式和 SSA Marked 字段', () {
    for (final first in ['Layer', 'Marked']) {
      final cues = parse(
        '[Events]\nFormat: $first, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,你好,世界',
        'ssa',
      );
      expect(cues.single.text, '你好,世界');
    }
  });
  test('20,000 个未闭合 SRT/VTT 标签线性完成并限制正文', () {
    for (final ext in ['srt', 'vtt']) {
      final watch = Stopwatch()..start();
      final cue = parse(
        '1\n00:00:01,000 --> 00:00:02,000\n${'<' * 20000}尾部',
        ext,
      ).single;
      expect(cue.text, '<' * SubtitleParser.maxCueLength);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    }
  });
  test('20,000 个未闭合 ASS/SSA 标签线性完成并限制正文', () {
    for (final ext in ['ass', 'ssa']) {
      final watch = Stopwatch()..start();
      final cue = parse(
        '[Events]\nFormat: Start, End, Text\n'
        'Dialogue: 0:00:01.00,0:00:02.00,${'{' * 20000}尾部',
        ext,
      ).single;
      expect(cue.text, '{' * SubtitleParser.maxCueLength);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    }
  });
  test('标签闭合、未闭合尾部与 ASS 绘图命令边界保持清理语义', () {
    expect(
      parse(
        '1\n00:00:01,000 --> 00:00:02,000\nA<<i>B</i>C<尾部',
        'srt',
      ).single.text,
      'ABC<尾部',
    );
    final ass = parse(
      '[Events]\nFormat: Start, End, Text\n'
          r'Dialogue: 0:00:01.00,0:00:02.00,A{\p1}m 0 0{\p0}B{\p1x}C{\p1_}D{\i1}E{\p1',
      'ass',
    );
    expect(ass.single.text, r'ABCDE{\p1');
    final hugeCommand = parse(
      '[Events]\nFormat: Start, End, Text\n'
          'Dialogue: 0:00:01.00,0:00:02.00,{\\p${'9' * 20000}}drawing{\\p0}正常',
      'ass',
    );
    expect(hugeCommand.single.text, '正常');
  });
  test('单条正文上限作用于标签清理后且不拆分代理对', () {
    final cue = parse(
      '1\n00:00:01,000 --> 00:00:02,000\n'
          '<i>${'a' * (SubtitleParser.maxCueLength - 1)}😀尾</i>',
      'srt',
    ).single;
    expect(cue.text, 'a' * (SubtitleParser.maxCueLength - 1));
  });
  test('UTF-16 LE/BE 含 BOM，畸形字节容错', () {
    for (final le in [true, false]) {
      final bytes = <int>[
        if (le) ...[255, 254] else ...[254, 255],
      ];
      for (final unit in srt.codeUnits) {
        bytes.addAll(le ? [unit & 255, unit >> 8] : [unit >> 8, unit & 255]);
      }
      expect(
        SubtitleParser.parseBytes(bytes, extension: 'srt').single.text,
        '你好\nHello',
      );
    }
    expect(
      SubtitleParser.parseBytes([...utf8.encode(srt), 255], extension: 'srt'),
      isNotEmpty,
    );
    expect(
      () => SubtitleParser.parseBytes([255, 254, 0], extension: 'srt'),
      throwsA(safeError(SubtitleParser.invalid)),
    );
  });
  test('空、错乱、倒置、无效时间戳与格式安全拒绝', () {
    for (final text in [
      '',
      'private/file.srt secret',
      '1\n00:00:03,000 --> 00:00:01,000\nbad',
      '1\n00:99:00,000 --> 01:00:00,000\nbad',
    ]) {
      expect(
        () => parse(text, 'srt'),
        throwsA(safeError(SubtitleParser.invalid)),
      );
    }
    expect(
      () => parse(srt, 'txt'),
      throwsA(safeError(SubtitleParser.unsupported)),
    );
    expect(
      () => SubtitleParser.parseBytes(
        Uint8List(SubtitleParser.maxBytes + 1),
        extension: 'srt',
      ),
      throwsA(safeError(SubtitleParser.tooLarge)),
    );
  });
  test('按开始时间稳定排序并查找全部重叠长区间字幕', () {
    final cues = parse(
      '1\n00:00:02,000 --> 00:00:04,000\nB\n\n2\n00:00:00,000 --> 01:00:00,000\nlong\n\n3\n00:00:02,000 --> 00:00:03,000\nC\n',
      'srt',
    );
    expect(cues.map((e) => e.text), ['long', 'B', 'C']);
    expect(activeCuesAt(cues, 2500).map((e) => e.text), ['long', 'B', 'C']);
    expect(activeCuesAt(cues, 3000).map((e) => e.text), ['long', 'B']);
    expect(activeCuesAt(cues, 3500 + 500).map((e) => e.text), ['long']);
    expect(activeCuesAt(cues, -1), isEmpty);
    expect(activeCuesAt(cues, 3600000), isEmpty);
    expect(activeCuesAt(const [], 10), isEmpty);
  });
  test('长区间字幕不会被中间过期短字幕遮蔽', () {
    final cues = List<SubtitleCue>.unmodifiable([
      const SubtitleCue(startMs: 0, endMs: 1000000, text: 'long'),
      for (var i = 1; i < 50000; i++)
        SubtitleCue(startMs: i, endMs: i + 1, text: '$i'),
    ]);
    expect(activeCuesAt(cues, 50000).single.text, 'long');
    expect(activeCuesAt(cues, 3).map((e) => e.text), ['long', '3']);
  });
  test('语言中文名称与格式简标', () {
    for (final lang in ['zh', 'chi', 'zho']) {
      expect(PlayerSubtitleTrack(id: lang, language: lang).displayName, '中文');
    }
    expect(
      const PlayerSubtitleTrack(
        id: 'a',
        language: 'chs',
        label: '双语',
        mimeType: 'text/x-ssa',
      ).displayName,
      '简体中文 · 双语 · ASS',
    );
    expect(
      const PlayerSubtitleTrack(
        id: 'b',
        language: 'cht',
        mimeType: 'application/pgs',
      ).displayName,
      '繁体中文 · PGS',
    );
    expect(
      const PlayerSubtitleTrack(
        id: 'c',
        language: 'eng',
        mimeType: 'application/x-subrip',
      ).displayName,
      '英语 · SRT',
    );
    expect(
      const PlayerSubtitleTrack(id: 'd', language: 'jpn').displayName,
      '日语',
    );
  });
  test('偏好持久化、越界钳位与损坏数据兜底', () async {
    SharedPreferences.setMockInitialValues({});
    const preferences = SubtitlePreferences();
    expect((await preferences.load()).fontScale, 1);
    await preferences.save(
      const SubtitleStyleSettings(
        fontScale: 10,
        bottomPaddingFraction: -1,
        background: SubtitleBackgroundStyle.opaque,
      ),
    );
    final loaded = await preferences.load();
    expect(loaded.fontScale, 1.6);
    expect(loaded.bottomPaddingFraction, .04);
    expect(loaded.background.opacity, .78);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(SubtitlePreferences.key, '{broken');
    expect(
      (await preferences.load()).background,
      SubtitleBackgroundStyle.translucent,
    );
    await prefs.setString(
      SubtitlePreferences.key,
      '{"fontScale":-5,"bottomPaddingFraction":3,"background":"invalid"}',
    );
    expect((await preferences.load()).fontScale, .7);
    expect((await preferences.load()).bottomPaddingFraction, .24);
    expect(
      const SubtitleStyleSettings(
        fontScale: double.nan,
        bottomPaddingFraction: double.infinity,
      ).fontScale,
      1,
    );
  });
}

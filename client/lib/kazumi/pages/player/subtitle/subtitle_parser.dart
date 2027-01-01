import 'dart:convert';
import 'dart:typed_data';

import 'subtitle_models.dart';

/// Only fixed, safe messages cross the subtitle input boundary.
class SubtitleException implements Exception {
  const SubtitleException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SubtitleParser {
  static const maxCueLength = 4096;
  static const maxBytes = 10 * 1024 * 1024;
  static const extensions = {'srt', 'vtt', 'ass', 'ssa'};
  static const unsupported = '仅支持 SRT / ASS / SSA / VTT 字幕文件';
  static const tooLarge = '字幕文件超过 10 MiB 上限';
  static const invalid = '未能解析出有效字幕内容';

  static String extensionOf(String name) => name.split('.').last.toLowerCase();

  static List<SubtitleCue> parseBytes(
    List<int> bytes, {
    required String extension,
  }) {
    if (bytes.length > maxBytes) throw const SubtitleException(tooLarge);
    try {
      String text;
      if (bytes.length >= 2 &&
          ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
              (bytes[0] == 0xfe && bytes[1] == 0xff))) {
        final little = bytes[0] == 0xff;
        final units = <int>[];
        for (var i = 2; i + 1 < bytes.length; i += 2) {
          units.add(
            little
                ? bytes[i] | bytes[i + 1] << 8
                : bytes[i] << 8 | bytes[i + 1],
          );
        }
        // Round-trip replaces unpaired UTF-16 surrogates safely.
        text = utf8.decode(
          utf8.encode(String.fromCharCodes(units)),
          allowMalformed: true,
        );
      } else {
        text = utf8.decode(bytes, allowMalformed: true);
      }
      return _parse(text, extension: extension);
    } on SubtitleException {
      rethrow;
    } catch (_) {
      throw const SubtitleException(invalid);
    }
  }

  static List<SubtitleCue> parse(String text, {required String extension}) {
    final ext = extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (!extensions.contains(ext)) throw const SubtitleException(unsupported);
    if (utf8.encode(text).length > maxBytes) {
      throw const SubtitleException(tooLarge);
    }
    return _parse(text, extension: ext);
  }

  static List<SubtitleCue> _parse(String text, {required String extension}) {
    final ext = extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (!extensions.contains(ext)) throw const SubtitleException(unsupported);
    text = text
        .replaceFirst(RegExp('^\uFEFF'), '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final cues = ext == 'ass' || ext == 'ssa' ? _ass(text) : _srt(text);
    if (cues.isEmpty) throw const SubtitleException(invalid);
    final indexed = cues.indexed.toList();
    indexed.sort((a, b) {
      final order = a.$2.startMs.compareTo(b.$2.startMs);
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });
    final result = List<SubtitleCue>.unmodifiable(indexed.map((e) => e.$2));
    _indices[result] = _CueIndex(result);
    return result;
  }

  static int? _time(String raw) {
    final match = RegExp(r'^(?:(\d{1,3}):)?(\d{1,2}):(\d{2})[.,](\d{1,3})$')
        .firstMatch(raw.trim());
    if (match == null) return null;
    final h = int.parse(match[1] ?? '0'),
        m = int.parse(match[2]!),
        s = int.parse(match[3]!);
    if (m > 59 || s > 59) return null;
    return ((h * 60 + m) * 60 + s) * 1000 +
        int.parse(match[4]!.padRight(3, '0'));
  }

  static List<SubtitleCue> _srt(String text) {
    final result = <SubtitleCue>[];
    final lines = const LineSplitter().convert(text);
    var i = 0;
    while (i < lines.length) {
      final line = lines[i++].trim();
      if (line.startsWith('NOTE') || line == 'STYLE' || line == 'REGION') {
        while (i < lines.length && lines[i].trim().isNotEmpty) {
          i++;
        }
        continue;
      }
      final timing = RegExp(r'^(\S+)\s*-->\s*(\S+)').firstMatch(line);
      if (timing == null) continue;
      final start = _time(timing[1]!), end = _time(timing[2]!);
      final body = <String>[];
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        if (lines[i].contains('-->')) break;
        body.add(lines[i++]);
      }
      final value = _limitCue(_html(body.join('\n')));
      if (start != null && end != null && end > start && value.isNotEmpty) {
        result.add(SubtitleCue(startMs: start, endMs: end, text: value));
      }
    }
    return result;
  }

  static String _html(String text) => _stripTags(text, ass: false)
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  static List<SubtitleCue> _ass(String text) {
    final result = <SubtitleCue>[];
    var events = false;
    var format = <String>[];
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.startsWith('[')) {
        events = line.toLowerCase() == '[events]';
        continue;
      }
      if (!events) continue;
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final key = line.substring(0, colon).toLowerCase();
      final body = line.substring(colon + 1).trimLeft();
      if (key == 'format') {
        format = body.split(',').map((e) => e.trim().toLowerCase()).toList();
      } else if (key == 'dialogue') {
        final startAt = format.indexOf('start'),
            endAt = format.indexOf('end'),
            textAt = format.indexOf('text');
        if (startAt < 0 || endAt < 0 || textAt < 0) continue;
        // Text is the only comma-bearing field, even when it isn't last.
        final values = body.split(',');
        if (values.length < format.length) continue;
        final extra = values.length - format.length;
        final fields = <String>[
          ...values.take(textAt),
          values.skip(textAt).take(extra + 1).join(','),
          ...values.skip(textAt + extra + 1),
        ];
        final start = _time(fields[startAt]), end = _time(fields[endAt]);
        final value = _limitCue(_assText(fields[textAt]));
        if (start != null && end != null && end > start && value.isNotEmpty) {
          result.add(SubtitleCue(startMs: start, endMs: end, text: value));
        }
      }
    }
    return result;
  }

  static String _assText(String text) => _stripTags(
    text,
    ass: true,
  ).replaceAll(RegExp(r'\\[Nn]'), '\n').replaceAll(r'\h', ' ');

  static String _limitCue(String text) {
    text = text.trim();
    if (text.length <= maxCueLength) return text;
    // Never split a UTF-16 surrogate pair at the rendering boundary.
    final last = text.codeUnitAt(maxCueLength - 1);
    final end = last >= 0xd800 && last <= 0xdbff
        ? maxCueLength - 1
        : maxCueLength;
    return text.substring(0, end);
  }

  /// Each code unit is visited once, including an unterminated tag's tail.
  /// An unclosed opener remains literal, matching the previous cleanup rules.
  static String _stripTags(String text, {required bool ass}) {
    final open = ass ? 0x7b : 0x3c, close = ass ? 0x7d : 0x3e;
    final result = StringBuffer();
    var cursor = 0, tagStart = -1;
    var drawing = false, nextDrawing = false;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (tagStart < 0) {
        if (unit == open) {
          tagStart = i;
          nextDrawing = drawing;
        }
      } else if (unit == close) {
        if (!drawing) result.write(text.substring(cursor, tagStart));
        drawing = nextDrawing;
        cursor = i + 1;
        tagStart = -1;
      } else if (ass &&
          unit == 0x5c &&
          i + 1 < text.length &&
          text.codeUnitAt(i + 1) == 0x70) {
        // Parse \\p<digits> without integer overflow or rescanning digits.
        var end = i + 2;
        var nonZero = false;
        while (end < text.length) {
          final digit = text.codeUnitAt(end);
          if (digit < 0x30 || digit > 0x39) break;
          nonZero = nonZero || digit != 0x30;
          end++;
        }
        if (end > i + 2) {
          final next = end < text.length ? text.codeUnitAt(end) : 0;
          final word =
              (next >= 0x30 && next <= 0x39) ||
              (next >= 0x41 && next <= 0x5a) ||
              (next >= 0x61 && next <= 0x7a) ||
              next == 0x5f;
          if (!word) nextDrawing = nonZero;
          i = end - 1;
        }
      }
    }
    if (!drawing) result.write(text.substring(cursor));
    return result.toString();
  }
}

final _indices = Expando<_CueIndex>();

/// Indexed interval search preserves every overlapping cue, including long ones.
/// Lists are immutable snapshots; replacing the list creates a fresh index.
List<SubtitleCue> activeCuesAt(List<SubtitleCue> cues, int positionMs) {
  if (cues.isEmpty) return const [];
  final index = _indices[cues] ??= _CueIndex(cues);
  final result = <SubtitleCue>[];
  index.collect(1, 0, index.cues.length, positionMs, result);
  return result;
}

class _CueIndex {
  _CueIndex(List<SubtitleCue> source)
    : cues = source.indexed.toList()
        ..sort((a, b) {
          final order = a.$2.startMs.compareTo(b.$2.startMs);
          return order == 0 ? a.$1.compareTo(b.$1) : order;
        }),
      maxEnd = Int64List(source.length * 4 + 4) {
    if (cues.isNotEmpty) _build(1, 0, cues.length);
  }
  final List<(int, SubtitleCue)> cues;
  final Int64List maxEnd;
  int _build(int node, int lo, int hi) {
    if (hi - lo == 1) return maxEnd[node] = cues[lo].$2.endMs;
    final mid = (lo + hi) ~/ 2;
    final a = _build(node * 2, lo, mid), b = _build(node * 2 + 1, mid, hi);
    return maxEnd[node] = a > b ? a : b;
  }

  void collect(int node, int lo, int hi, int position, List<SubtitleCue> out) {
    if (maxEnd[node] <= position || cues[lo].$2.startMs > position) return;
    if (hi - lo == 1) {
      out.add(cues[lo].$2);
      return;
    }
    final mid = (lo + hi) ~/ 2;
    collect(node * 2, lo, mid, position, out);
    collect(node * 2 + 1, mid, hi, position, out);
  }
}

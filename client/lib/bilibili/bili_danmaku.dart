import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';

import 'bili_models.dart';

class BiliDanmakuItem {
  const BiliDanmakuItem({
    required this.timeSeconds,
    required this.text,
    required this.mode,
    required this.color,
  });
  final double timeSeconds;
  final String text;
  final int mode;
  final int color;

  DanmakuContentItem toCanvasItem() => DanmakuContentItem(
    text,
    type: switch (mode) {
      4 => DanmakuItemType.bottom,
      5 => DanmakuItemType.top,
      _ => DanmakuItemType.scroll,
    },
    color: Color(0xff000000 | color),
    isColorful: color != 0xffffff,
  );
}

class BiliDanmaku {
  // Match each flat d element independently so a broken row can't swallow the
  // next one. No document type, external entities, scripts or HTML rendering.
  static final _row = RegExp(
    r'''<d\s+[^<>]*?\bp\s*=\s*(["'])([^"'<>]*)\1[^<>]*>(<!\[CDATA\[.*?\]\]>|[^<]*)</d\s*>''',
    dotAll: true,
  );
  static final _entity = RegExp(r'&(amp|apos|quot|lt|gt|#\d+|#x[\da-fA-F]+);');
  static String _unescape(String value) {
    if (value.startsWith('<![CDATA[')) {
      return value.substring(9, value.length - 3);
    }
    return value.replaceAllMapped(_entity, (m) {
      final name = m[1]!;
      const symbols = {
        'amp': '&',
        'apos': "'",
        'quot': '"',
        'lt': '<',
        'gt': '>',
      };
      if (symbols.containsKey(name)) return symbols[name]!;
      final hex = name.startsWith('#x');
      final code = int.tryParse(
        name.substring(hex ? 2 : 1),
        radix: hex ? 16 : 10,
      );
      if (code == null ||
          code < 32 ||
          code > 0x10ffff ||
          (code >= 0xd800 && code <= 0xdfff)) {
        return '\ufffd';
      }
      return String.fromCharCode(code);
    });
  }

  static List<BiliDanmakuItem> parse(String xml) {
    final result = <BiliDanmakuItem>[];
    for (final match in _row.allMatches(xml)) {
      // Bound individual nodes before splitting fields or expanding entities.
      if (match[2]!.length > 512 || match[3]!.length > 4096) continue;
      final params = match[2]!.split(',');
      if (params.length < 4) continue;
      final seconds = double.tryParse(params[0]);
      final mode = int.tryParse(params[1]);
      final rgb = int.tryParse(params[3]);
      if (seconds == null ||
          !seconds.isFinite ||
          seconds < 0 ||
          mode == null ||
          mode < 1 ||
          mode > 6 ||
          rgb == null ||
          rgb < 0 ||
          rgb > 0xffffff) {
        continue;
      }
      final text = _unescape(match[3]!).trim();
      if (text.isEmpty || text.length > 300 || text.contains('\ufffd')) {
        continue;
      }
      result.add(
        BiliDanmakuItem(
          timeSeconds: seconds,
          text: text,
          mode: mode,
          color: rgb,
        ),
      );
    }
    result.sort((a, b) => a.timeSeconds.compareTo(b.timeSeconds));
    return result;
  }

  static const maxWireBytes = 4 * 1024 * 1024;
  static const maxXmlBytes = 12 * 1024 * 1024;
  static const wireLimitError = BiliException('弹幕下载超过 4 MiB，已停止读取');

  /// Throwing inside await-for cancels the upstream subscription immediately.
  static Future<String> readXml(Stream<List<int>> chunks) async {
    final decoder = _XmlDecoder();
    await for (final chunk in chunks) {
      decoder.add(chunk);
    }
    return decoder.finish();
  }

  static List<BiliDanmakuItem> decode(List<int> bytes) {
    final decoder = _XmlDecoder()..add(bytes);
    return parse(decoder.finish());
  }
}

class _XmlDecoder {
  final _output = _XmlSink();
  final _prefix = <int>[];
  ByteConversionSink? _input;
  int _received = 0;

  // The XML endpoint can return plain XML, gzip, zlib or raw deflate,
  // including compressed data without a Content-Encoding header.
  ByteConversionSink _start() {
    final a = _prefix[0], b = _prefix[1];
    final gzipHeader = a == 0x1f && b == 0x8b;
    final zlibHeader = (a & 0x0f) == 8 && a <= 0x78 && (a * 256 + b) % 31 == 0;
    if (gzipHeader || zlibHeader) {
      return zlib.decoder.startChunkedConversion(_output);
    }
    // A raw DEFLATE block can itself start with 0x3c ('<').
    final prefix = String.fromCharCodes(_prefix).trimLeft();
    final hasBom = a == 0xef && b == 0xbb && _prefix[2] == 0xbf;
    if (hasBom ||
        prefix.isEmpty ||
        prefix == '<' ||
        prefix.startsWith('<?') ||
        prefix.startsWith('<i') ||
        prefix.startsWith('<!')) {
      return _output;
    }
    return ZLibDecoder(raw: true).startChunkedConversion(_output);
  }

  void add(List<int> bytes) {
    _received += bytes.length;
    if (_received > BiliDanmaku.maxWireBytes) throw BiliDanmaku.wireLimitError;
    var offset = 0;
    try {
      if (_input == null) {
        while (_prefix.length < 4 && offset < bytes.length) {
          _prefix.add(bytes[offset++]);
        }
        if (_prefix.length < 4) return;
        _input = _start()..add(_prefix);
      }
      while (offset < bytes.length) {
        final end = (offset + 16384).clamp(0, bytes.length);
        _input!.addSlice(bytes, offset, end, false);
        offset = end;
      }
    } on FormatException {
      throw const BiliException('弹幕压缩格式异常');
    }
  }

  String finish() {
    if (_received == 0) return '';
    try {
      _input?.close();
    } on FormatException {
      throw const BiliException('弹幕压缩格式异常');
    }
    final xml = _output.text.toString().trimLeft();
    if (!xml.startsWith('<') || !RegExp(r'<i(?:\s|/?>)').hasMatch(xml)) {
      throw const BiliException('弹幕格式异常');
    }
    return xml;
  }
}

/// Check each native inflater output synchronously. Checking only after an
/// asynchronous stream transform could queue the full expansion in memory.
class _XmlSink extends ByteConversionSink {
  final text = StringBuffer();
  late final _utf8 = StringConversionSink.fromStringSink(text).asUtf8Sink(true);
  int _written = 0;

  @override
  void add(List<int> chunk) {
    _written += chunk.length;
    if (_written > BiliDanmaku.maxXmlBytes) {
      throw const BiliException('弹幕解压后超过 12 MiB，已停止解压');
    }
    _utf8.add(chunk);
  }

  @override
  void close() => _utf8.close();
}

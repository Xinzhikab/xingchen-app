import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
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
    r'''<d\s(?:[^<>]*?\s)?p\s*=\s*(["'])([^"'<>]*)\1[^<>]*>((?:<!\[CDATA\[(?:(?!\]\]>).)*\]\]>|[^<])*)</d\s*>''',
    dotAll: true,
  );
  static final _entity = RegExp(
    r'<!\[CDATA\[([\s\S]*?)\]\]>|&(amp|apos|quot|lt|gt|#\d+|#x[\da-fA-F]+);',
  );
  static String _unescape(String value) {
    return value.replaceAllMapped(_entity, (m) {
      if (m[1] != null) return m[1]!;
      final name = m[2]!;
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
      final item = _item(seconds, mode, rgb, _unescape(match[3]!));
      if (item != null) result.add(item);
    }
    result.sort((a, b) => a.timeSeconds.compareTo(b.timeSeconds));
    return result;
  }

  static BiliDanmakuItem? _item(
    double? seconds,
    int? mode,
    int? rgb,
    String text,
  ) {
    if (seconds == null ||
        !seconds.isFinite ||
        seconds < 0 ||
        mode == null ||
        mode < 1 ||
        mode > 7 ||
        rgb == null ||
        rgb < 0 ||
        rgb > 0xffffff) {
      return null;
    }
    if (mode == 7) {
      // Advanced comments carry a JSON array. Render only its literal caption.
      try {
        final payload = jsonDecode(text);
        if (payload is! List || payload.length < 5 || payload[4] is! String) {
          return null;
        }
        text = payload[4];
      } on FormatException {
        return null;
      }
    }
    text = text.trim();
    if (text.isEmpty || text.length > 300 || text.contains('\ufffd')) {
      return null;
    }
    return BiliDanmakuItem(
      timeSeconds: seconds,
      text: text,
      mode: mode,
      color: rgb,
    );
  }

  // DmSegMobileReply.elems = 1. Ignore IDs, sender and other metadata.
  static List<BiliDanmakuItem> parseSegment(Uint8List bytes) {
    if (bytes.length > maxXmlBytes) throw expandedLimitError;
    final result = <BiliDanmakuItem>[];
    final reply = _Wire(bytes);
    while (!reply.done) {
      final tag = reply.tag();
      if (tag != 10) {
        reply.skip(tag);
        continue;
      }
      final elem = _Wire(reply.block());
      int progress = 0, mode = 0, color = 0;
      String text = '';
      while (!elem.done) {
        final field = elem.tag();
        switch (field) {
          case 16:
            progress = elem.varint();
          case 24:
            mode = elem.varint();
          case 40:
            color = elem.varint();
          case 58:
            final content = elem.block();
            if (content.length <= 4096) {
              text = utf8.decode(content, allowMalformed: true);
            }
          default:
            elem.skip(field);
        }
      }
      final item = _item(progress / 1000, mode, color, text);
      if (item != null) result.add(item);
    }
    result.sort((a, b) => a.timeSeconds.compareTo(b.timeSeconds));
    return result;
  }

  static const maxWireBytes = 4 * 1024 * 1024;
  static const maxXmlBytes = 12 * 1024 * 1024;
  static const wireLimitError = BiliException('弹幕下载超过 4 MiB，已停止读取');
  static const expandedLimitError = BiliException('弹幕解压后超过 12 MiB，已停止解压');

  static Future<Uint8List> readSegment(
    Stream<List<int>> chunks, {
    String? encoding,
  }) async {
    final decoder = _PayloadDecoder(encoding, true);
    await for (final chunk in chunks) {
      decoder.add(chunk);
    }
    return decoder.finishBytes();
  }

  static Future<String> readXml(
    Stream<List<int>> chunks, {
    String? encoding,
  }) async {
    final decoder = _PayloadDecoder(encoding, false);
    await for (final chunk in chunks) {
      decoder.add(chunk);
    }
    return decoder.finishXml();
  }

  static List<BiliDanmakuItem> decode(List<int> bytes) {
    final decoder = _PayloadDecoder(null, false)..add(bytes);
    return parse(decoder.finishXml());
  }
}

class _Wire {
  _Wire(this.bytes);
  final Uint8List bytes;
  int cursor = 0;
  bool get done => cursor == bytes.length;
  static const invalid = BiliException('弹幕分段格式异常');

  int varint() {
    var value = 0;
    for (var shift = 0; shift <= 63; shift += 7) {
      if (done) throw invalid;
      final byte = bytes[cursor++];
      if (shift == 63 && byte > 1) throw invalid;
      value |= (byte & 127) << shift;
      if (byte < 128) return value;
    }
    throw invalid;
  }

  int tag() {
    final field = varint();
    if (field < 8 || field > 0xffffffff) throw invalid;
    return field;
  }

  void advance(int size) {
    if (size < 0 || size > bytes.length - cursor) throw invalid;
    cursor += size;
  }

  Uint8List block() {
    final size = varint();
    final start = cursor;
    advance(size);
    return Uint8List.sublistView(bytes, start, cursor);
  }

  void skip(int tag) {
    switch (tag & 7) {
      case 0:
        varint();
      case 1:
        advance(8);
      case 2:
        advance(varint());
      case 5:
        advance(4);
      default:
        throw invalid;
    }
  }
}

enum _Format { plain, wrapped, raw }

class _PayloadDecoder {
  _PayloadDecoder(String? encoding, this.binary)
    : encoding = encoding?.trim().toLowerCase();
  final String? encoding;
  final bool binary;
  final _wire = BytesBuilder();
  final _formats = <_Format>[];
  _LimitedSink _output = _LimitedSink();
  ByteConversionSink? _input;
  static const _invalid = BiliException('弹幕压缩格式异常');

  void _start(List<int> bytes) {
    final a = bytes[0], b = bytes[1];
    final gzipHeader = a == 0x1f && b == 0x8b;
    final zlibHeader = (a & 0x0f) == 8 && a <= 0x78 && (a * 256 + b) % 31 == 0;
    final prefix = String.fromCharCodes(bytes, 0, 4).trimLeft();
    final plainXml =
        !binary &&
        (prefix.isEmpty ||
            prefix == '<' ||
            prefix.startsWith('<?') ||
            prefix.startsWith('<i') ||
            prefix.startsWith('<!') ||
            a == 0xef && b == 0xbb && bytes[2] == 0xbf);
    if (gzipHeader || encoding == 'gzip') {
      _formats.add(_Format.wrapped);
    } else if (encoding == 'deflate') {
      _formats.addAll([_Format.raw, _Format.wrapped]);
    } else if (binary && !zlibHeader || plainXml) {
      _formats.add(_Format.plain);
      if (!binary) _formats.add(_Format.raw);
    } else {
      _formats.addAll(
        zlibHeader
            ? [_Format.wrapped, _Format.raw]
            : [_Format.raw, _Format.wrapped],
      );
    }
    _next();
  }

  void _next() {
    if (_formats.isEmpty) throw _invalid;
    _output = _LimitedSink();
    _input = switch (_formats.removeAt(0)) {
      _Format.plain => _output,
      _Format.raw => ZLibDecoder(raw: true).startChunkedConversion(_output),
      _Format.wrapped => zlib.decoder.startChunkedConversion(_output),
    };
  }

  // Replay only the bounded wire bytes. Size exceptions must escape immediately
  // so await-for cancels the socket even when a codec fails midway through it.
  void _feed(List<int> bytes, {bool close = false}) {
    while (true) {
      try {
        for (var offset = 0; offset < bytes.length; offset += 16384) {
          _input!.addSlice(
            bytes,
            offset,
            (offset + 16384).clamp(0, bytes.length),
            false,
          );
        }
        if (close) _input!.close();
        return;
      } on FormatException {
        _next();
        bytes = _wire.toBytes();
      }
    }
  }

  void add(List<int> bytes) {
    if (bytes.length + _wire.length > BiliDanmaku.maxWireBytes) {
      throw BiliDanmaku.wireLimitError;
    }
    _wire.add(bytes);
    if (_input == null) {
      if (_wire.length < 4) return;
      bytes = _wire.toBytes();
      _start(bytes);
    }
    _feed(bytes);
  }

  Uint8List finishBytes() {
    if (_input == null) return _wire.takeBytes();
    _feed(const [], close: true);
    return _output.bytes.takeBytes();
  }

  String finishXml() {
    if (_wire.isEmpty) return '';
    while (true) {
      final xml = utf8.decode(finishBytes(), allowMalformed: true).trimLeft();
      if (xml.startsWith('<') && RegExp(r'<i(?:\s|/?>)').hasMatch(xml)) {
        return xml;
      }
      if (_formats.isEmpty) throw const BiliException('弹幕格式异常');
      _next();
      _feed(_wire.toBytes());
    }
  }
}

class _LimitedSink extends ByteConversionSink {
  final bytes = BytesBuilder();
  @override
  void add(List<int> chunk) {
    if (chunk.length > BiliDanmaku.maxXmlBytes - bytes.length) {
      throw BiliDanmaku.expandedLimitError;
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

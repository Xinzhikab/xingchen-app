import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 落盘诊断日志：同时写 logcat 和文件，支持冷启动自动轮转 `sw.prev.log`
/// （保留上一次会话防止闪退丢日志）、4MB 上限裁剪与 gzip 压缩上传。
///
/// 文件位置（应用外部私有目录，adb 可直接读）：
///   /sdcard/Android/data/top.syncwe.sw_app/files/sw.log
///   /sdcard/Android/data/top.syncwe.sw_app/files/sw.prev.log
/// 读不到时退回内部目录，可用 `adb shell run-as top.syncwe.sw_app cat files/sw.log`
class Log {
  static const int maxFileBytes = 4 * 1024 * 1024;
  static const int _trimKeepBytes = 2 * 1024 * 1024;

  static File? _file;
  static File? _prevFile;
  static String path = '';
  static String prevPath = '';
  static int _approxBytes = 0;

  static Future<void> init() async {
    try {
      Directory? dir;
      try {
        dir = await getExternalStorageDirectory();
      } catch (_) {
        dir = null;
      }
      dir ??= await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/sw.log');
      final prev = File('${dir.path}/sw.prev.log');
      await f.parent.create(recursive: true);

      // 冷启动时将上一次非空日志轮转为 sw.prev.log，避免闪退重启后丢失崩溃前上下文
      try {
        if (await f.exists() && await f.length() > 0) {
          if (await prev.exists()) {
            await prev.delete();
          }
          await f.rename(prev.path);
        }
      } catch (e) {
        debugPrint('[Log] rotate prev failed: $e');
      }

      await f.writeAsString('');
      _file = f;
      _prevFile = prev;
      path = f.path;
      prevPath = prev.path;
      _approxBytes = 0;
      i('app', '=== 日志开始 ${DateTime.now()} ===');
    } catch (e) {
      debugPrint('[Log] init failed: $e');
    }
  }

  static void i(String tag, String msg) {
    final line =
        '${DateTime.now().toIso8601String().substring(11, 23)} [$tag] $msg';
    debugPrint(line);
    _appendLine('$line\n');
  }

  static void e(String tag, Object error, [StackTrace? st]) {
    i(tag, 'ERROR $error');
    if (st != null) {
      _appendLine('$st\n');
    }
  }

  static void _appendLine(String chunk) {
    final f = _file;
    if (f == null) return;
    try {
      f.writeAsStringSync(chunk, mode: FileMode.append, flush: true);
      _approxBytes += chunk.length;
      if (_approxBytes >= maxFileBytes) {
        _trimCurrentFile(f);
      }
    } catch (_) {}
  }

  static void _trimCurrentFile(File f) {
    try {
      final len = f.lengthSync();
      if (len < maxFileBytes) {
        _approxBytes = len;
        return;
      }
      final bytes = f.readAsBytesSync();
      final start = (bytes.length - _trimKeepBytes).clamp(0, bytes.length);
      var cut = start;
      while (cut < bytes.length && bytes[cut] != 10) {
        cut++;
      }
      if (cut < bytes.length) cut++;
      final header =
          '=== 日志超过 4MB，已自动裁剪旧内容 (${DateTime.now().toIso8601String()}) ===\n'
              .codeUnits;
      final out = BytesBuilder(copy: false)
        ..add(header)
        ..add(Uint8List.sublistView(bytes, cut));
      final trimmed = out.takeBytes();
      f.writeAsBytesSync(trimmed, flush: true);
      _approxBytes = trimmed.length;
    } catch (_) {
      _approxBytes = 0;
    }
  }

  /// 查询当前会话与上次会话日志文件大小（字节）
  static Future<({int currentBytes, int prevBytes})> fileSizes() async {
    var cur = 0;
    var prev = 0;
    try {
      final f = _file;
      if (f != null && await f.exists()) cur = await f.length();
    } catch (_) {}
    try {
      final p = _prevFile;
      if (p != null && await p.exists()) prev = await p.length();
    } catch (_) {}
    return (currentBytes: cur, prevBytes: prev);
  }

  /// 读取并 gzip 压缩当前会话日志（用于上传至 `/api/client-logs`）
  static Future<Uint8List?> readGzippedCurrent() => _readGzipped(_file);

  /// 读取并 gzip 压缩上次会话日志 `sw.prev.log`（不存在或为空时返回 null）
  static Future<Uint8List?> readGzippedPrev() => _readGzipped(_prevFile);

  static Future<Uint8List?> _readGzipped(File? f) async {
    if (f == null) return null;
    try {
      if (!await f.exists()) return null;
      final raw = await f.readAsBytes();
      if (raw.isEmpty) return null;
      return Uint8List.fromList(gzip.encode(raw));
    } catch (_) {
      return null;
    }
  }

  /// 读取当前日志尾部纯文本（未登录或网络失败时用于本地复制/导出兜底）
  static Future<String> readCurrentTextTail({int maxBytes = 256 * 1024}) async {
    final f = _file;
    if (f == null) return '';
    try {
      if (!await f.exists()) return '';
      final raw = await f.readAsBytes();
      if (raw.isEmpty) return '';
      final slice = raw.length <= maxBytes
          ? raw
          : Uint8List.sublistView(raw, raw.length - maxBytes);
      return utf8.decode(slice, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }
}

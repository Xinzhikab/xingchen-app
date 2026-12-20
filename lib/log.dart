import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'smoke_config.dart';

enum Diag {
  boot,
  version,
  lifecycle,
  tab,
  flutterError,
  uncaughtError,
  connected,
  disconnected,
  connectError,
  authError,
  restoring,
  probeTimeout,
  socketError,
  roomClear,
  roomReady,
  roomRequest,
  roomResponse,
  request,
  response,
  sourceOpen,
  sourceBack,
  sourceRefresh,
  sourceDiscarded,
  sourceReady,
  sourceError,
  resolveRetry,
  playerCopy,
  playerSoftware,
  playerFirstFrame,
  playerProgress,
  bufferStart,
  bufferEnd,
  playerSyncSeek,
  playerClockPastEnd,
  playerStallRetry,
  playerRangeStart,
  playerRangeFallback,
  playerPaused,
  playerWaiting,
  playerOpen,
  playerReady,
  playerError,
  playerTimeout,
}

/// 落盘诊断日志：同时写 logcat 和文件，支持冷启动自动轮转 `sw.prev.log`
/// （保留上一次会话防止闪退丢日志）、4MB 上限裁剪与 gzip 压缩上传。
///
/// 小测只写结构化事件，禁用上传。ADB 可读取应用外部目录
/// /sdcard/Android/data/top.syncwe.sw_app.smoke/files/ 下的两个文件。
/// 若使用内部目录，可在设置页手动复制。
class Log {
  static const int maxFileBytes = 4 * 1024 * 1024;
  static const int _trimKeepBytes = 2 * 1024 * 1024;

  static File? _file;
  static File? _prevFile;
  static String path = '';
  static String prevPath = '';
  static int _approxBytes = 0;
  static Future<void> _writes = Future.value();
  static final _pending = StringBuffer();

  static const _actions = {
    'user-login',
    'guest-login',
    'room-switch',
    'room-create',
    'couple-room-ensure',
    'session-resume',
    'metadata',
    'library',
    'resolve-version',
    'playlists',
    'tmdb-key',
    'kazumi-plus',
    'room-drive',
    'providers',
    'configure',
    'browse',
    'catalog',
    'content',
    'import',
    'probe',
    'list',
    'resolve',
  };
  static const _ops = {
    'drive',
    'rules',
    'live',
    'apps',
    'start',
    'confirm',
    'list',
    'cancel',
    'browse',
    'save',
    'unbind',
    'scan',
    'report',
    'page',
    'stage',
    'commit',
    'abort',
    'missing',
    'metadata',
    'ruleSearch',
    'ruleSave',
    'ruleDelete',
    'ruleToggle',
    'ruleAttach',
    'ruleAttachBatch',
    'hidden',
    'workRemove',
    'workRestore',
    'workSearch',
    'tune',
    'read',
    'write',
    'clear',
    'query',
    'search',
    'detail',
    'state',
    'favorite',
    'resumed',
    'paused',
    'inactive',
    'detached',
  };
  static const _codes = {
    'OK',
    'FAILED',
    'TIMEOUT',
    'SESSION_EXPIRED',
    'FORBIDDEN',
    'STALE_REQUEST',
    'STALE_SOURCE',
    'UNAUTHORIZED',
    'NOT_FOUND',
    'SOURCE_NOT_CONFIGURED',
    'SOURCE_UPSTREAM_FAILED',
    'SOURCE_CREDENTIALS_REQUIRED',
    'INVALID_INPUT',
    'INVALID_RESPONSE',
    'BUSY',
    'LIMIT_REACHED',
    'DUPLICATE_NAME',
    'TMDB_NETWORK',
    'TMDB_CREDENTIALS',
    'TMDB_LIMITED',
    'TMDB_INVALID',
    'TMDB_BUSY',
    'TMDB_MISSING',
    'TMDB_ACCESS_DENIED',
    'QUARK_DEVICE_LIMIT',
    'OPENLIST_NOT_CONFIGURED',
    'OPENLIST_SIGNING_NOT_CONFIGURED',
    'OPENLIST_PLAYBACK_NOT_CONFIGURED',
    'OPENLIST_DIRECT_UNVERIFIED',
    'OPENLIST_MEDIA_UNSUPPORTED',
    'OPENLIST_SIGN_INVALID',
    'OPENLIST_SIGN_EXPIRED',
    'QR_UNAVAILABLE',
    'DIRECT_PLAYBACK_UNAVAILABLE',
    'STALE_SELECTION',
    'REVISION_CONFLICT',
    'connectionTimeout',
    'sendTimeout',
    'receiveTimeout',
    'badCertificate',
    'badResponse',
    'cancel',
    'connectionError',
    'unknown',
    'transport close',
    'transport error',
    'ping timeout',
    'io server disconnect',
    'io client disconnect',
  };
  static final _lastEvent = <Diag, (DateTime, int?)>{};
  static int _sequence = 0;
  static int nextId() => ++_sequence;

  // 小测只收固定字段，禁止将原始请求、异常文本、媒体和账号信息写到文件或 logcat。
  static void event(
    Diag kind, {
    int? id,
    String? action,
    Object? op,
    Object? code,
    int? status,
    int? ms,
    int? drives,
    int? rules,
    Object? error,
    StackTrace? stack,
    String? version,
    int? build,
  }) {
    if (!kSmokeBuild) return;
    final now = DateTime.now();
    if (kind == Diag.playerError ||
        kind == Diag.connectError ||
        kind == Diag.socketError ||
        kind == Diag.flutterError) {
      final last = _lastEvent[kind];
      if (last != null &&
          last.$2 == id &&
          now.difference(last.$1).inMilliseconds < 1500) {
        return;
      }
      _lastEvent[kind] = (now, id);
    }
    final line = [
      now.toIso8601String(),
      '[XC]',
      kind.name,
      if (version != null && RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version))
        'version=$version',
      if (build != null) 'build=$build',
      if (id != null) 'id=$id',
      if (action != null)
        'action=${_actions.contains(action) ? action : "other"}',
      if (op is String) 'op=${_ops.contains(op) ? op : "other"}',
      if (code is String && code.isNotEmpty)
        'code=${_codes.contains(code) ? code : "other"}',
      if (status != null) 'status=$status',
      if (ms != null) 'ms=$ms',
      if (drives != null) 'drives=$drives',
      if (rules != null) 'rules=$rules',
      if (error != null) 'error=${error.runtimeType}',
      if (stack != null)
        ...RegExp(
          r'package:sw_app/[\w/]+\.dart:\d+:\d+|_kDartIsolateSnapshotInstructions\+0x[0-9a-f]+',
        ).allMatches(stack.toString()).take(4).map((m) => m[0]!),
    ].join(' ');
    debugPrint(line);
    final file = _file;
    if (file == null || _pending.length >= 65536) return;
    final scheduled = _pending.isNotEmpty;
    _pending.writeln(line);
    if (scheduled) return;
    // 合并同一轮事件，串行异步写入，避免扫描、并发请求时阻塞界面。
    _writes = _writes.then((_) async {
      final chunk = _pending.toString();
      _pending.clear();
      try {
        await file.writeAsString(chunk, mode: FileMode.append, flush: true);
        _approxBytes += utf8.encode(chunk).length;
        if (_approxBytes >= maxFileBytes) _trimCurrentFile(file);
      } catch (_) {
        debugPrint('[XC] log write failed');
      }
    });
  }

  static Future<void> init({Directory? directory}) async {
    await _writes;
    _file = _prevFile = null;
    _lastEvent.clear();
    try {
      Directory? dir;
      try {
        dir = directory ?? await getExternalStorageDirectory();
      } catch (_) {
        dir = null;
      }
      dir ??= kSmokeBuild
          ? await getApplicationSupportDirectory()
          : await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/sw.log');
      final prev = File('${dir.path}/sw.prev.log');
      await f.parent.create(recursive: true);

      // 冷启动时将上一次非空日志轮转为 sw.prev.log，避免闪退重启后丢失崩溃前上下文
      try {
        if (await f.exists() && await f.length() > 0) {
          await f.rename(prev.path);
        }
      } catch (e) {
        if (kSmokeBuild) rethrow;
        debugPrint('[Log] rotate prev failed: $e');
      }

      await f.writeAsString('');
      _file = f;
      _prevFile = prev;
      path = f.path;
      prevPath = prev.path;
      _approxBytes = 0;
      event(Diag.boot);
      i('app', '=== 日志开始 ${DateTime.now()} ===');
    } catch (e) {
      debugPrint(
        kSmokeBuild ? '[XC] storage unavailable' : '[Log] init failed: $e',
      );
    }
  }

  static void i(String tag, String msg) {
    if (kSmokeBuild) return;
    final line =
        '${DateTime.now().toIso8601String().substring(11, 23)} [$tag] $msg';
    debugPrint(line);
    _appendLine('$line\n');
  }

  static void e(String tag, Object error, [StackTrace? st]) {
    if (kSmokeBuild) return;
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
      final header = utf8.encode(
        '=== 日志超过 4MB，已自动裁剪旧内容 (${DateTime.now().toIso8601String()}) ===\n',
      );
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
    await _writes;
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
    if (kSmokeBuild || f == null) return null;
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
  static Future<String> readCurrentTextTail({
    int maxBytes = 256 * 1024,
    bool previous = false,
  }) async {
    await _writes;
    final f = previous ? _prevFile : _file;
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

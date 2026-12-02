import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'log.dart';
import 'session.dart';

/// 夸克片源本地离线缓存：支持单集下载、本地优先播放与清理。
class QuarkCacheService extends ChangeNotifier {
  QuarkCacheService._();
  static final QuarkCacheService I = QuarkCacheService._();

  final Map<String, Map<String, dynamic>> _index = {};
  final Map<String, double> _downloading = {};
  final Map<String, CancelToken> _tokens = {};
  Directory? _dir;
  bool _inited = false;
  bool _batchRunning = false;
  bool _batchCancelled = false;

  bool get isBatchRunning => _batchRunning;
  int get activeDownloadCount => _downloading.length;

  /// 已完成缓存的离线条目列表（按下载时间倒序）
  List<Map<String, dynamic>> cachedEntries() {
    final out = <Map<String, dynamic>>[];
    for (final e in _index.entries) {
      final lp = (e.value['localPath'] ?? '').toString();
      if (lp.isEmpty || !File(lp).existsSync()) continue;
      out.add({
        ...e.value,
        'quarkPath': e.key,
      });
    }
    out.sort((a, b) => (b['downloadedAt'] ?? '')
        .toString()
        .compareTo((a['downloadedAt'] ?? '').toString()));
    return out;
  }

  /// 取消当前正在进行的批量及单个离线缓存任务
  void cancelBatch() {
    _batchCancelled = true;
    for (final tok in _tokens.values) {
      if (!tok.isCancelled) tok.cancel('batch_cancelled');
    }
    notifyListeners();
  }

  /// 顺序批量离线缓存多集夸克片源
  Future<({int done, int skipped, int failed})> downloadBatch(
    List<({String quarkPath, String title})> items,
  ) async {
    if (_batchRunning) {
      return (done: 0, skipped: items.length, failed: 0);
    }
    await init();
    _batchRunning = true;
    _batchCancelled = false;
    notifyListeners();

    var done = 0;
    var skipped = 0;
    var failed = 0;
    try {
      for (final item in items) {
        if (_batchCancelled) break;
        if (isCached(item.quarkPath) || progressOf(item.quarkPath) != null) {
          skipped++;
          continue;
        }
        final res = await download(
          quarkPath: item.quarkPath,
          title: item.title,
        );
        if (res.ok) {
          done++;
        } else {
          failed++;
        }
      }
    } finally {
      _batchRunning = false;
      _batchCancelled = false;
      notifyListeners();
    }
    return (done: done, skipped: skipped, failed: failed);
  }

  static String _normKey(String p) =>
      p.trim().replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');

  static String _filenameOf(String p) {
    final norm = _normKey(p);
    final idx = norm.lastIndexOf('/');
    return idx >= 0 ? norm.substring(idx + 1) : norm;
  }

  static String _hashHex(String s) {
    // 64-bit FNV-1a (JS-safe split into two 32-bit halves)
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final unit in s.codeUnits) {
      h1 ^= unit;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (unit + 31);
      h2 = (h2 * 0x811c9dc5) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  Future<Directory> _ensureDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}/quark_cache');
    await d.create(recursive: true);
    _dir = d;
    return d;
  }

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final d = await _ensureDir();
      final idxFile = File('${d.path}/index.json');
      if (await idxFile.exists()) {
        final raw = await idxFile.readAsString();
        final dec = jsonDecode(raw);
        if (dec is Map) {
          var changed = false;
          for (final entry in dec.entries) {
            if (entry.value is! Map) continue;
            final val = Map<String, dynamic>.from(entry.value as Map);
            final lp = (val['localPath'] ?? '').toString();
            if (lp.isNotEmpty && File(lp).existsSync()) {
              _index[_normKey(entry.key.toString())] = val;
            } else {
              changed = true;
            }
          }
          if (changed) await _saveIndex();
        }
      }
    } catch (e) {
      Log.i('quark-cache', 'init ignored: $e');
    }
    notifyListeners();
  }

  Future<void> _saveIndex() async {
    try {
      final d = await _ensureDir();
      final idxFile = File('${d.path}/index.json');
      await idxFile.writeAsString(jsonEncode(_index));
    } catch (e) {
      Log.i('quark-cache', 'save index failed: $e');
    }
  }

  String? _matchKey(String quarkPath) {
    final k = _normKey(quarkPath);
    if (k.isEmpty) return null;
    if (_index.containsKey(k)) return k;
    final name = _filenameOf(k);
    if (name.isEmpty) return null;
    final matches = _index.keys.where((x) => _filenameOf(x) == name).toList();
    if (matches.length == 1) return matches.first;
    return null;
  }

  String? localPathFor(String quarkPath) {
    final k = _matchKey(quarkPath);
    if (k == null) return null;
    final lp = (_index[k]?['localPath'] ?? '').toString();
    if (lp.isEmpty) return null;
    if (File(lp).existsSync()) return lp;
    _index.remove(k);
    unawaited(_saveIndex());
    return null;
  }

  bool isCached(String quarkPath) => localPathFor(quarkPath) != null;

  double? progressOf(String quarkPath) => _downloading[_normKey(quarkPath)];

  void cancel(String quarkPath) {
    final k = _normKey(quarkPath);
    final tok = _tokens[k];
    if (tok != null && !tok.isCancelled) {
      tok.cancel('user_cancelled');
    }
  }

  Future<({bool ok, String message})> download({
    required String quarkPath,
    required String title,
  }) async {
    await init();
    final key = _normKey(quarkPath);
    if (key.isEmpty) {
      return (ok: false, message: '缺少云盘路径');
    }
    if (_downloading.containsKey(key)) {
      return (ok: false, message: '正在缓存中');
    }
    if (isCached(key)) {
      return (ok: true, message: '已缓存到本地');
    }

    final url = await AppSession.I.openlistSubtitleUrl(quarkPath);
    if (url.isEmpty) {
      return (ok: false, message: '获取直链失败，请检查 OpenList');
    }

    final dir = await _ensureDir();
    final fname = _filenameOf(key);
    final dot = fname.lastIndexOf('.');
    final ext = (dot > 0 && fname.length - dot <= 6)
        ? fname.substring(dot)
        : '.mp4';
    final targetPath = '${dir.path}/${_hashHex(key)}$ext';
    final partPath = '$targetPath.part';

    final token = CancelToken();
    _tokens[key] = token;
    _downloading[key] = 0.0;
    notifyListeners();

    var lastEmitMs = 0;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 30),
      ));
      await dio.download(
        url,
        partPath,
        cancelToken: token,
        onReceiveProgress: (received, total) {
          if (total <= 0) return;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastEmitMs < 250 && received < total) return;
          lastEmitMs = now;
          _downloading[key] = (received / total).clamp(0.0, 1.0);
          notifyListeners();
        },
      );
      final partFile = File(partPath);
      if (!await partFile.exists()) {
        return (ok: false, message: '缓存文件未生成');
      }
      final targetFile = File(targetPath);
      if (await targetFile.exists()) await targetFile.delete();
      await partFile.rename(targetPath);
      final size = await targetFile.length();
      _index[key] = {
        'localPath': targetPath,
        'title': title,
        'size': size,
        'downloadedAt': DateTime.now().toIso8601String(),
      };
      await _saveIndex();
      Log.i('quark-cache', 'cached $title (${(size / 1048576).toStringAsFixed(1)}MB)');
      return (ok: true, message: '缓存完成');
    } on DioException catch (e) {
      try {
        final pf = File(partPath);
        if (await pf.exists()) await pf.delete();
      } catch (_) {}
      if (CancelToken.isCancel(e)) {
        return (ok: false, message: '已取消缓存');
      }
      Log.i('quark-cache', 'download error: ${e.message}');
      return (ok: false, message: '缓存失败：${e.message ?? "网络异常"}');
    } catch (e) {
      try {
        final pf = File(partPath);
        if (await pf.exists()) await pf.delete();
      } catch (_) {}
      Log.i('quark-cache', 'download failed: $e');
      return (ok: false, message: '缓存失败：$e');
    } finally {
      _downloading.remove(key);
      _tokens.remove(key);
      notifyListeners();
    }
  }

  Future<void> remove(String quarkPath) async {
    await init();
    final k = _matchKey(quarkPath);
    if (k == null) return;
    final lp = (_index[k]?['localPath'] ?? '').toString();
    _index.remove(k);
    if (lp.isNotEmpty) {
      try {
        final f = File(lp);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _saveIndex();
    notifyListeners();
  }

  Future<({int files, int bytes})> stats() async {
    await init();
    try {
      final d = await _ensureDir();
      var count = 0;
      var total = 0;
      await for (final entity in d.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.lastOrNull ?? '';
        if (name == 'index.json' || name.endsWith('.part')) continue;
        count++;
        total += await entity.length();
      }
      return (files: count, bytes: total);
    } catch (_) {
      return (files: 0, bytes: 0);
    }
  }

  Future<int> clearAll() async {
    _batchCancelled = true;
    for (final tok in _tokens.values) {
      if (!tok.isCancelled) tok.cancel('clear_all');
    }
    _tokens.clear();
    _downloading.clear();
    var removed = 0;
    try {
      final d = await _ensureDir();
      await for (final entity in d.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.lastOrNull ?? '';
        if (name != 'index.json' && !name.endsWith('.part')) removed++;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
    _index.clear();
    await _saveIndex();
    notifyListeners();
    return removed;
  }
}

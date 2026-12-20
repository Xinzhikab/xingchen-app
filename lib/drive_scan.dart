import 'package:flutter/foundation.dart';

import 'library_upload.dart';

/// Navigation does not own an upload. A login, membership or permission change
/// permanently invalidates it, even if the original room is selected again.
class DriveScan extends ChangeNotifier {
  static final _sessions = Expando<DriveScan>();
  static DriveScan of(Listenable session) =>
      _sessions[session] ??= DriveScan._(session);
  DriveScan._(this._session);
  final Listenable _session;
  int _generation = 0;
  bool Function()? _valid;
  String? message;
  bool running = false;

  void _check() {
    if (_valid?.call() != true) clear();
  }

  void clear() {
    _generation++;
    _session.removeListener(_check);
    _valid = null;
    running = false;
    message = null;
    notifyListeners();
  }

  Future<({Entry result, String? error})> start({
    required String drive,
    required LibraryCall call,
    required bool Function() valid,
    LibraryCall? tmdb,
    String? serverMode,
  }) async {
    if (running || !valid()) throw StateError('BUSY');
    if (_valid == null) _session.addListener(_check);
    _valid = valid;
    final generation = ++_generation;
    bool current() => generation == _generation && valid();
    void update(String text) {
      if (!current()) return;
      message = text;
      notifyListeners();
    }

    running = true;
    update('正在扫描星辰影库');
    String? error;
    String status = '扫描中断，请查看扫描报告';
    try {
      if (serverMode != null) {
        final started = await call({
          'action': 'scanStart',
          'drive': drive,
          'mode': serverMode,
        });
        if (started['success'] != true && started['code'] != 'BUSY') {
          status = '未能开始扫描';
          return (result: started, error: null);
        }
        // The server owns the job. Stop observing on a membership change
        // without cancelling another session's work or starting a second job.
        for (var poll = 0; current(); poll++) {
          final result = await call({'action': 'report', 'drive': drive});
          if (!current()) break;
          if (result['success'] != true) return (result: result, error: null);
          final report = result['report'] as Map;
          switch (report['state']) {
            case 'complete':
              status = '网盘扫描完成，待补资料 ${report['waiting'] ?? 0} 部';
              return (result: result, error: null);
            case 'running':
              status = '服务端正在扫描，可在扫描报告中查看进度';
              if (poll >= 60) return (result: result, error: null);
              update(
                report['phase'] == 'metadata'
                    ? '正在补充资料'
                    : '已扫描 ${report['directories'] ?? 0} 个目录，找到 ${report['files'] ?? 0} 个文件',
              );
              await Future<void>.delayed(Duration(seconds: poll < 5 ? 1 : 5));
            default:
              status = '扫描未完成，请查看扫描报告';
              return (result: result, error: null);
          }
        }
        throw StateError('STALE_REQUEST');
      }
      final result = await scanOnDevice(
        drive,
        call,
        current,
        (dirs, files) => update('已扫描 $dirs 个目录，找到 $files 个文件'),
      );
      final report = result['report'] as Map;
      if (tmdb != null && (report['waiting'] ?? 0) > 0) {
        final attempted = <String>{};
        try {
          pages:
          while (current() && report['waiting'] > 0) {
            final missing = await call({'action': 'missing', 'drive': drive});
            if (!current()) break;
            if (missing['success'] != true) throw StateError('missing');
            var done = 0;
            for (final item in missing['items']) {
              if (!current()) break pages;
              final external = item['external'] as String;
              if (!attempted.add(external)) continue;
              update('正在补充资料，剩余 ${report['waiting']} 部');
              try {
                if (!await supplementWork(
                  drive,
                  external,
                  call,
                  tmdb,
                  current,
                )) {
                  break pages;
                }
                done++;
                report['waiting']--;
              } on TmdbFailure catch (failure) {
                error = failure.message;
                if (failure != TmdbFailure.missing) break pages;
              }
            }
            if (done == 0) break;
          }
        } catch (_) {
          error = '扫描已上传，补充资料中断，请在报告中重试';
        }
      }
      status = '网盘扫描完成，待补资料 ${report['waiting'] ?? 0} 部';
      return (result: result, error: error);
    } finally {
      if (generation == _generation) {
        if (!valid()) {
          clear();
        } else {
          running = false;
          update(status);
        }
      }
    }
  }
}

Future<bool> supplementWork(
  String drive,
  String external,
  LibraryCall call,
  LibraryCall? tmdb,
  bool Function() valid,
) async {
  if (!valid()) return false;
  final parts = external.split(':');
  if (parts.length != 2) return false;
  final rows = await lookupTmdb(tmdb, parts.first, id: parts.last);
  if (!valid()) return false;
  if (rows.isEmpty || rows.first['external'] != external) {
    throw TmdbFailure.missing;
  }
  final saved = await call({
    'action': 'metadata',
    'drive': drive,
    'metadata': rows.first,
  });
  if (!valid()) return false;
  if (saved['success'] != true) throw TmdbFailure.upload;
  return true;
}

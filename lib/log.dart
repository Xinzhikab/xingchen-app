import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 简易落盘日志：同时写 logcat 和文件，方便 `adb shell cat` 直接提取。
///
/// 文件位置（应用外部私有目录，adb 可直接读）：
///   /sdcard/Android/data/top.syncwe.sw_app/files/sw.log
/// 读不到时退回内部目录，可用 `adb shell run-as top.syncwe.sw_app cat files/sw.log`
class Log {
  static File? _file;
  static String path = '';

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
      await f.parent.create(recursive: true);
      await f.writeAsString('');
      _file = f;
      path = f.path;
      i('app', '=== 日志开始 ${DateTime.now()} ===');
    } catch (e) {
      debugPrint('[Log] init failed: $e');
    }
  }

  static void i(String tag, String msg) {
    final line =
        '${DateTime.now().toIso8601String().substring(11, 23)} [$tag] $msg';
    debugPrint(line);
    try {
      _file?.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static void e(String tag, Object error, [StackTrace? st]) {
    i(tag, 'ERROR $error');
    if (st != null) {
      try {
        _file?.writeAsStringSync('$st\n', mode: FileMode.append, flush: true);
      } catch (_) {}
    }
  }
}

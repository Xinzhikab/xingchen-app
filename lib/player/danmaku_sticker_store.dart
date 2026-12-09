import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../log.dart';

/// 表情包弹幕在视频画面上的自适应尺寸框。
///
/// 规则：
/// - 高度同时跟随「可见视频区高度」与「弹幕字号」，竖屏小窗不过大挡屏、横屏全屏清晰可辨；
/// - 最大宽度按高度的 2.2 倍放宽并限制在视频宽度的 36% 以内，渲染时用 `BoxFit.contain`
///   自动保留原图宽高比（方形 / 横长条 / 竖长条 / GIF 动图均不拉伸、不裁切）；
/// - 同步返回估算的轨道跨度 `spanLanes` 与估算宽度 `estimatedWidth`，供弹幕轨道防重叠使用。
class AdaptiveStickerBox {
  const AdaptiveStickerBox({
    required this.maxHeight,
    required this.maxWidth,
    required this.estimatedWidth,
    required this.spanLanes,
  });

  final double maxHeight;
  final double maxWidth;
  final double estimatedWidth;
  final int spanLanes;
}

AdaptiveStickerBox computeAdaptiveStickerBox({
  required double viewportWidth,
  required double viewportHeight,
  required double fontSize,
  double? imageAspectRatio,
}) {
  final safeW = viewportWidth > 0 ? viewportWidth : 360.0;
  final safeH = viewportHeight > 0 ? viewportHeight : 200.0;
  final safeFs = fontSize.clamp(10.0, 24.0);

  // 竖屏 (~200dp 高) 落在 ~42-48dp；横屏 (~380-420dp 高) 落在 ~58-78dp；大屏上限 96dp
  final byViewport = safeH * 0.22;
  final byFont = safeFs * 3.5;
  final maxHeight = math.min(byViewport, byFont).clamp(36.0, 96.0);
  final maxWidth = (maxHeight * 2.2).clamp(48.0, (safeW * 0.36).clamp(48.0, 220.0));

  double estW;
  if (imageAspectRatio != null && imageAspectRatio.isFinite && imageAspectRatio > 0) {
    estW = (maxHeight * imageAspectRatio).clamp(maxHeight * 0.55, maxWidth);
  } else {
    // 未知原图比例时按常见 1.15 偏方图估算碰撞宽度
    estW = (maxHeight * 1.15).clamp(36.0, maxWidth);
  }

  final laneH = safeFs * 1.4;
  final spanLanes = ((maxHeight + 6) / laneH).ceil().clamp(1, 5);
  return AdaptiveStickerBox(
    maxHeight: maxHeight,
    maxWidth: maxWidth,
    estimatedWidth: estW,
    spanLanes: spanLanes,
  );
}

/// 本地自定义弹幕表情包仓库（持久化在应用文档目录 `danmaku_stickers/` 下）。
class DanmakuStickerStore extends ChangeNotifier {
  DanmakuStickerStore._();
  static final DanmakuStickerStore I = DanmakuStickerStore._();

  static const _allowedExts = {'png', 'jpg', 'jpeg', 'webp', 'gif'};
  static const int _maxStickers = 80;

  Directory? _dir;
  bool _loaded = false;
  List<File> _stickers = const [];

  List<File> get stickers => _stickers;
  bool get loaded => _loaded;

  Future<Directory> _ensureDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}danmaku_stickers');
    if (!d.existsSync()) {
      await d.create(recursive: true);
    }
    _dir = d;
    return d;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await reload();
  }

  Future<void> reload() async {
    try {
      final d = await _ensureDir();
      final files = d
          .listSync()
          .whereType<File>()
          .where((f) {
            final ext = _extOf(f.path);
            return _allowedExts.contains(ext) && f.existsSync() && f.lengthSync() > 0;
          })
          .toList();
      files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      _stickers = files;
      _loaded = true;
      notifyListeners();
    } catch (e) {
      Log.i('danmaku', '读取本地表情包目录失败: $e');
    }
  }

  /// 将外部图片/字节写入本地表情包目录，返回落盘文件。
  Future<File?> saveSticker({
    String? sourcePath,
    Uint8List? bytes,
    String? filename,
  }) async {
    try {
      final data = bytes ??
          (sourcePath != null && sourcePath.isNotEmpty
              ? await File(sourcePath).readAsBytes()
              : null);
      if (data == null || data.isEmpty) return null;
      // 单张限制 8MB，避免超大原图拖慢上传和内存
      if (data.length > 8 * 1024 * 1024) return null;

      final d = await _ensureDir();
      var ext = _extOf(filename ?? sourcePath ?? '');
      if (!_allowedExts.contains(ext)) {
        ext = _detectImageExt(data);
      }
      final name = 'stk_${DateTime.now().millisecondsSinceEpoch}_${data.length}.$ext';
      final out = File('${d.path}${Platform.pathSeparator}$name');
      await out.writeAsBytes(data, flush: true);

      // 超出上限时清理最旧项
      await reload();
      if (_stickers.length > _maxStickers) {
        for (final old in _stickers.sublist(_maxStickers)) {
          try {
            if (old.existsSync()) await old.delete();
          } catch (_) {}
        }
        await reload();
      }
      return out;
    } catch (e) {
      Log.i('danmaku', '保存表情包失败: $e');
      return null;
    }
  }

  Future<void> removeSticker(String path) async {
    try {
      final f = File(path);
      if (f.existsSync()) {
        await f.delete();
      }
    } catch (_) {}
    await reload();
  }

  static String _extOf(String path) {
    final clean = path.split(RegExp(r'[\\/]')).last.toLowerCase();
    final idx = clean.lastIndexOf('.');
    if (idx < 0 || idx == clean.length - 1) return '';
    return clean.substring(idx + 1);
  }

  static String _detectImageExt(Uint8List data) {
    if (data.length >= 6 &&
        data[0] == 0x47 &&
        data[1] == 0x49 &&
        data[2] == 0x46) {
      return 'gif';
    }
    if (data.length >= 8 &&
        data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      return 'png';
    }
    if (data.length >= 12 &&
        data[0] == 0x52 &&
        data[1] == 0x49 &&
        data[2] == 0x46 &&
        data[3] == 0x46 &&
        data[8] == 0x57 &&
        data[9] == 0x45 &&
        data[10] == 0x42 &&
        data[11] == 0x50) {
      return 'webp';
    }
    return 'jpg';
  }
}

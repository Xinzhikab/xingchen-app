import 'package:flutter/material.dart';

/// 画面尺寸模式（播放器设置里的「画面尺寸」）
///
/// 与主流播放器（MX Player / VLC / nPlayer / 哔哩哔哩）一致，提供五档：
///  · contain  适应   — 完整画面，保持比例，可能留黑边
///  · fill     拉伸   — 铺满容器，不保持比例（画面会变形）
///  · cover    铺满   — 铺满容器并裁剪，保持比例（无黑边）
///  · ratio16x9 16:9  — 强制按 16:9 显示
///  · ratio4x3  4:3   — 强制按 4:3 显示
enum VideoScaleMode {
  contain('适应'),
  fill('拉伸'),
  cover('铺满'),
  ratio16x9('16:9'),
  ratio4x3('4:3');

  const VideoScaleMode(this.label);

  /// 中文显示名
  final String label;

  /// 存储用 key（SharedPreferences）
  String get key => name;

  /// 从存储值还原，非法值回落到「适应」
  static VideoScaleMode fromKey(String? k) {
    if (k == null || k.isEmpty) return VideoScaleMode.contain;
    for (final m in VideoScaleMode.values) {
      if (m.name == k) return m;
    }
    return VideoScaleMode.contain;
  }

  /// 传给 media_kit `Video(fit:)` 的填充方式。
  ///
  /// `Video` 内部是 `FittedBox(fit) + SizedBox(宽=高×aspectRatio)`，
  /// 所以固定比例档只要把 aspectRatio 传进去，fit 用 contain 即可完整显示
  /// 一个「按目标比例拉伸后的画面」，不裁边。
  BoxFit get boxFit => switch (this) {
        VideoScaleMode.contain => BoxFit.contain,
        VideoScaleMode.fill => BoxFit.fill,
        VideoScaleMode.cover => BoxFit.cover,
        VideoScaleMode.ratio16x9 => BoxFit.contain,
        VideoScaleMode.ratio4x3 => BoxFit.contain,
      };

  /// 强制宽高比；null 表示跟随片源原始比例
  double? get forcedAspectRatio => switch (this) {
        VideoScaleMode.ratio16x9 => 16 / 9,
        VideoScaleMode.ratio4x3 => 4 / 3,
        _ => null,
      };

  /// 一句话说明，面板里给用户看
  String get hint => switch (this) {
        VideoScaleMode.contain => '完整画面，可能留黑边',
        VideoScaleMode.fill => '铺满屏幕，画面会变形',
        VideoScaleMode.cover => '铺满屏幕，裁掉超出部分',
        VideoScaleMode.ratio16x9 => '强制 16:9 显示',
        VideoScaleMode.ratio4x3 => '强制 4:3 显示',
      };
}

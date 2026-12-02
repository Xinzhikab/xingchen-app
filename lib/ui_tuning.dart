import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 界面微调参数：全部可在 App 内用滑块调整并持久化，无需重新编译。
///
/// 用途：对照 SyncWe 逐项核对控件尺寸/间距/字号时，直接拖滑块看效果。
class UiTuning extends ChangeNotifier {
  UiTuning._();
  static final UiTuning I = UiTuning._();

  SharedPreferences? _prefs;

  // ---- 可调参数（默认值按当前实现） ----
  /// 播放区高度 = 屏宽 × 该系数
  double playerHeightRatio = 0.672;

  /// 弹幕按钮直径
  double danmakuSize = 30;

  /// ⓘ 按钮直径
  double infoSize = 30;

  /// 控制条内左右留白
  double barPadding = 10;

  /// 控制条元素间距
  double barGap = 8;

  /// 主标题字号
  double titleSize = 13.5;

  /// 副标题字号
  double subtitleSize = 12;

  /// 时间文字字号
  double timeSize = 12.5;

  /// 进度条粗细
  double sliderHeight = 3;

  /// 房间条头像直径
  double avatarSize = 34;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    playerHeightRatio = p.getDouble('ui_player_h') ?? playerHeightRatio;
    danmakuSize = p.getDouble('ui_danmaku') ?? danmakuSize;
    infoSize = p.getDouble('ui_info') ?? infoSize;
    barPadding = p.getDouble('ui_barpad') ?? barPadding;
    barGap = p.getDouble('ui_bargap') ?? barGap;
    titleSize = p.getDouble('ui_title') ?? titleSize;
    subtitleSize = p.getDouble('ui_subtitle') ?? subtitleSize;
    timeSize = p.getDouble('ui_time') ?? timeSize;
    sliderHeight = p.getDouble('ui_slider') ?? sliderHeight;
    avatarSize = p.getDouble('ui_avatar') ?? avatarSize;
    notifyListeners();
  }

  Future<void> _set(String key, double value, void Function(double) apply) async {
    apply(value);
    await _prefs?.setDouble(key, value);
    notifyListeners();
  }

  Future<void> setPlayerHeight(double v) =>
      _set('ui_player_h', v, (x) => playerHeightRatio = x);
  Future<void> setDanmaku(double v) =>
      _set('ui_danmaku', v, (x) => danmakuSize = x);
  Future<void> setInfo(double v) => _set('ui_info', v, (x) => infoSize = x);
  Future<void> setBarPadding(double v) =>
      _set('ui_barpad', v, (x) => barPadding = x);
  Future<void> setBarGap(double v) => _set('ui_bargap', v, (x) => barGap = x);
  Future<void> setTitle(double v) => _set('ui_title', v, (x) => titleSize = x);
  Future<void> setSubtitle(double v) =>
      _set('ui_subtitle', v, (x) => subtitleSize = x);
  Future<void> setTime(double v) => _set('ui_time', v, (x) => timeSize = x);
  Future<void> setSlider(double v) =>
      _set('ui_slider', v, (x) => sliderHeight = x);
  Future<void> setAvatar(double v) =>
      _set('ui_avatar', v, (x) => avatarSize = x);

  /// 恢复默认
  Future<void> resetAll() async {
    playerHeightRatio = 0.672;
    danmakuSize = 30;
    infoSize = 30;
    barPadding = 10;
    barGap = 8;
    titleSize = 13.5;
    subtitleSize = 12;
    timeSize = 12.5;
    sliderHeight = 3;
    avatarSize = 34;
    final p = _prefs;
    if (p != null) {
      for (final k in [
        'ui_player_h', 'ui_danmaku', 'ui_info', 'ui_barpad', 'ui_bargap',
        'ui_title', 'ui_subtitle', 'ui_time', 'ui_slider', 'ui_avatar',
      ]) {
        await p.remove(k);
      }
    }
    notifyListeners();
  }

  /// 当前全部参数的文本摘要（方便截图发给开发者）
  String summary() => '''
播放区高度系数 ${playerHeightRatio.toStringAsFixed(2)}
弹幕按钮 ${danmakuSize.toStringAsFixed(0)}px
信息按钮 ${infoSize.toStringAsFixed(0)}px
控制条留白 ${barPadding.toStringAsFixed(0)}px
控制条间距 ${barGap.toStringAsFixed(0)}px
主标题 ${titleSize.toStringAsFixed(0)}px
副标题 ${subtitleSize.toStringAsFixed(0)}px
时间文字 ${timeSize.toStringAsFixed(1)}px
进度条粗细 ${sliderHeight.toStringAsFixed(0)}px
房间头像 ${avatarSize.toStringAsFixed(0)}px''';
}



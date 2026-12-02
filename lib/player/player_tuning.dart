import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 播放页参数（外置为 JSON，改完点重载立即生效，不用重新编译）
///
/// 文件位置：/storage/emulated/0/Android/data/top.syncwe.sw_app/files/player_tuning.json
/// 不存在时用下面的默认值。
class PlayerTuning extends ChangeNotifier {
  PlayerTuning._();
  static final PlayerTuning I = PlayerTuning._();

  static const _path =
      '/storage/emulated/0/Android/data/top.syncwe.sw_app/files/player_tuning.json';

  /// 调参文件版本。改了下面任何默认值就 +1：
  /// 设备上残留的旧 JSON 会把代码默认值全部覆盖掉，导致「改了代码没变化」。
  /// 版本对不上时整份文件作废，回退到代码默认值。
  static const tuningVersion = 4;
  static const _versionKey = '_v';

  // ── 顶部栏 ──
  double topHeight = 44; // 顶部按钮区高度
  double titleSize = 18; // 标题字号
  double subtitleSize = 12; // 副标题字号
  double topIconSize = 20; // 返回/聊天图标
  double topBtnSize = 44; // 顶部按钮触控区

  // ── 中央控件 ──
  double centerPlaySize = 48; // 播放按钮直径
  double centerPlayIcon = 30; // 播放图标
  double seekSize = 36; // 快退/快进直径
  double seekIcon = 24; // 快退/快进图标
  double centerGap = 24; // 中心三个按钮间距

  // ── 底部控件 ──
  // 取 B站满档（112dp）的 2/3：进度条 24 + 按钮行 40 + 上下留白 5/5 = 74dp。
  // 用户实测满档太大、92dp 偏大，2/3 刚好。
  double bottomPadTop = 5;
  double bottomPadBottom = 5;
  double sliderBox = 24; // 进度条容器高
  double trackHeight = 8; // 轨道粗细
  double thumbRadius = 9; // 滑块半径
  double rowHeight = 40; // 控件行高
  double miniBtnW = 31; // 小按钮宽
  double miniBtnH = 37; // 小按钮高
  double miniIconSize = 17; // 小按钮图标
  double timeSize = 14; // 时间字号
  double ratePadH = 9; // 倍速胶囊水平内边距
  double ratePadV = 5; // 倍速胶囊垂直内边距
  double rateSize = 14; // 倍速字号

  // ── 房间条 ──
  double roombarH = 48; // 房间条高
  double roombarPadX = 12; // 房间条水平内边距
  double roombarPadY = 8; // 房间条垂直内边距
  double avatarSize = 34; // 头像直径
  double onlineSize = 13; // 在线人数字号
  double episodeH = 30; // 集数胶囊高
  double episodePadX = 10; // 集数胶囊水平内边距
  double episodeIcon = 13; // 集数胶囊图标
  double episodeGap = 5; // 图标与文字间距
  double episodeFont = 12; // 集数胶囊字号
  double voiceH = 32; // 语音胶囊高

  // ── tab 栏 ──
  double tabbarH = 38; // tab 栏高
  double tabSize = 52; // 单个 tab 宽度（触控区）

  // ── 表情栏 / 输入框 ──
  double emojiH = 52; // 表情栏高
  double emojiBall = 38; // 表情圆直径
  double emojiFont = 18; // 表情字号
  double inputH = 44; // 圆形按钮直径（表情 / 发送）
  double inputPadX = 12; // 输入区水平内边距
  double inputPadBottom = 8; // 输入区垂直内边距
  double inputRound = 999; // 输入框圆角（胶囊）
  double inputEmojiIcon = 21; // 表情按钮图标
  double sendIcon = 20; // 发送按钮图标

  // ── 进度条颜色 ──
  int pinkArgb = 0xFFE91E63;
  int btnBgArgb = 0x52000000; // 按钮底 32% 黑

  String _lastError = '';
  String get lastError => _lastError;
  bool get hasFile => File(_path).existsSync();
  String get filePath => _path;

  /// 从文件加载（不存在则保持默认）
  Future<void> load() async {
    _lastError = '';
    try {
      final f = File(_path);
      if (!f.existsSync()) {
        notifyListeners();
        return;
      }
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      // 版本不匹配：这份文件是旧版本留下的，里面的数值会压掉代码默认值，
      // 直接整份忽略并删掉，让界面用回当前代码里的默认值。
      if ((j[_versionKey] as num?)?.toInt() != tuningVersion) {
        _lastError = '调参文件版本过期（v${j[_versionKey]} ≠ v$tuningVersion），已忽略';
        try {
          f.deleteSync();
        } catch (_) {}
        notifyListeners();
        return;
      }
      double d(String k, double cur) => (j[k] as num?)?.toDouble() ?? cur;
      int i(String k, int cur) => (j[k] as num?)?.toInt() ?? cur;

      topHeight = d('topHeight', topHeight);
      titleSize = d('titleSize', titleSize);
      subtitleSize = d('subtitleSize', subtitleSize);
      topIconSize = d('topIconSize', topIconSize);
      topBtnSize = d('topBtnSize', topBtnSize);

      centerPlaySize = d('centerPlaySize', centerPlaySize);
      centerPlayIcon = d('centerPlayIcon', centerPlayIcon);
      seekSize = d('seekSize', seekSize);
      seekIcon = d('seekIcon', seekIcon);
      centerGap = d('centerGap', centerGap);

      bottomPadTop = d('bottomPadTop', bottomPadTop);
      bottomPadBottom = d('bottomPadBottom', bottomPadBottom);
      sliderBox = d('sliderBox', sliderBox);
      trackHeight = d('trackHeight', trackHeight);
      thumbRadius = d('thumbRadius', thumbRadius);
      rowHeight = d('rowHeight', rowHeight);
      miniBtnW = d('miniBtnW', miniBtnW);
      miniBtnH = d('miniBtnH', miniBtnH);
      miniIconSize = d('miniIconSize', miniIconSize);
      timeSize = d('timeSize', timeSize);
      ratePadH = d('ratePadH', ratePadH);
      ratePadV = d('ratePadV', ratePadV);
      rateSize = d('rateSize', rateSize);

      roombarH = d('roombarH', roombarH);
      roombarPadX = d('roombarPadX', roombarPadX);
      roombarPadY = d('roombarPadY', roombarPadY);
      avatarSize = d('avatarSize', avatarSize);
      onlineSize = d('onlineSize', onlineSize);
      episodeH = d('episodeH', episodeH);
      episodePadX = d('episodePadX', episodePadX);
      episodeIcon = d('episodeIcon', episodeIcon);
      episodeGap = d('episodeGap', episodeGap);
      episodeFont = d('episodeFont', episodeFont);
      voiceH = d('voiceH', voiceH);
      tabbarH = d('tabbarH', tabbarH);
      tabSize = d('tabSize', tabSize);
      emojiH = d('emojiH', emojiH);
      emojiBall = d('emojiBall', emojiBall);
      emojiFont = d('emojiFont', emojiFont);
      inputH = d('inputH', inputH);
      inputPadX = d('inputPadX', inputPadX);
      inputPadBottom = d('inputPadBottom', inputPadBottom);
      inputRound = d('inputRound', inputRound);
      inputEmojiIcon = d('inputEmojiIcon', inputEmojiIcon);
      sendIcon = d('sendIcon', sendIcon);

      pinkArgb = i('pinkArgb', pinkArgb);
      btnBgArgb = i('btnBgArgb', btnBgArgb);
    } catch (e) {
      _lastError = '$e';
    }
    notifyListeners();
  }

  /// 把当前参数写成文件（首次生成模板用）
  Future<void> saveTemplate() async {
    final f = File(_path);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'topHeight': topHeight,
      'titleSize': titleSize,
      'subtitleSize': subtitleSize,
      'topIconSize': topIconSize,
      'topBtnSize': topBtnSize,
      'centerPlaySize': centerPlaySize,
      'centerPlayIcon': centerPlayIcon,
      'seekSize': seekSize,
      'seekIcon': seekIcon,
      'centerGap': centerGap,
      'bottomPadTop': bottomPadTop,
      'bottomPadBottom': bottomPadBottom,
      'sliderBox': sliderBox,
      'trackHeight': trackHeight,
      'thumbRadius': thumbRadius,
      'rowHeight': rowHeight,
      'miniBtnW': miniBtnW,
      'miniBtnH': miniBtnH,
      'miniIconSize': miniIconSize,
      'timeSize': timeSize,
      'ratePadH': ratePadH,
      'ratePadV': ratePadV,
      'rateSize': rateSize,
      'roombarH': roombarH,
      'roombarPadX': roombarPadX,
      'roombarPadY': roombarPadY,
      'avatarSize': avatarSize,
      'onlineSize': onlineSize,
      'episodeH': episodeH,
      'episodePadX': episodePadX,
      'episodeIcon': episodeIcon,
      'episodeGap': episodeGap,
      'episodeFont': episodeFont,
      'voiceH': voiceH,
      'tabbarH': tabbarH,
      'tabSize': tabSize,
      'emojiH': emojiH,
      'emojiBall': emojiBall,
      'emojiFont': emojiFont,
      'inputH': inputH,
      'inputPadX': inputPadX,
      'inputPadBottom': inputPadBottom,
      'inputRound': inputRound,
      'inputEmojiIcon': inputEmojiIcon,
      'sendIcon': sendIcon,
      'pinkArgb': pinkArgb,
      'btnBgArgb': btnBgArgb,
    }));
  }

  /// 参数摘要（给调试面板显示）
  String summary() => '''
顶: h=${topHeight.toStringAsFixed(0)} 标题=${titleSize.toStringAsFixed(0)} 副=${subtitleSize.toStringAsFixed(0)} 图标=${topIconSize.toStringAsFixed(0)}
中: 播放=${centerPlaySize.toStringAsFixed(0)}/${centerPlayIcon.toStringAsFixed(0)} 快进退=${seekSize.toStringAsFixed(0)}/${seekIcon.toStringAsFixed(0)} 间距=${centerGap.toStringAsFixed(0)}
底: 高=${(bottomPadTop + sliderBox + rowHeight + bottomPadBottom).toStringAsFixed(0)} 进度=${sliderBox.toStringAsFixed(0)}/${trackHeight.toStringAsFixed(0)}/${thumbRadius.toStringAsFixed(0)} 行=${rowHeight.toStringAsFixed(0)} 小钮=${miniBtnW.toStringAsFixed(0)}×${miniBtnH.toStringAsFixed(0)}/${miniIconSize.toStringAsFixed(0)} 时间=${timeSize.toStringAsFixed(0)}
页: 房间条=${roombarH.toStringAsFixed(0)} 头像=${avatarSize.toStringAsFixed(0)} tab=${tabbarH.toStringAsFixed(0)} 表情=${emojiH.toStringAsFixed(0)}/${emojiBall.toStringAsFixed(0)} 输入=${inputH.toStringAsFixed(0)}''';
}

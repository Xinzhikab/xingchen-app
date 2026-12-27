# Kazumi 弹幕控件源码清单

来源为 [Predidit/Kazumi 7f32341](https://github.com/Predidit/Kazumi/tree/7f32341d3e9638f89f954c08556024049a981943)。许可见 [NOTICE](../../client/third_party/kazumi/NOTICE.md)。

| 上游源码 | 星辰位置（`client/lib/kazumi/` 下） | 接线和验证 |
| --- | --- | --- |
| `pages/player/player_item_panel.dart` 的输入栏 | `pages/player/danmaku_input.dart` | 保留底栏输入和确认流程。同步房间编辑时不暂停。播放器测试验证空输入、发送与失败留稿 |
| `pages/player/danmaku_destination_sheet.dart` | `pages/player/danmaku_destination_sheet.dart` | 两个目标分别传 `chat` 和 `video`，都走星辰现有房间事件。界面说明视频目标发送到当前房间 |
| `pages/settings/danmaku/danmaku_settings_sheet.dart` | `pages/settings/danmaku/danmaku_settings_sheet.dart` | 保留外观/播放标签与滑杆范围。接入星辰的画布状态和 SharedPreferences。播放器测试验证设置更新与写入 |
| `pages/player/player_panel_hold.dart` | `pages/player/player_panel_hold.dart` | 保留焦点占用与释放，接入星辰控制栏隐藏计时器 |

适配继续使用星辰现有弹幕默认值、开关和设置图标。画布沿用 canvas_danmaku，切集、切房和房间代次变化会清理已有弹幕。时间校准、屏蔽规则、中日文转换和远程弹幕源未接入。

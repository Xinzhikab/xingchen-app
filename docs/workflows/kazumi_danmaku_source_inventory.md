# Kazumi 弹幕控件移植清单

## 上游来源

- 项目：Predidit/Kazumi
- 本地参考目录：`/tmp/Kazumi`
- 主要文件：
  - `lib/pages/player/player_item_panel.dart`
  - `lib/pages/player/danmaku_destination_sheet.dart`
  - `lib/pages/settings/danmaku/danmaku_settings_sheet.dart`
  - `lib/pages/player/player_item.dart`
- 弹幕渲染依赖：`canvas_danmaku`
- 许可证：按 `client/third_party/kazumi/NOTICE.md` 记录

## 功能映射

| Kazumi 功能 | 星辰实现 | 状态 |
| --- | --- | --- |
| DanmakuScreen | `DanmakuOverlay` | 已接入 |
| 弹幕开关 | `AuthService.danmakuEnabled` | 已接入 |
| 输入弹幕 | 全屏 `showDanmakuInput` | 已接入 |
| 发送目标选择 | 聊天室 / 视频弹幕底部选择 | 已接入，协议共用房间 danmaku，并发送 destination 字段 |
| 字体大小 | `AuthService.danmakuOption` | 已接入 |
| 不透明度 | `AuthService.danmakuOption` | 已接入 |
| 显示区域 | `AuthService.danmakuOption` | 已接入 |
| 行间距 | `AuthService.danmakuOption` | 已接入 |
| 停留时间 | `AuthService.danmakuOption` | 已接入 |
| 顶部、底部、滚动类型 | `AuthService.danmakuOption` | 已接入 |
| 时间校准 | Kazumi 的远程弹幕时间轴 | 未支持，当前协议是实时房间弹幕 |
| 屏蔽规则 | Kazumi shield settings | 未支持 |
| 中日文转换 | Kazumi danmaku converter | 未支持 |
| 弹幕源搜索 | Kazumi Danmaku API | 未支持，当前使用房间 Socket 事件 |

## 验收重点

- 控件入口来自全屏播放器顶栏
- 输入为空和发送失败有提示
- 发送目标选择后才发送
- 设置修改立即更新当前画布
- 切集、切房、关闭页面后控制器和监听器释放
- 未支持项不显示为已完成的设置

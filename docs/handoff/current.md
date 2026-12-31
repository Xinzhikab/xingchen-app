# v1.1.33 (+149) 正式版实机验收

[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261231-v1.1.33) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261231-v1.1.33/xingchen-v1.1.33-arm64-v8a.apk) · [发布记录](../releases/v1.1.33-20261231.md) · [更新清单](../../updates/latest.json) · [v1.1.32 交接](archive/2026-12-31-v1.1.32.md)

审查修复 `3bb5687`，构建 `a2d3be0`。Kotlin 107 项、Flutter 定向 251 项、全量 586 项通过，3 项按环境跳过。正式证书、Manifest、ARM64 与回下载比对均通过。

## vivo 与双端房间回归（无 ADB 设备，待验收）

1. 从 v1.1.32 覆盖升级。上传、清除头像，确认旧本机昵称和签名保留，并核对个人页、聊天室、成员名单头像。双端验证房主改名后首页立即更新。
2. 双端测试横屏切集、短视频片尾提前量和同步下一集。让 Media3 遇到不支持的解码格式，检查 MPV 暂停定位后再跟随房间起播。
3. 在 Media3 横竖屏打开视频详情和片尾设置，确认画面继续播放、详情持续更新。
4. 继续核对上版遗留的夸克 MKV Cues 与 MP4 moov 文件尾跳转，见归档步骤。

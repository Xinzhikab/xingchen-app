# v1.1.27 (+143) 正式发布与实机验收

- 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.27/xingchen-v1.1.27-arm64-v8a.apk) · [发版记录](../releases/v1.1.27-20261230.md) · [上版交接](archive/2026-12-30-v1.1.26.md)。
- 修复 `cb65d63`，构建 `0e29beb`。定向 137 项通过，Flutter 全量 437 项通过、3 项条件跳过，分析无错误或警告。正式验签、ARM64、Manifest 和回下载逐字节比对通过。[更新清单](../../updates/latest.json)已生成。
- 用户在 v1.1.26 实测 B 站原画约 345 ms 起播且弹幕完整。诊断 `MKMTXGJX` 的 412 由代理出口触发，新版保留本机 Cookie 白名单、访客标识和 412 提示加固。

## 外部验收

1. vivo 覆盖升级到 v1.1.27，在 5G 分别以游客和扫码登录检查首页封面、搜索「龙与虎」、视频详情、原画和弹幕。代理环境若持续返回 412，记录界面提示。
2. 用多 P 与大合集各开一场一起看，从竖屏、横屏和「下一集」切换。确认当前集高亮、成员同步、房主画质偏好和成员权限提示。
3. 在手机上验证「B站视频一起看」的搜索、粘贴、清空，以及大合集快速定位和画质选择。

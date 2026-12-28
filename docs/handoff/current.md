# 房间 MKV 播放与 WebView 纯 WebView 验收，待 vivo 复测

- 2026-12-28，`feature/source-picker`。独立只读终审 `bdfc7bb1` PASS。
- 客户端修补提交 `3f58218`，构建提交 `365d571`。
- [v1.1.19-rc.4](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.4) 为 GitHub 预发布，versionCode 129。
- [直接下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261228-v1.1.19-rc.4/xingchen-v1.1.19-rc.4-arm64-v8a.apk)，53,247,920 字节。
- SHA-256 `7f3225e9d7a36ee757ab16fc782391b74ab08ef51c498e22ca61d1dea3056a09`
- Android 外部直链统一走 WebView，移除 MKV 的 MPV 路由和 WebView 到 MPV 回退。页面硬件加速、Hybrid Composition、真实 Origin、Safe Browsing、`MIXED_CONTENT_NEVER_ALLOW` 和无强制 `no-referrer` 配置对齐 SyncWatch。
- WebView 只对明确瞬时网络错误有限重试。会话失效立即取消 JS 计时器和旧源，`net::ERR_FAILED`、解码错误与格式不支持错误进入终态。重试恢复保留进度、倍速、音量、静音和暂停意图。
- 全量 `flutter analyze` 0 error，输出 181 条既有 info。全量测试 **142 通过 / 0 失败 / 3 跳过**。
- ARM64 Release APK 构建成功。Manifest、`top.syncwe.xingchen`、INTERNET、正式签名和 `arm64-v8a` 校验通过。GitHub 回下载 `cmp` 一致。
- 待 vivo 真机验收登录、MP4 首帧、原 MKV 画面和声音、连续切集、断网重连、多人联播与手动刷新。
- [上次交接](archive/2026-12-28-quark-pds.md)记录 xc-smoke 返回 200，watch 公网入口返回 504，仍待排查。本次未复测网关。

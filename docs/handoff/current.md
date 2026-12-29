# v1.1.20 正式发布与后续验收

- `v1.1.20 (+136)` 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[固定发布页](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.20) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.20/xingchen-v1.1.20-arm64-v8a.apk) · [发版记录](../releases/v1.1.20-20261229.md)。
- `feature/source-picker` 已合入「我的」页 `e3dc908`，包含此前 Media3 起播软同步与预读修复 `8310663`。正式标签 `client-release-20261229-v1.1.20` 指向构建提交 `366bd29`。
- Flutter 分析 0 错误、0 警告、174 条提示。全量 Flutter 测试 261 通过、3 项条件跳过。Kotlin 全量 54/54 通过，Gradle 复用验证报告。
- APK 55,186,354 字节，仅 `arm64-v8a`。Manifest 包名、应用名、版本及网络权限通过，正式证书验签通过。GitHub 资产摘要与本地 SHA-256 一致，回下载 `cmp` 逐字节一致。
- SHA-256 `e03816f00fea6f7efc0e99d9af02a485b2226fd76a6d06f0d42334d98588af13`。

## 下一步

- 「我的」页 Phase 2 后端补齐。延续账号与服务器隔离，当前资料编辑和续播偏好以本地持久化为准。
- vivo 实机验收。安装正式 APK 后验证「我的」页、切号切服与诊断隔离、4K 起播与软同步、连续切集、后台锁屏保活、回前台及断网重连。此前 vivo 已确认 15.8 GB 4K HEVC 硬解和 6 声道 AAC 正常，本版待复测。
- 上一任务的细节见 [Media3 起播同步与分段预读](archive/2026-12-29-media3-start-sync.md)。

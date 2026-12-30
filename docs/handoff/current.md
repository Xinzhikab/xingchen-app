# v1.1.23 正式发布与实机验收

- `v1.1.23 (+139)` 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[固定发布页](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261230-v1.1.23) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.23/xingchen-v1.1.23-arm64-v8a.apk) · [发版记录](../releases/v1.1.23-20261230.md)。
- `feature/source-picker` 上的波次 2 整合 `526ee5b`、B站存储异常修复 `022cf7e` 已纳入构建 `a1282f2`。上版见[交接归档](archive/2026-12-29-v1.1.22.md)。
- Flutter 分析 0 错误、0 警告，全量测试 398 通过、3 项条件跳过。Kotlin Release 单测 89/89 通过。正式证书 v2、Manifest、单一 ARM64 ABI、GitHub 资产摘要、回下载 `cmp` 和[更新清单](../../updates/latest.json)校验通过。
- APK 56,171,278 字节，SHA-256 `b99a452c86e25f4073cd4ad57164c5b1fa4d1f27e99c7ab32062873586656ced`。

## 外部验收

1. 在 vivo 手机从 `v1.1.22 (+138)` 检测更新，下载并覆盖安装，确认版本号和历史记录。
2. 在 B站、虎牙、斗鱼、抖音切换直播间、画质与线路，检查断线恢复。
3. 两台手机分别以游客和已扫码账号加入同一房间，验证 B站选分 P、画质独立、切换账号和退出。
4. 在片库、B站直播、B站视频之间切换，确认旧视频弹幕清空、聊天室消息独立，回归后台保活和重连。

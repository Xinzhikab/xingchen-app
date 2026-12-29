# v1.1.22 正式发布与波次 2

- `v1.1.22 (+138)` 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[固定发布页](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.22) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.22/xingchen-v1.1.22-arm64-v8a.apk) · [发版记录](../releases/v1.1.22-20261229.md)。
- 发布分支 `feature/source-picker`。波次 1A `060cbf8`、波次 1B `a51c676` 和「我的」页接线 `b663980` 已纳入构建提交 `2584365`。
- 「我的」页星海风格统一，历史和相册可直接打开，数量来自当前账号。支持观影历史进度写回和时间线、Media3 截图和 Android 10 及以上系统相册导出。
- Flutter 全量 320 通过、3 项条件跳过，Kotlin 全量 72/72 通过。APK 仅 `arm64-v8a`，55,383,930 字节。正式证书验签、GitHub 资产摘要、回下载 `cmp` 和[应用内更新清单](../../updates/latest.json)校验通过。
- SHA-256 `cdafcf67b4b8f72eaa44e1011830a30f1e3760c7070ce984d9a48094a74819bf`。

## 下一步立即启动波次 2

1. SimpleLive 直播移植。
2. Bilibili 视频一起看。

## 外部验收

- vivo 实机验证从 `v1.1.21 (+137)` 检测更新、下载安装，回归观影历史写回与续播、Media3 截图、换号隔离和系统相册导出。
- 4K 起播、快进快退同步、切集、后台保活及重连继续按[上版交接](archive/2026-12-29-v1.1.21.md)回归。

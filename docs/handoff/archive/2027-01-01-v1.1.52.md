# v1.1.52 发布后交接

分支 `feature/source-picker`，热修 `c98b0c1`，构建/标签目标 `83ece56`。[发布记录](../releases/v1.1.52-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.51.md)

- [x] `v1.1.52 (+168)` 已正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.52)；正式签名、Manifest、仅 ARM64、上传回下载 cmp 一致。
- [x] 修复 Hi10P 等影片 Media3 4001–4003 未触发软解；保留一次回退、记忆与失败清理，补齐 DRM/NOT_MEDIA 排除。
- [x] 原生按 renderer 格式支持细分 4001/4003，报告 error 轨道；未知分类 4003 契约、4004/4005 与 FLAC 回退保持。
- [x] 只读审查 P0 0 / P1 0；Flutter 定向 24、Kotlin 11、Python 36、Flutter 全量 1349 项通过（3 跳过）；Analyze 0 error / 0 warning（192 info）。
- [x] updates/latest.json：1.1.52 / 168，3 条非空 notes；APK 58,614,990 字节，SHA-256 `1c094cf7dddd428f1bb4d5ec56dd3e3573ad0e8b1b8b345ffc85c80c77115fcd`。
- [x] 临时 notes、Python 字节码已清理，构建散列缓存仅保留最新 2 个；根目录旧应用/商店主题未改，未执行 NAS SSH 或 suggest_workflow。
- [x] 顶层已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.52 / 168`，原 inode `6886676` / `xin:Users` / `644`，未重启容器；主备 `/api/app-update/latest` 均已返回 `1.1.52 / 168`）。
- [ ] 实体机验收：诊断影片 Hi10P + FLAC 自动软解、记忆与失败清理；网络/Range/DRM 排除、连续切集、横竖屏及前后台回归。

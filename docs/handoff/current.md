# v1.1.29 (+145) 正式发布与实机验收

- [GitHub 正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261230-v1.1.29) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.29/xingchen-v1.1.29-arm64-v8a.apk) · [发版记录](../releases/v1.1.29-20261230.md) · [上版交接](archive/2026-12-30-v1.1.28.md)。
- 保活功能 `171256d`，通知隔离 `efce04c`，构建 `9e71034`。Kotlin 99 项通过，Flutter 460 项通过、3 项条件跳过，分析无错误或警告。正式签名、ARM64、Manifest 和回下载逐字节比对通过。[更新清单](../../updates/latest.json)已生成。

## 外部验收

1. vivo 从 v1.1.28 覆盖升级，核对已有登录和房间连接。在「设置」中核对后台保活状态、系统通知权限和电池优化豁免，修改系统设置后返回，检查状态刷新。
2. 分别在默认电池限制和允许后台高耗电时锁屏超过 1 分钟，用另一台设备观察房间在线与重连情况。
3. 从通知栏停止后台保活，确认收起通知栏后服务保持暂停，回到前台后服务恢复且仍已登录。
4. 退出账号再换号登录，确认旧通知的暂停动作不会停止新账号的服务，新通知仍可正常暂停。上版播放器与双机同步回归项见[上版交接](archive/2026-12-30-v1.1.28.md)。

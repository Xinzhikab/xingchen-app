# v1.1.25 (+141) 正式发布与实机验收

- 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.25/xingchen-v1.1.25-arm64-v8a.apk) · [发版记录](../releases/v1.1.25-20261230.md) · [上版交接](archive/2026-12-30-v1.1.24.md)。
- 修复 `ee7901f`，构建 `b4d9037`。分析无错误和警告。全量测试通过 421 项，条件跳过 3 项。正式验签、ARM64、Manifest、回下载逐字节比对和[更新清单](../../updates/latest.json)核验通过。
- 本机游客直连 B 站、斗鱼、虎牙均收到鉴权确认和首条弹幕。抖音直播弹幕暂不支持。

## 外部验收

1. vivo 从 v1.1.24 覆盖升级，核验首页房卡、直播直达、切台及退房清屏。
2. 房主从片源页粘贴 B 站分享文案，切换分 P。成员检查本机扫码、重启恢复和解绑隔离。
3. 横竖屏切换后检查弹幕显示，并从「我的」上传诊断。服务端请求体上限由服务端负责人另行调整，本版未修改服务端。

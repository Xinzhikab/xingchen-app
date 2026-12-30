# v1.1.26 (+142) 正式发布与实机验收

- 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.26/xingchen-v1.1.26-arm64-v8a.apk) · [发版记录](../releases/v1.1.26-20261230.md) · [上版交接](archive/2026-12-30-v1.1.25.md)。
- 修复 `7f521cf`，构建 `3966ee6`。Flutter 全量 426 通过、3 条件跳过，Kotlin Release 89 通过，分析无错误或警告。正式验签、ARM64、Manifest、回下载逐字节比对和[更新清单](../../updates/latest.json)核验通过。
- B 站游客样本的 DASH 音视频首字节均返回 HTTP 206。抖音访客会话获取成功，热门列表仍返回验证要求，详情接口返回未开播房间。

## 外部验收

1. vivo 从 v1.1.25 覆盖升级，播放、退出、切底栏和重启后检查「继续观看」与进度。切房或切账号时确认不显示旧记录。
2. 在直播广场切换抖音、虎牙、斗鱼与 B 站，确认登录横幅仅在 B 站显示。记录当前网络的抖音热门列表和直播间详情表现。
3. 使用 B 站游客和本机扫码登录分别检查视频实际起播、横竖屏和切分 P。

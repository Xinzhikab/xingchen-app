# v1.1.32 (+148) 文件尾跳转热修

[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261231-v1.1.32) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261231-v1.1.32/xingchen-v1.1.32-arm64-v8a.apk) · [发布记录](../releases/v1.1.32-20261231.md) · [更新清单](../../updates/latest.json) · [上版交接](archive/2026-12-31-v1.1.31.md)

修复提交 `93d2375`，构建提交 `40ca5e7`。Kotlin 107 项通过，Flutter 分析与全量测试通过。正式证书、Manifest、ARM64 和回下载比对通过。

本地 CDN 模拟验证了距 EOF 6,864 字节的开放式读取、指定长度截断和闭区间被忽略后的重试。重试仍返回 200、范围或版本不符时继续拒绝。

## vivo 回归（无 ADB 设备，待验收）

1. 从 v1.1.31 覆盖升级，播放夸克《剑来》第一季第 1 集 MKV。检查起播跳到尾部 Cues 后能回到正片，拖动进度到片尾再返回，确认不再出现「片源不支持此范围请求 · Media3 2000」。
2. 选用尾部含 moov 的 MP4 检查起播、跳转、连续播放与退出重进。异常反馈仅记录诊断码、偏移量和响应状态。

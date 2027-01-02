# v1.1.30 (+146) 正式发布与实机验收

- [正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261230-v1.1.30) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.30/xingchen-v1.1.30-arm64-v8a.apk) · [发布记录](../releases/v1.1.30-20261230.md) · [更新清单](../../updates/latest.json) · [上版交接](archive/2026-12-30-v1.1.29.md)
- 修复提交 `f73446e`，构建提交 `6015fbe`。Flutter 定向 131 项通过，全量复跑 483 项通过、3 项条件跳过。正式签名、Manifest、ARM64 和回下载比对通过。

## vivo 与双机回归

1. 从 v1.1.29 覆盖升级。横屏播放 B 站多 P，检查标题只出现一次，追番、更多、倍速、比例和子菜单风格一致，矮屏滑动后可选最后一项。
2. 房主与普通成员共同播放片库剧集和 B 站合集，正常播至片尾，确认本集记录为已看完，下一季或下一分区从第一集起播，成员跟随且只切一次。
3. 关闭房主端自动连播，或从最后五秒续播，确认不误跳。全剧末集应停在片尾。保活回归见[上版交接](archive/2026-12-30-v1.1.29.md)。

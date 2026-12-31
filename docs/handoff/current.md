# v1.1.34 (+150) 正式版验收

[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261231-v1.1.34) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261231-v1.1.34/xingchen-v1.1.34-arm64-v8a.apk) · [发布记录](../releases/v1.1.34-20261231.md) · [更新清单](../../updates/latest.json) · [v1.1.33 交接](archive/2026-12-31-v1.1.33.md)

构建提交 `b491c8d`。Flutter 定向 82 项、全量 598 项、Kotlin 107 项、清单脚本 4 项通过。全量测试有 3 项按环境跳过。正式证书、Manifest、ARM64 与回下载比对均通过。

## 实机回归

1. 从安卓 v1.1.33 覆盖升级并查看更新。验证 CDN 暂时滞后时仍取得构建号 150，确认安装成功且新版开启后无过期更新提示。
2. 登录、重启恢复、退出后再次冷启动，确认旧会话不会自动恢复。继续核对[v1.1.33 交接](archive/2026-12-31-v1.1.33.md)的头像与双端播放回归。
3. [iOS 无签 IPA 工作流](https://github.com/Xinzhikab/xingchen-app/actions/runs/52908358257) · 已自动触发，Xcode 编译 media_kit_video 时缺少 MPV 渲染符号，未生成 IPA。产物可用后需自行签名，在 iOS 15 或以上设备验证双端登录、会话恢复、媒体播放与相册权限。

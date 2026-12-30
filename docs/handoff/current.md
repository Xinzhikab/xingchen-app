# v1.1.31 (+147) 正式发布与实机验收

[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261230-v1.1.31) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.31/xingchen-v1.1.31-arm64-v8a.apk) · [发布记录](../releases/v1.1.31-20261230.md) · [更新清单](../../updates/latest.json) · [上版交接](archive/2026-12-30-v1.1.30.md)

修复提交 `39eb288`，构建提交 `7789593`。Flutter 定向 62 项通过，全量 523 项通过、3 项条件跳过。Kotlin 105 项和清单测试 4 项通过。正式签名、Manifest、ARM64 和回下载比对通过。

## vivo 与双机回归

1. 从 v1.1.30 覆盖升级，检查普通账号仍可自动登录。浅色系统主题横屏全屏打开聊天室，确认背景为深色，退出全屏后检查原主题。滚动片库并切换横竖屏，观察帧率和海报加载。
2. 同账号同房间切换主备服务器，确认系统提醒、未读数与历史通知清空，恢复后只提醒新消息。Android 13 及以上复制房主邀请口令与管理邀请码，确认系统浮窗不展示明文。
3. 管理员生成邀请码或打开确认框后切后台，再返回时核验资格，旧内容不可见。普通账号不应显示管理入口。窄屏注册与重置流程检查 8 位验证码完整可见。

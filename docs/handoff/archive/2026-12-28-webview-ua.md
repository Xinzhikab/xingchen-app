# 当前任务卡：修复 Android WebView 片源连接失败

- **分支**：`feature/source-picker`
- **现象**：v1.1.18 在 vivo 上出现 `WebView 媒体错误 · net::ERR_FAILED`、`ERR_CONNECTION_CLOSED`，随后部分请求报“网盘直链校验未通过”。
- **判断**：WebView 请求已进入网络层，但上一版强制使用随机桌面 UA。夸克边缘节点可能按 UA 关闭连接。SyncWatch 使用系统 Android WebView UA，仅追加应用标识。
- **修复**：移除随机 UA，改用系统 WebView 原生 Android UA，并追加 `XingchenAndroid/1.1.18` 标识。其余首帧、无 Referer、混合内容兼容和脱敏错误日志保持不变。
- **代码提交**：`73eaa72`。
- **发布**：`v1.1.19`，versionCode 125，正式 ARM64 APK。
- **下载**：https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19
- **SHA-256**：`2043f16c9cbf8fe073510140c3cacbf6ef6a31dbd3865d859ed94611a7ca1d9b`
- **测试**：全量测试 126 项通过、3 项跳过。`flutter analyze --no-pub --no-fatal-infos` 无 error，仅项目既有 info。
- **验收**：未做 vivo 真机验证。若 v1.1.19 仍报 `ERR_FAILED`，需要保留新的 HTTP 状态或错误日志，再判断是否是夸克签名过期、源站连接策略或容器格式问题。

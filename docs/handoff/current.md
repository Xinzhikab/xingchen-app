# 当前任务卡：房间网盘直链解析失败

- 分支 `feature/source-picker`，客户端基线 v1.1.19。
- 星辰小测服 15:35 和 15:43 两次同一资源 `fs-link / ORIGIN_NOT_ALLOWED`。当前日志未记录节点，不能判定具体来源。之前的 WebView 连接错误另待验证。
- 小测服已备份代码和三个数据库，部署[限频诊断](../../server-patches/quark-origin/README.md)，保留服务端校验。隔离测试 220 项通过，容器健康。等待新请求确定拒绝节点。
- 房间选集由房间状态决定，同集并发共用请求。直链校验失败或不可用时等待 350 ms 后重试一次。切集、关闭页面或权限错误不会继续重试。失败后右上角刷新可重新解析。
- 客户端定向测试 35 项通过。全量 133 项通过、3 项跳过，分析仅有 info。无 ADB 真机，待 vivo 验收。
- [v1.1.19-rc.1](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.1) 已发布，versionCode 126，修复 ee5790f，构建 5f58cb9。ARM64、Manifest、正式签名与回下载 cmp 均通过。
- SHA-256 `a21bad7ceed2aa7a6b1209ca643ece1e72ccd67247ddd3dcb7f14e0894526255`
- [上次交接](archive/2026-12-28-webview-ua.md)

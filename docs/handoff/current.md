# 当前任务卡：房间网盘直链解析失败

- 分支 `feature/source-picker`，客户端基线 v1.1.19。
- 星辰只分发校验通过的直链，由手机直连网盘播放。小测服 15:35、15:43、16:30:04 同一资源在 `fs-link` 阶段报 `ORIGIN_NOT_ALLOWED`，16:30 记录为 unknown、默认端口。下发前失败，早前 WebView 连接错误需单独验证。
- 16:45 北京时间已备份代码和三个数据库，更新[限频诊断](../../server-patches/quark-origin/README.md)。仅补充来源分类，未放宽规则。隔离测试 221 项通过，容器健康，两个入口均返回 200。等待新请求核对分类。
- 房间选集由房间状态决定，同集并发共用请求。直链校验失败或不可用时等待 350 ms 后重试一次。切集、关闭页面或权限错误不会继续重试。失败后右上角刷新可重新解析。
- 客户端定向测试 35 项通过。全量 133 项通过、3 项跳过，分析仅有 info。无 ADB 真机，待 vivo 验收。
- [v1.1.19-rc.1](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.1) 已发布，versionCode 126，修复 ee5790f，构建 5f58cb9。ARM64、Manifest、正式签名与回下载 cmp 均通过。
- SHA-256 `a21bad7ceed2aa7a6b1209ca643ece1e72ccd67247ddd3dcb7f14e0894526255`
- [上次交接](archive/2026-12-28-webview-ua.md)

# v1.1.51 发布后交接

分支 `feature/source-picker`，修复提交 `275c8a2`，构建/标签目标 `afedda3`。[发布记录](../releases/v1.1.51-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.50.md)

- [x] `v1.1.51 (+167)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.51) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.51/xingchen-v1.1.51-arm64-v8a.apk)，正式签名、Manifest、仅 arm64-v8a 与回下载 cmp 一致。
- [x] 修复 HTTPS 自定义 connectionFactory 漏做 TLS 导致 HTTP 400；使用原域名 SNI/证书校验、失败换已校验 IP、取消/关闭及迟到 Socket 清理。
- [x] Raw 传输失败后依次尝试 gh-proxy、合法 jsDelivr、ghfast、官方 GitCode；镜像 HTTP 错误可切换，原站 HTTP 错误不触发镜像，凭据/SSRF/DNS/FakeIP/逐跳重定向/5 MiB 护栏保留。
- [x] 独立只读审查及最终复核 P0 0 / P1 0，两项 P2 补强已落实；Dart SecureSocket 已接管的永久悬停握手无法通过原 Socket 强制取消，平台边界已记入发布记录。
- [x] 定向 98 项、Python 36 项、Flutter 全量 1349 项通过（3 跳过）；Analyze 0 error / 0 warning（192 info）；加载指示器红线 0 处，SurfaceProducer 保持启用。
- [x] 仓库外真实 HttpClient + connectionFactory + SecureSocket.secure 验证原站 HTTP 200，原域名 SNI/证书有效，解析 6 条；临时脚本和 notes 均已删除。
- [x] updates/latest.json：1.1.51 / 167，4 条非空 notes；APK 58,614,990 字节，SHA-256 `baa235dd436446335d32e05b396814ff7658dee253efc42f92e806df967a75b6`。
- [x] 构建散列缓存仅保留最新 2 个；未修改主题商店、用户主题或根目录旧应用，未执行 NAS SSH 或 suggest_workflow。
- [x] 顶层已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.51 / 167`，原 inode `6886676` / `xin:Users` / `644`，未重启容器；主备 `/api/app-update/latest` 均已返回 `1.1.51 / 167`）。
- [ ] 实体机回归：5G/双栈 HTTPS 导入、镜像故障切换及取消重试。

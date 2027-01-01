# v1.1.50 发布后交接

分支 `feature/source-picker`，功能提交 `72cfc51`，构建/标签目标 `10a86e4`。[发布记录](../releases/v1.1.50-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.49.md)

- [x] `v1.1.50 (+166)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.50) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.50/xingchen-v1.1.50-arm64-v8a.apk)，正式签名、Manifest、仅 `arm64-v8a` 与回下载 `cmp` 一致。
- [x] 修复多 IP 连接、常规请求头与 HTTP 状态、GitHub 网页地址转换及 main→master；Raw 传输失败才回退安全镜像，保持 DNS/FakeIP、SSRF、逐跳重定向与 5 MiB 限制。
- [x] 兼容目录可选字段、规则集合、Markdown 围栏与 URL 空白；房间按 256 KiB 分片、逐片代次隔离，空导入短路，单条请求超过 480 KiB 提前拒绝。
- [x] 导入安全中文错误、脱敏阶段诊断、Android SAF 文件选择及置顶进度/错误/限量预览上线。
- [x] 独立只读审查提出的 1 项 P1 和 2 项 P2 已修清并补测：凭据/片段链接禁镜像、权限恢复解除 busy、超大单条预检。
- [x] 定向 115 项、Python 36 项、Flutter 全量 1341 项通过（3 跳过）；Analyze 0 error / 0 warning（192 info）；加载指示器红线 0 处，Android MPV SurfaceProducer 保持启用。
- [x] `updates/latest.json` 为 `1.1.50 / 166`，含 8 条分类更新说明；APK 58,614,990 字节，SHA-256 `4fe95495cf8bc6d4ee55cc42ad40b4eb249dcde09f0f5325a4e1b5a528692179`。
- [x] 临时 Release Notes 已删除，Flutter 构建散列缓存仅保留最新 2 个；未修改主题商店、用户主题或根目录旧应用。
- [x] 顶层已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.50 / 166`，原 inode `6886676` / `xin:Users` / `644`，未重启容器；主备 `/api/app-update/latest` 均已返回 `1.1.50 / 166`）。
- [x] 顶层已完成 `v1.1.41→v1.1.50` 逢十自我进化复盘并将精炼护栏落盘至 `AGENTS.md`（下个逢十节点 `v1.1.60`）。
- [ ] 实体机回归：5G/双栈规则导入、GitHub/镜像回退、本地 JSON 选择、长目录反馈、权限恢复及账号/房间切换。

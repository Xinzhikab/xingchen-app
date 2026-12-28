# 当前任务卡：房间夸克直链已修复，待备用入口与真机验收

- 分支 `feature/source-picker`。2026-12-28 08:30:04、08:46:59 UTC 同一资源在 `fs-link` 被拒。复查该资源时确认 `dl-c-zb.pds.quark.cn` 不匹配原有单层 drive 节点规则，历史日志只保留了分类。
- [PDS 补丁](../../server-patches/quark-origin/README.md)安全复审 PASS。仅扩展到上述节点，显式配置也须满足夸克门槛。断网隔离测试 228 通过，0 失败，0 跳过。
- Nas 备份目录 `/vol1/1000/docker/xingchen-smoke-1218/pds-20261228-094936/backup`。挂载源码与备份一致，三个 SQLite 在线快照通过独立 SHA-256 比对和完整性检查，四份文件的校验清单已复核。完整代码摘要见补丁记录。
- 09:51 UTC 仅重启 `xingchen-smoke-1218-signal-1`。上线前后摘要分别匹配 `7bb25abd2e8d`、`98e68b7a367d` 开头的已核验版本。容器 healthy，重启计数 0，健康检查 200。
- 原房间、原资源仅复验元数据。现行校验通过，受控进程记录 `quark_direct_validated` 的 `rotating` 事件，无拒绝诊断。未请求视频内容。
- **公网验收未全部通过**。xc-smoke 返回 200，watch 从本机和 Nas 复查均返回 504。容器内以两个主机名访问管理页均为 200，待排查 watch 公网链路。未改网关。
- `client/` 本次无代码变更，沿用已发布的 `v1.1.19-rc.1 (+126)`。同集并发合并，失败后等待 350 ms 重试一次，仍可手动刷新。待 vivo 真机复播原片、切集和刷新，确认手机直连播放与 WebView 表现。
- [上次交接](archive/2026-12-28-webview-ua.md)

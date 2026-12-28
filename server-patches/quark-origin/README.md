# 星辰小测服夸克直链校验

仅用于 xingchen-smoke-1218-signal-1。已配置 dl-c-zb-u.drive.quark.cn 的实例接受 drive.quark.cn 下单层 dl- 下载节点，限定 HTTPS 默认端口。其余实例沿用精确来源列表。保留外层 URL 结构检查及路径、查询参数、凭据校验。quark_direct_validated 仅记录 configured 或 rotating，不表示手机已下载成功。

2026-12-26 18:53 UTC 部署。镜像 03bc470fb88c，挂载源 direct-1220-3833/provider-direct.js。补丁前 SHA-256 为 19da3befbfeb62134c71972b0cbe04970da633e0da69983be019926036876455，补丁后为 4152a61c894f916f5603eb6a4f42ac4f94855733e38922bba2bc86cd0c257604。

2026-12-28 08:04 UTC 部署 diagnostic.patch。该版 SHA-256 为 1a420c6805730ad94c57988b7f3aba17f887e3aba56f6e66c52e99657b59da5d。每分钟最多记录一次 quark_origin_rejected，仅含符合规则的节点名或 unknown、是否非默认端口。拒绝规则保持不变。

2026-12-28 08:45 UTC 在该版之上应用 family.patch。当前 SHA-256 为 7bb25abd2e8d9d15333580eeabdbf9e31a1978fd1c6727bc2a68f5fbb71b2532。新增固定的 family 分类，用于区分 OpenList 同源、夸克、UC、其他云服务、IP、其他来源和脱敏结果。分类仅用于诊断，不能作为信任依据。星辰只向客户端分发校验通过的地址，不请求视频内容。

复验使用线上 src 和 test 隔离副本，应用既有 room-detach/tests.patch 对齐已部署的删房逻辑，再把 quark-origin.test.js 复制至 test/。对照上面摘要，按 provider.patch、diagnostic.patch、family.patch 顺序仅应用缺少的补丁。使用同一镜像断网执行 node --test --test-concurrency=2 test/*.test.js test/sources/*.test.js。运行时源码只有 provider-direct.js 变化。

回滚分类时在 NAS 项目目录 /vol1/1000/docker/xingchen-smoke-1218 核对当前文件仍为 family.patch 后摘要。验证 diag-family-20261228-0841/backup/sha256 后，仅将其中 provider-direct.js 用保留权限的临时文件原子替换挂载源。重启该信令容器，确认容器内摘要恢复、服务 healthy 和两个公网管理入口可达。短暂重连，不改配置、数据或其他容器。更早的 diag-origin-20261228-0743/backup 和 quark-origin-20261226-1849/backup 分别用于回滚最初的诊断和节点校验变更。

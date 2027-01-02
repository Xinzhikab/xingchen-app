# 星辰小测服夸克直链校验

**安全复审 PASS，已上线**。2026-12-28 09:51 UTC 仅重启 xingchen-smoke-1218-signal-1。原失败资源重新解析到 dl-c-zb.pds.quark.cn，旧规则在 fs-link 阶段拒绝该节点。历史诊断仅能确认所属域名类别。

pds.patch 将 pds.quark.cn 及其子域从通用精确匹配中排除。显式配置和自动扩展均须已信任 dl-c-zb-u.drive.quark.cn，且只接受 dl-c-zb.pds.quark.cn。要求 HTTPS、原始主机为标准 ASCII 写法、端口省略或显式 443，拒绝用户信息和 OpenList 同源。单独配置 PDS 不生效。其他来源的显式匹配规则不变。

所有直链额外按 UTF-8 解码一次路径做凭据比对，解码失败即拒绝，不改写分发地址。通过后按是否显式配置记录 configured 或 rotating。已启用夸克扩展的实例仍对来源拒绝做限频脱敏诊断。

仅用于 xingchen-smoke-1218-signal-1。已配置 dl-c-zb-u.drive.quark.cn 的实例接受 drive.quark.cn 下单层 dl- 下载节点，限定 HTTPS 默认端口。PDS 以外的其他来源保留原有匹配规则。保留外层 URL 结构检查及路径、查询参数、凭据校验。quark_direct_validated 仅记录 configured 或 rotating，不表示手机已下载成功。

2026-12-26 18:53 UTC 部署。镜像 03bc470fb88c，挂载源 direct-1220-3833/provider-direct.js。补丁前 SHA-256 为 19da3befbfeb62134c71972b0cbe04970da633e0da69983be019926036876455，补丁后为 4152a61c894f916f5603eb6a4f42ac4f94855733e38922bba2bc86cd0c257604。

2026-12-28 08:04 UTC 部署 diagnostic.patch。该版 SHA-256 为 1a420c6805730ad94c57988b7f3aba17f887e3aba56f6e66c52e99657b59da5d。每分钟最多记录一次 quark_origin_rejected，仅含符合规则的节点名或 unknown、是否非默认端口。拒绝规则保持不变。

2026-12-28 08:45 UTC 在该版之上应用 family.patch。该版 SHA-256 为 7bb25abd2e8d9d15333580eeabdbf9e31a1978fd1c6727bc2a68f5fbb71b2532。新增固定的 family 分类，用于区分 OpenList 同源、夸克、UC、其他云服务、IP、其他来源和脱敏结果。分类仅用于诊断，不能作为信任依据。星辰只向客户端分发校验通过的地址，不请求视频内容。

### PDS 部署与验收

- Nas 备份目录为 `/vol1/1000/docker/xingchen-smoke-1218/pds-20261228-094936/backup`。代码逐字节比对通过。room-drives.sqlite、room-source-credentials.sqlite 和 state.sqlite 分别在只读事务内做在线备份，按同一快照核对 SHA-256，完整性检查均为 ok。四份备份通过 sha256 清单复核。
- 仅对挂载源原子替换并重启指定容器，容器内摘要匹配下述 PDS 版本。健康检查 200，容器 healthy，重启计数 0。原资源纯元数据复验通过，受控进程仅产生 rotating 成功事件，无来源拒绝。未请求媒体内容。
- 公网 xc-smoke 管理页 200，watch 管理页从本机和 Nas 均返回 504。容器内使用两种主机名均返回 200。watch 公网访问仍待恢复。
- 回滚 PDS 前核对当前挂载源仍为下述 PDS 摘要并复核备份清单。保留权限，原子恢复备份的 provider-direct.js，仅重启指定容器，复核 family.patch 摘要与健康状态。代码回滚不恢复数据库。

### 隔离复验

- 历史叠加顺序为 provider.patch → diagnostic.patch → family.patch。部署前基线已含这三层。复验从本次备份的 provider-direct.js 开始，核对上述 family.patch 完整 SHA-256 后，只在副本上应用一次新版 pds.patch。线上现行文件已含 pds.patch。不要叠加旧版 pds.patch，也不要使用本地 .t3-runs 快照。
- 新版 pds.patch 应用后 provider-direct.js 的 SHA-256 为 98e68b7a367dea1fe0a6fe768401a85c28a78c4f81bbd656ed2cad72fb3ef1b9。运行时源码只改这一处。断网隔离套件 228 通过，0 失败，0 跳过。
- 使用同一容器的 src 和 test 副本，另对测试应用 room-detach/tests.patch 以对齐已部署的删房逻辑，将 quark-origin.test.js 复制至 test/。用同一镜像断网执行 node --test --test-concurrency=2 test/*.test.js test/sources/*.test.js，不挂载线上数据。

### 历史分类补丁回滚

回滚分类时在 NAS 项目目录 /vol1/1000/docker/xingchen-smoke-1218 核对当前文件仍为 family.patch 后摘要。验证 diag-family-20261228-0841/backup/sha256 后，仅将其中 provider-direct.js 用保留权限的临时文件原子替换挂载源。重启该信令容器，确认容器内摘要恢复、服务 healthy 和两个公网管理入口可达。短暂重连，不改配置、数据或其他容器。更早的 diag-origin-20261228-0743/backup 和 quark-origin-20261226-1849/backup 分别用于回滚最初的诊断和节点校验变更。

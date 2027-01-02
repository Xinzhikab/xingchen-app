# 星辰协作规则（极速版）

## 1. 冷启动入口（1 轮读完）
开始工作时 **并行读取** `PROJECT.md` 与 `docs/handoff/current.md`（合计 ≤ 6 KB）。
仅在需要细则、历史或特定流程时按需查阅 `docs/WORKING_ARCHITECTURE.md`、`docs/workflows/`、`docs/handoff/archive/`、`docs/decisions/` 或 `docs/releases/`，不要无故通读归档。

## 2. 产品边界
`client/` 是当前新应用的唯一开发、测试、构建与发布主线；仓库根目录旧 Flutter 应用仅作归档，未经明确要求不得修改或作为 Release 来源。
主题商店里的具体主题包（`themes/index.json` 与用户自制主题）由用户独立维护，客户端代码与单测只负责引擎、槽位、模板与打包脚本，一律使用合成数据测试，禁止写死或干预商店主题清单。

## 3. 提速硬规则
- **批量并行**：独立的文件读取、代码搜索、文档更新必须在同一回合并行发出，禁止逐个文件串行翻看。
- **分级测试**：开发调试期与多路并行工作树内**只跑定向测试 + `flutter analyze`**（防并发全量测试争抢内存 SIGTERM 143）；仅在合并收尾提交/发布前跑一次全量 `scripts/fast_check.sh`。未改依赖时禁止重复执行 `flutter pub get`。
- **一键交付与运维**：构建、验包、上传与回下载校验统一走 `scripts/release_android.sh`（支持 `--rc` 与 `--release`），`--notes-file` 仅用标准二级标题（`## ✨ 新功能` / `## 🐛 问题修复` / `## ⚡ 优化与改进`）并核验 `updates/latest.json` 的 `notes` 非空；发包后清理构建缓存仅保留最新 2 个目录；NAS 热同步 `latest-update.json` 绝不重启容器，必须重启服务前先确认无活跃观影或提前提醒。
- **防上下文膨胀与界面/网络红线**：`docs/handoff/current.md` 只记录当前活跃任务，硬上限 **100 行**（开启新任务前旧卡归档到 `docs/handoff/archive/`）；`PROJECT.md` 只保留最近 6 条里程碑；`client/lib/` 保持 **0 处 `CircularProgressIndicator`**（统一 M3E `LoadingIndicator`），Android MPV 保持 `enableAndroidSurfaceProducer: true`，Android 选非媒体文件优先 `FileType.any` + 扩展名校验；公网域名 DNS 放行 VPN TUN FakeIP（严禁字面私网 IP），外链拉取须多 IP 兜底且带 query/fragment/userInfo 禁回退第三方镜像；新关键链路须同步接入脱敏阶段诊断日志（严禁 UI 吞错留白）。

## 4. 任务分级与分工
- **L1 快修直通**（小 Bug、文案、单文件调整）：单 Agent 改完 → 定向测试 → 一键发包，不拆子会话、不写冗余方案文档。
- **L2 功能与并行重构**（跨文件改动、播放器/状态/网络逻辑）：可按零冲突模块拆分为多路独立 `worktree` 子会话并发开发（仅跑定向测试）；合并后**必须派发 1 路只读 P0/P1 发布前审查**（重点查生命周期/账号代次隔离、深浅色与横竖屏、外链凭据回退/写接口自动分片、原生声明冲突），修清后再跑全量门禁，直接消除返工发包。
- **L3 第三方控件移植**（如 Kazumi）：按 `docs/workflows/third_party_player_migration.md` 执行源码盘点与功能映射。
- 同一工作树同一时间仅允许 1 个 Agent 修改产品代码；托管 SSH（NAS）运维仅由顶层主会话执行，远程诊断一次性日志须先落容器 `/tmp`（`0600`）切片读尾并立刻删除，严禁截断丢末尾。

## 5. 分支与双轨发布门禁
- `main` 仅合入已验收正式版；日常连续迭代在当前活跃开发分支（如 `feature/source-picker`）推进，独立大型改造按需新开 `feature/*` 或 `fix/*`。
- **RC 预发布门禁（默认自动交付）**：`flutter analyze` + 全量 `flutter test` + Release APK + Manifest/ABI 校验 + GitHub Pre-release 上传 + 回下载 `cmp`。本机无 ADB 实体机验收归为外部待办，**不阻塞软件流**。
- **正式版门禁（Latest）**：除上述外，必须通过正式证书验签并记录到 `docs/releases/`；每累计 10 个正式版（`v1.1.40` / `v1.1.50` …）自动执行一次精炼自我进化复盘并按需更新本规则。
- 禁止向仓库提交临时文件、构建产物或密钥。

## 6. 安全红线
聊天、文档与日志严禁出现密码、私钥、Token、SMTP 密钥或完整会话凭据。生产服务改动须先备份、保持原 inode/属主/权限并说明影响范围；未授权禁止操作旧服 `syncwatch-server`。

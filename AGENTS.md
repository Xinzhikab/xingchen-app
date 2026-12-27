# 星辰协作规则（极速版）

## 1. 冷启动入口（1 轮读完）
开始工作时 **并行读取** `PROJECT.md` 与 `docs/handoff/current.md`（合计 ≤ 6 KB）。
仅在需要细则、历史或特定流程时按需查阅 `docs/WORKING_ARCHITECTURE.md`、`docs/workflows/`、`docs/handoff/archive/`、`docs/decisions/` 或 `docs/releases/`，不要无故通读归档。

## 2. 产品边界
`client/` 是当前新应用的唯一开发、测试、构建与发布主线。仓库根目录旧 Flutter 应用仅作归档，未经用户明确要求不得修改或作为 Release 来源。

## 3. 提速硬规则
- **批量并行**：独立的文件读取、代码搜索、文档更新必须在同一回合并行发出，禁止逐个文件串行翻看。
- **分级测试**：开发调试期用 `scripts/fast_check.sh <目标测试文件>` 快速验证（秒级反馈）；仅在提交/发布前跑一次全量 `scripts/fast_check.sh`。未改依赖时禁止重复执行 `flutter pub get`。
- **一键交付**：构建、验包、上传与回下载校验统一走 `scripts/release_android.sh`（支持 `--rc` 预发布与 `--release` 正式版），禁止拆成多轮手工命令。
- **防上下文膨胀**：`docs/handoff/current.md` 只记录当前活跃任务，硬上限 **100 行**；开启新任务前先将旧卡移入 `docs/handoff/archive/`。`PROJECT.md` 只保留最近 6 条里程碑。

## 4. 任务分级与分工
- **L1 快修直通**（小 Bug、文案、单文件调整）：单 Agent 改完 → 定向测试 → 一键发包，不拆子会话、不写冗余方案文档。
- **L2 功能与重构**（跨文件改动、播放器/状态/网络逻辑）：主 Agent 负责实现，收尾前可并行派发 **1 个只读审查子会话** 查 P0 生命周期/隔离缺陷，直接减少返工打包轮次。
- **L3 第三方控件移植**（如 Kazumi）：按 `docs/workflows/third_party_player_migration.md` 执行源码盘点与功能映射。
- 同一工作树同一时间仅允许 1 个 Agent 修改产品代码；无明确并行收益时不拆子会话。

## 5. 分支与双轨发布门禁
- `main` 仅合入已验收正式版；日常连续迭代在当前活跃开发分支（如 `feature/source-picker`）推进，独立大型改造按需新开 `feature/*` 或 `fix/*`。
- **RC 预发布门禁（默认自动交付）**：`flutter analyze` + 全量 `flutter test` + Release APK + Manifest/ABI 校验 + GitHub Pre-release 上传 + 回下载 `cmp`。本机无 ADB 实体机验收归为外部待办，**不阻塞软件流**。
- **正式版门禁（Latest）**：除上述外，必须通过正式证书验签并记录到 `docs/releases/`。
- 禁止向仓库提交临时文件、构建产物或密钥。

## 6. 安全红线
聊天、文档与日志严禁出现密码、私钥、Token、SMTP 密钥或完整会话凭据。生产服务改动须先备份并说明影响范围；未授权禁止操作旧服 `syncwatch-server`。

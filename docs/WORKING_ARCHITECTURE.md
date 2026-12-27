# 星辰 AI 极速协作架构

本架构针对 `client/` Flutter Android 高频迭代场景设计，核心目标是：**最小启动上下文、最少交互回合、最高并行度、零重复测试与最小返工率**。

## 1. 冷启动预算（Token 税最小化）

- **唯一必读入口**：新会话首轮只并行读 2 个文件：`PROJECT.md` + `docs/handoff/current.md`。
- **体量上限**：`PROJECT.md` ≤ 60 行、`docs/handoff/current.md` ≤ 100 行（合计 < 6 KB），保证每轮对话都能把上下文留给真实代码。
- **归档隔离**：历史记录统一迁入 `docs/handoff/archive/` 和 `docs/releases/`，仅在追溯特定历史决策时按需打开。

## 2. 三级任务分流（避免过度流程或漏审返工）

| 级别 | 适用场景 | 执行流 | 是否启子会话 |
| :--- | :--- | :--- | :--- |
| **L1 快修直通** | 单文件 Bug、样式/文案微调、简单配置 | 并行读代码 → 修改 → 定向测试 → 提交并一键发包 | **否**（避免派发开销） |
| **L2 标准功能/重构** | 跨文件功能、播放器/缓存/同步/状态机改动 | 并行调研 → 实现 + 定向测试 → **并行启动只读审查子会话**（查生命周期、跨房隔离、P0 崩溃）→ 修复审查项 → 全量检验 + 一键发包 | **是**（只读审查或大范围只读调研） |
| **L3 第三方控件移植** | Kazumi 等第三方播放器控件移植 | 按 [third_party_player_migration.md](workflows/third_party_player_migration.md) 执行盘点 → 映射 → 移植 → 独立对照审查 → 发包 | **是**（盘点与独立对照审查） |

> **为什么 L2 要加“只读审查”？** 实战证明，在发包前花 20 秒并行让独立审查者查一遍（如切集 surface 释放、弹幕生命周期、跨房串扰），可直接省掉 1~2 轮“构建 → 上传 → 真机崩溃 → 再构建”的返工耗时。

## 3. 回合与命令提速清单

1. **读写必批处理**：需要看多个 Dart 文件时，在同一回合全部并行 `read_file`；独立修改同一文件多处时合并为一次编辑。
2. **两段式测试（快反馈 + 终校验）**：
   - 开发期：`scripts/fast_check.sh test/player_flow_test.dart`（只跑受影响测试，并发执行，数秒反馈）。
   - 收尾期：`scripts/fast_check.sh`（一条命令串联 `flutter analyze --no-pub` + 并行全量 `flutter test --no-pub -j`）。
3. **禁止无意义 `pub get`**：脚本已内置按需检测（仅在 `pubspec.yaml` / `pubspec.lock` 变更或缺少 `.dart_tool/package_config.json` 时运行 `--offline`），手敲命令默认全部加 `--no-pub`。
4. **避免重复跑全量检查**：如果刚对当前提交跑过 `scripts/fast_check.sh` 且代码未再变动，发布时可直接传 `--skip-checks` 跳过脚本内第二遍重复测试。
5. **Gradle 热加速**：`client/android/gradle.properties` 已开启 `daemon + parallel + caching`，避免无故执行 `flutter clean` 清空构建缓存（仅在原生插件或 Gradle 异常时使用）。
6. **子会话使用边界**：
   - 适合：跨多模块只读调研、L2/L3 独立只读审查、独立长耗时验证。
   - 禁止：简单单文件修改、已有明确落点的小改动；同一工作树同一时间仅允许 1 个 Agent 写代码。

## 4. 双轨一键发布流水线（用户授权自动上传）

每批 `client/` 功能或修复完成后，负责人直接在干净的工作区运行 `scripts/release_android.sh`，无需再询问用户是否打包：

- **日常高频迭代（RC 预发布，推荐默认）**：
  ```bash
  scripts/release_android.sh --rc
  # 如当前 HEAD 刚通过 scripts/fast_check.sh，可省去重复全量测试：
  scripts/release_android.sh --rc --skip-checks
  ```
  自动完成：递增 `versionCode` 与 `rc.N` → 提交版本号 → 构建 Release APK → `aapt` 校验包名/版本/权限/ABI → 证书校验（若未配置正式签名且传 `--allow-unsigned` 则标记跳过）→ 推送分支 → 创建 GitHub Pre-release（不覆盖正式版 Latest）→ 回下载 `cmp` 逐字节校验 → **自动打印标准交接摘要**。

- **稳定节点发布（正式版 Latest）**：
  ```bash
  scripts/release_android.sh --release
  ```
  自动递增 `patch` 与 `versionCode`，强制校验正式发布证书签名，发布为 GitHub `Latest` 并回下载校验。

- GitHub Actions 仍直接无参调用 `scripts/upload_client_apk.sh`（完全兼容正式版路径）。

## 5. 任务卡生命周期与状态

- 状态仅允许：`待开始` / `进行中` / `阻塞` / `待验收` / `已完成`。
- 交付后只需更新 2 处：`docs/handoff/current.md`（直接粘贴脚本输出的证据块）与 `PROJECT.md` 顶部当前版本/近期里程碑；正式版额外写一份 `docs/releases/vX.Y.Z-YYYYMMDD.md`。
- 开启新任务时，先把旧任务卡内容移入 `docs/handoff/archive/`，再用 `docs/handoff/_template.md` 覆写 `docs/handoff/current.md`。

## 6. 沟通与边界

- 已确认的事实（如 `client/` 为主线、本机无 ADB 设备、改完直接发包）不再重复询问。
- 进度汇报精简为三行：**已完成 / 证据与下载链接 / 下一步或风险**。
- 密码、私钥、Token 与验证码仅在用户可见终端输入，不落盘日志或聊天。

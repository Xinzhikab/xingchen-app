# 当前任务卡：Kazumi 弹幕控件移植（v1.0.47-rc.15）

- **状态**：`待验收`
- **负责人**：Codex（当前待真机验收；接手新任务时先将本卡归档至 `docs/handoff/archive/`）
- **分支**：`feature/source-picker`（基线提交 `70346fe`）
- **历史归档**：RC2 ~ rc.15 完整记录见 [archive/2026-12-rc2-to-rc15.md](archive/2026-12-rc2-to-rc15.md)

## 目标与范围
- **目标**：按 [第三方播放器控件移植工作流](../workflows/third_party_player_migration.md) 和 [Kazumi 弹幕清单](../workflows/kazumi_danmaku_source_inventory.md)，完成全屏弹幕输入、发送目标选择与动态弹幕设置移植。
- **范围**：`client/` 播放器弹幕输入、目标选择、设置面板、`DanmakuOption` 监听与切房/销毁释放。
- **不在范围**：远程弹幕时间校准、屏蔽规则、中日文转换、Kazumi 远程弹幕源搜索、服务端协议重构与旧服 `syncwatch-server`。

## 交付与验收证据
- **版本**：`1.0.47-rc.15`（`versionCode 70`，`client/pubspec.yaml` 为 `1.0.47+70`）
- **关键提交**：`397776e`（弹幕控件与 destination 映射）、`52e5314`（版本号）、`70346fe`（发布核验记录）
- **检查与测试**：`flutter analyze --no-pub` 无错误；专项 15 项通过；全量 113 通过、3 跳过
- **产物校验**：`top.syncwe.xingchen` / `versionCode 70` / `INTERNET` / 三 ABI 已核对；SHA-256 `0ace845b5ed807fa1202636e56a1636cf5509e6282860bd9bc9895e0cfedb07d`；GitHub 回下载 `cmp` 一致
- **下载地址**：[v1.0.47-rc.15](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.15)

## 已知差异与风险
- 发送目标已写入 `destination` 字段，但服务端目前统一走房间 `danmaku` 事件（属协议适配，非远程弹幕源）。
- 未支持项（时间校准/屏蔽规则/中日文转换/弹幕源搜索）均未在界面伪装入口。
- 本机无 ADB 设备，真机登录、4K 播放、切集白雾与多人弹幕联播属外部验收。

## 下一步
1. 用户在实体 Android 设备安装 `v1.0.47-rc.15` 核验全屏弹幕输入、发送目标、动态设置与切集稳定性。
2. 如开启下一项开发或修复，先将本卡精简移入 `docs/handoff/archive/`，再在干净模板上更新本卡（严禁无限追加，单卡保持 ≤ 100 行）。

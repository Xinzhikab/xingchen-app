# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本**：`1.0.47+70`（最新预发布：[v1.0.47-rc.15](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.15)；最新正式版：`v1.0.46+54`）
- **开发分支**：`feature/source-picker`（主线稳定分支：`main`）
- **当前任务**：[Kazumi 弹幕控件移植（v1.0.47-rc.15 待真机验收）](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）
- [x] `v1.0.47-rc.15` 按 Kazumi 来源清单接入弹幕输入、发送目标、动态设置与 `destination` 字段，已回下载校验。
- [x] `v1.0.47-rc.14` 修复海报磁盘缓存容量、原图回退、元数据调度锁死与失败重试。
- [x] `v1.0.47-rc.12~13` 修复 MPV surface 切集白雾竞态，补齐全屏弹幕输入与设置入口。
- [x] `v1.0.47-rc.9~11` 接入 Kazumi canvas 弹幕与手势 HUD，修复重挂载崩溃、80 条卡死与跨房串扰。
- [x] `v1.0.47-rc.4~7` 移除旧播放页并接入 Kazumi 播放界面，恢复 Android 网盘 MPV 优先播放与慢缓冲保护。
- [x] `v1.0.46` 正式版发布并回下载校验；`v1.0.47-rc.1~3` 接入 Kazumi 详情页并修复豆瓣图片请求。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- [ ] **生产服务地址与健康检查**：客户端当前仍指向小测入口 `https://xc-smoke.xzkb0703.xyz`。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

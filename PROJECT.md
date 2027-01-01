# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.48 (+164)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.48)，[发版记录](docs/releases/v1.1.48-20270101.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.48/xingchen-v1.1.48-arm64-v8a.apk)，58,614,762 字节。标签 `client-release-20270101-v1.1.48`，SHA-256 `7d70749f94cedc8b30d4ac5004ee42abeb9ae4355147e161e94cd3167be128d1`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [待主会话热同步 v1.1.48 NAS 更新源与实体机回归](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）

- [x] `v1.1.48 (+164)` 正式发布。播放与规则导入兼容 VPN FakeIP DNS，保留字面量与真实私网拦截；完善中文脱敏错误摘要与 network 环境标记。
- [x] `v1.1.47 (+163)` 正式发布。修复 API 无分隔符电影直链选集失败，放行 Android WebView 自动播放并扩展媒体嗅探，补齐最近六阶段脱敏诊断与有界取消清理。
- [x] `v1.1.46 (+162)` 正式发布。验证码/HTTP 403 手动网页验证、采集结果直显与单源重试；网络片源播放页全线路选集、连续切集/换线同步，补齐代次清理、取消防重入与早于 ACK 的确认记录。
- [x] `v1.1.45 (+161)` 正式发布。片库全分类打通房间共享网络片源分组，逐源实时搜片、取消隔离、选集联播；修复三平台 WebView 创建竞态，补齐 Android 原生嗅探与媒体直链直通、分阶段脱敏诊断。
- [x] `v1.1.44 (+160)` 正式发布。根治 Kazumi 冷启动存储与网络初始化顺序问题，补齐 WebView 特性探测、即时解析与失败清理；搜片命中置顶、分类中文错误与脱敏诊断上线。
- [x] `v1.1.43 (+159)` 正式发布。上线房间共享网络片源分组与 Kazumi 导入/搜片/选集联播，修复仓库传输和播放直链公网校验、重连房间绑定及代次隔离，补齐解析取消和成员菜单权限。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- 官方信令主入口为 `https://watch.xin0703.xyz`，备用为 `https://watch.xzkb0703.xyz`。两处 HTTPS 根路径均返回 HTTP 200。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

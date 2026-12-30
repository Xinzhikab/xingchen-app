# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.30 (+146)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)，[发版记录](docs/releases/v1.1.30-20261230.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.30/xingchen-v1.1.30-arm64-v8a.apk)，56,367,474 字节。标签 `client-release-20261230-v1.1.30`，SHA-256 `1ab8c21a865405f70160f5ec8ddf5a853dadca9c06bfb04009bba9df4546dc54`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [vivo 横屏菜单与双机连播验收](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）
- [x] `v1.1.30 (+146)` 正式发布。恢复 Android 房间自动连播，支持片库跨季及 B 站多 P、合集。统一播放器玻璃菜单，去除全屏标题中重复的分集名。
- [x] `v1.1.29 (+145)` 正式发布。设置页显示后台保活状态并引导调整电池优化，通知栏支持暂停服务，旧通知不会影响新账号。
- [x] `v1.1.28 (+144)` 正式发布。全屏弹幕设置使用右侧栏，多季和 B 站合集选集使用可滚动 Tab，官方信令迁移至阿里云杭州并保留香港备用。
- [x] `v1.1.27 (+143)` 正式发布。加固 B 站 412 请求，播放器支持多 P 和合集联播，更新 B 站选片与画质页。
- [x] `v1.1.26 (+142)` 正式发布。片库首帧恢复观影进度，直播横幅按平台显示，抖音接入匿名访客会话，修复 B 站 DASH 起播和跨 CDN 播放请求头。
- [x] `v1.1.25 (+141)` 正式发布。首页显示一起看封面并直达直播广场，片源页管理本机 B 站账号，接入三平台直播弹幕，精简诊断日志与上传内容。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- 官方信令主入口为 `https://watch.xin0703.xyz`，备用为 `https://watch.xzkb0703.xyz`。两处 HTTPS 根路径均返回 HTTP 200。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

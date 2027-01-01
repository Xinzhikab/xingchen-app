# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.44 (+160)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.44)，[发版记录](docs/releases/v1.1.44-20270101.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.44/xingchen-v1.1.44-arm64-v8a.apk)，58,286,978 字节。标签 `client-release-20270101-v1.1.44`，SHA-256 `d0f0db4f5417aa57a6f3f7fb0bba1da7ebe141c90e2c2a8b70d0ac719adec3f9`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [v1.1.44 更新源 NAS 热同步与实体机回归](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）

- [x] `v1.1.44 (+160)` 正式发布。根治 Kazumi 冷启动存储与网络初始化顺序问题，补齐 WebView 特性探测、即时解析与失败清理；搜片命中置顶、分类中文错误与脱敏诊断上线。
- [x] `v1.1.43 (+159)` 正式发布。上线房间共享网络片源分组与 Kazumi 导入/搜片/选集联播，修复仓库传输和播放直链公网校验、重连房间绑定及代次隔离，补齐解析取消和成员菜单权限。
- [x] `v1.1.42 (+158)` 正式发布。竖屏系统栏与选集工具栏透明，横竖屏/全屏/PiP 保留播放器、面板与聊天草稿；修复滚动工具栏透底和双面板选集 key 冲突。
- [x] `v1.1.41 (+157)` 正式发布。修复首页房间标题栏背景遮挡主题壁纸，统一主题卡片操作按钮的尺寸、状态和行高。
- [x] `v1.1.40 (+156)` 正式发布。加入分房间代次的软解记忆、选源静默预热与 90 秒直链缓存、MPV 首块预拉与尾部续读，支持粘贴四平台直播分享链接直达画质选择。
- [x] `v1.1.39 (+155)` 正式发布。修复 Android MPV Impeller 黑屏与键盘背景上移，上线每日签到/星尘装扮中心与同房好友互见、31 槽位主题（含 `player_bg` 与首页 4 卡）、全平台直播关注与 B 站收藏 URL、观影历史 B 站封面及相册分类分享。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- 官方信令主入口为 `https://watch.xin0703.xyz`，备用为 `https://watch.xzkb0703.xyz`。两处 HTTPS 根路径均返回 HTTP 200。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

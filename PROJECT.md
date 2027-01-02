# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.57 (+173)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270102-v1.1.57)，[发版记录](docs/releases/v1.1.57-20270102.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270102-v1.1.57/xingchen-v1.1.57-arm64-v8a.apk)，58,877,518 字节。标签 `client-release-20270102-v1.1.57`，SHA-256 `4912a613159e58115d301fdf0b9389cfc57427c05a25e79c9dc791bf915a67c6`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [v1.1.57 已热同步主备 NAS 更新源，继续推进 v1.1.58 115 网盘接入](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）

- [x] `v1.1.57 (+173)` 正式发布。新增抖音片源（口令/链接/搜索解析、同房一起看、收藏夹、网页登录与解析兜底）与双端本机加密 Cookie 槽；直播广场抖音分区同步复用本机 Cookie；Android 与 iOS 正式发版均已接入官方弹弹play 弹幕凭据。
- [x] `v1.1.56 (+172)` 正式发布。接入双核（Media3 + MPV）统一字幕功能：内封字幕轨检测与切换、本地 SRT/ASS/SSA/VTT 外挂零中断渲染、±0.5s 时间微调、样式持久化、O(N) 线性后台解析与竖屏/横屏字幕面板。
- [x] `v1.1.55 (+171)` 正式发布。修复片库/全站键盘顶起主题背景，视频初始加载层接入主题加载动图；优化 120fps 液态玻璃、底栏与页面转场。
- [x] `v1.1.54 (+170)` 正式发布。修复房间视频首帧前透明穿透：Media3 原生黑幕与 Flutter 黑底双层保护；首帧后缓冲保帧，覆盖切面/挂起/回退与纯音频，新增 5 项离线 Widget 回归。
- [x] `v1.1.53 (+169)` 正式发布。升级全站物理弹簧与玻璃动效、统一 15 个二级页样式；主题扩展至 35 槽位，新增加载动图/聊天背景/空状态/启动页，补齐 GIF 完整块与帧边界校验及启动遮罩路由感知。
- [x] `v1.1.52 (+168)` 正式发布。修复 Hi10P 等影片 Media3 4001–4003 失败后未切 MPV 软解；补齐 DRM/非媒体排除、格式能力分类与脱敏轨道诊断，保留单次回退及软解记忆隔离。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- 官方信令主入口为 `https://watch.xin0703.xyz`，备用为 `https://watch.xzkb0703.xyz`。两处 HTTPS 根路径均返回 HTTP 200。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

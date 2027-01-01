# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.55 (+171)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.55)，[发版记录](docs/releases/v1.1.55-20270101.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.55/xingchen-v1.1.55-arm64-v8a.apk)，58,680,526 字节。标签 `client-release-20270101-v1.1.55`，SHA-256 `47748e0ca5c3238d8ab345cbe18504404a2788668d470c850bbcf99f7c723e3d`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [v1.1.54 已热同步；待顶层热同步 v1.1.55 NAS 更新源与实体机回归](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）

- [x] `v1.1.55 (+171)` 正式发布。修复片库/全站键盘顶起主题背景，视频初始加载层接入主题加载动图；优化 120fps 液态玻璃、底栏与页面转场。
- [x] `v1.1.54 (+170)` 正式发布。修复房间视频首帧前透明穿透：Media3 原生黑幕与 Flutter 黑底双层保护；首帧后缓冲保帧，覆盖切面/挂起/回退与纯音频，新增 5 项离线 Widget 回归。
- [x] `v1.1.53 (+169)` 正式发布。升级全站物理弹簧与玻璃动效、统一 15 个二级页样式；主题扩展至 35 槽位，新增加载动图/聊天背景/空状态/启动页，补齐 GIF 完整块与帧边界校验及启动遮罩路由感知。
- [x] `v1.1.52 (+168)` 正式发布。修复 Hi10P 等影片 Media3 4001–4003 失败后未切 MPV 软解；补齐 DRM/非媒体排除、格式能力分类与脱敏轨道诊断，保留单次回退及软解记忆隔离。
- [x] `v1.1.51 (+167)` 正式发布。修复 HTTPS 规则导入连接工厂遗漏 TLS 升级导致 HTTP 400，使用原域名 SNI/证书校验；调整安全镜像顺序并支持镜像 HTTP 故障切换，补齐连接竞态离线回归与原站真实 TLS 验证。
- [x] `v1.1.50 (+166)` 正式发布。修复网络规则导入、多 IP 与安全镜像回退、GitHub 链接及第三方目录兼容；补齐房间分片、脱敏诊断、Android 文件选择与导入抽屉反馈，修清镜像凭据隔离和权限恢复边界。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- 官方信令主入口为 `https://watch.xin0703.xyz`，备用为 `https://watch.xzkb0703.xyz`。两处 HTTPS 根路径均返回 HTTP 200。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

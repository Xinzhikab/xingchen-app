# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.19-rc.9 (+134)`（[GitHub Pre-release](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.19-rc.9)，最新正式版仍为 `v1.1.19+125`）
- **ARM64 产物** [下载 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.19-rc.9/xingchen-v1.1.19-rc.9-arm64-v8a.apk)，55,037,778 字节。标签 `client-release-20261229-v1.1.19-rc.9`，SHA-256 `d5732effb6a5a11e59b75a4c03f5d8715d511c817bfab7953da65abb3a856844`。
- **开发分支**：`feature/source-picker`（主线稳定分支：`main`）
- **当前任务** [Android Media3 解码器兼容修复](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）
- [x] `v1.1.19-rc.9` 修复 Media3 视频解码器选择和 4004/4005 轨道诊断，ARM64 预发布已验签并回下载校验。
- [x] `v1.1.19-rc.8` 合流 Media3 四路分段预读、ghn-ui 液态玻璃和房间后台保活与快速重连，ARM64 预发布已验签并回下载校验。
- [x] `v1.1.19-rc.7` 避免房间进度自然推进打断 Media3 首次缓冲，补齐 5、12、20 秒脱敏诊断，ARM64 预发布已验签并回下载校验。
- [x] `v1.1.19-rc.6` Android 房间视频改用 SurfaceView，FLAC 优先使用 FFmpeg，修复起播同步、缓冲停滞和片尾误回跳，补充脱敏诊断。
- [x] `v1.1.19-rc.5` Android 房间播放切换到原生 Media3 ExoPlayer，修复慢速纠偏、视图重绑、中断恢复及片尾同步，ARM64 正式签名预发布已回下载校验。
- [x] `v1.1.19-rc.4` Android 外部直链统一使用 WebView，对齐 SyncWatch 配置，补齐取消、终态错误和暂停意图护栏。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- [ ] **生产服务地址与健康检查**：客户端当前仍指向小测入口 `https://xc-smoke.xzkb0703.xyz`。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

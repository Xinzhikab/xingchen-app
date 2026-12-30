# 星辰项目总览

## 项目与边界
星辰是 Flutter Android 观影房间客户端（房间首页、登录注册、片库/片源、播放器、房间同步与网络诊断）。
- **唯一主线**：`client/` 是新应用的唯一开发、测试、构建和发布来源。
- **根目录归档**：仓库根目录旧 Flutter 应用仅作历史归档，禁止作为新功能或 Release 来源。

## 现行基线
- **应用标识**：星辰 / `top.syncwe.xingchen`
- **当前版本** `v1.1.23 (+139)`（[GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)，[发版记录](docs/releases/v1.1.23-20261230.md)）
- **ARM64 产物** [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.23/xingchen-v1.1.23-arm64-v8a.apk)，56,171,278 字节。标签 `client-release-20261230-v1.1.23`，SHA-256 `b99a452c86e25f4073cd4ad57164c5b1fa4d1f27e99c7ab32062873586656ced`。
- **开发分支** `feature/source-picker`，稳定分支 `main`。
- **下一步** [vivo 实机升级与波次 2 多人回归](docs/handoff/current.md)

## 快捷索引
- 极速协作架构：[docs/WORKING_ARCHITECTURE.md](docs/WORKING_ARCHITECTURE.md)
- 第三方控件移植规范：[docs/workflows/third_party_player_migration.md](docs/workflows/third_party_player_migration.md)
- 一键检查与发布脚本：[scripts/fast_check.sh](scripts/fast_check.sh) / [scripts/release_android.sh](scripts/release_android.sh)
- 客户端核心入口：`client/lib/main.dart`、`client/lib/auth_service.dart`、`client/android/app/build.gradle.kts`
- 历史发布索引：[docs/releases/README.md](docs/releases/README.md)（完整历史记录不再堆积在本页）
- 决策与交接归档：[docs/decisions/README.md](docs/decisions/README.md) / [docs/handoff/archive/](docs/handoff/archive/)

## 近期里程碑（只保留最近 6 条，更早见 Release 与归档）
- [x] `v1.1.23 (+139)` 正式发布。加入四平台直播广场与 B站视频一起看，视频弹幕随片源切换。正式签名、回下载和[更新清单](updates/latest.json)校验通过。
- [x] `v1.1.22 (+138)` 正式发布。统一「我的」页星海风格，接入观影历史和 Media3 观影相册。正式包验签、回下载和[更新清单](updates/latest.json)核对通过。
- [x] `v1.1.21 (+137)` 正式发布。修正 Media3 快进偏移与房间跳转同步，加入应用内更新检查和 Android 系统安装校验。正式包验签、回下载和[更新清单](updates/latest.json)核对通过。
- [x] `v1.1.20 (+136)` 正式发版。Android 原生 Media3、四连接分段预读、起播软同步、前台房间保活、液态玻璃界面和「我的」页合流，ARM64 已通过正式证书验签并回下载校验。
- [x] `v1.1.19-rc.10` 重塑液态玻璃底栏、设置、片源与播放器控件，适配窄屏和高对比度，ARM64 预发布已验签并回下载校验。
- [x] `v1.1.19-rc.9` 修复 Media3 视频解码器选择和 4004/4005 轨道诊断，ARM64 预发布已验签并回下载校验。

## 当前风险与外部待办
- [ ] **实体机回归测试**（外部验收，不阻塞软件开发与 RC 自动发包）：登录、4K 播放、连续切集、断网重连与多人联播。
- [ ] **生产服务地址与健康检查**：客户端当前仍指向小测入口 `https://xc-smoke.xzkb0703.xyz`。
- 正式签名 keystore 保存在仓库外（本机与 GitHub Secrets 已配置），务必保持离线备份。
- 旧服 `syncwatch-server` 不在本项目整改范围内，未授权不得操作。

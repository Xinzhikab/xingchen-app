<div align="center">

<img src="docs/assets/logo.png" width="112" height="112" alt="星辰 Logo" style="border-radius: 24px;" />

# ✨ 星辰 (XingChen)

**情侣与好友异地同步观影客户端 · Android & iOS**

[![Latest Release](https://img.shields.io/github/v/release/Xinzhikab/xingchen-app?style=flat-square&color=6366f1&label=Latest%20Release)](https://github.com/Xinzhikab/xingchen-app/releases/latest)
[![iOS Build](https://img.shields.io/github/actions/workflow/status/Xinzhikab/xingchen-app/ios-release.yml?style=flat-square&label=iOS%20Unsigned%20IPA)](https://github.com/Xinzhikab/xingchen-app/actions/workflows/ios-release.yml)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-ARM64-3DDC84?style=flat-square&logo=android&logoColor=white)](https://github.com/Xinzhikab/xingchen-app/releases/latest)
[![iOS](https://img.shields.io/badge/iOS-15.0%2B%20IPA-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/Xinzhikab/xingchen-app/releases/latest)

[核心特性](#-核心特性) · [界面预览](#-界面预览) · [下载安装](#-下载与安装) · [本地构建](#-本地开发与构建) · [仓库结构](#-仓库结构)

</div>

---

## ✨ 核心特性

| 模块 | 说明 |
| --- | --- |
| 🎬 **多人同步放映室** | 播放、暂停、进度拖动、倍速与选集实时同步；支持横屏切集保持全屏、房主一键生成邀请口令与全房同步「片尾自动下一集」 |
| 🎥 **双核原生播放器** | Android 默认采用原生 **Media3 (ExoPlayer)** 硬件解码播放，遇到 VC-1 等不支持编码自动无缝回退 **MPV** 软解；支持画中画（PiP）、手势调亮度/音量/进度、多比例与实时播放详情诊断 |
| 📚 **智能片库与多片源** | 支持**夸克网盘直链播放**、**B 站视频一起看**（支持多 P / 合集与个人扫码登录）及**主流平台直播**；自动归类季/集并集成豆瓣多季元数据与本地海报缓存 |
| 💬 **实时弹幕与聊天室** | 视频弹幕与房间聊天弹幕独立双轨渲染；支持 B 站原生弹幕、直播实时弹幕、手动弹幕源切换、屏蔽词、时间校准与外观自定义 |
| 🎨 **深浅色自适应界面** | 现代 Material 3 Expressive 底部抽屉与玻璃浮动导航设计，全面适配深色/浅色主题；支持自定义头像云端同步、观影历史、观影相册与应用内跨版本直达更新 |

---

## 📱 界面预览

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="docs/screenshots/01-library-dark.jpg" width="180" alt="片库 · 深色模式" /></td>
      <td align="center"><img src="docs/screenshots/02-detail.jpg" width="180" alt="影片详情与豆瓣评分" /></td>
      <td align="center"><img src="docs/screenshots/03-player-danmaku.jpg" width="180" alt="播放页与实时弹幕" /></td>
      <td align="center"><img src="docs/screenshots/04-danmaku-settings.jpg" width="180" alt="竖屏弹幕设置抽屉" /></td>
      <td align="center"><img src="docs/screenshots/05-library-light.jpg" width="180" alt="片库 · 浅色模式" /></td>
    </tr>
    <tr>
      <td align="center"><b>片库 · 深色模式</b></td>
      <td align="center"><b>详情 · 豆瓣元数据</b></td>
      <td align="center"><b>播放 · 弹幕与选集</b></td>
      <td align="center"><b>竖屏 · M3E 底部抽屉</b></td>
      <td align="center"><b>片库 · 浅色模式</b></td>
    </tr>
  </table>
</div>

---

## 📥 下载与安装

前往 [**GitHub Releases（Latest）**](https://github.com/Xinzhikab/xingchen-app/releases/latest) 下载对应平台安装包：

- **Android（`xingchen-vX.Y.Z-arm64-v8a.apk`）**：
  - 面向主流 `arm64-v8a` 安卓设备，正式签名发行，后续版本可**直接覆盖安装**（支持应用内一键检查与跨版本直达更新）。
- **iOS（`xingchen-vX.Y.Z-ios-unsigned.ipa`）**：
  - 支持 **iOS 15.0 及以上**，由 GitHub Actions `macos-latest` 自动构建并随正式版同步挂载。
  - 为**无签 IPA**，下载后需使用自签工具（如 AltStore / SideStore / TrollStore / 爱思等）签名或安装。

> 每个正式版均附带完整分类更新日志与 `SHA-256` 校验和，便于安装前核验文件完整性。

---

## 🛠️ 本地开发与构建

当前活跃的新客户端位于仓库的 [`client/`](client/) 目录：

```bash
# 1. 进入新客户端目录安装依赖
cd client
flutter pub get

# 2. 快速静态分析与单元测试（仓库根目录）
cd ..
scripts/fast_check.sh

# 3. 构建 Android ARM64 Release APK
cd client
flutter build apk --release --split-per-abi --target-platform android-arm64
```

iOS 无签 IPA 构建由 [`.github/workflows/ios-release.yml`](.github/workflows/ios-release.yml) 在每次正式发布标签推送时自动触发并挂载到对应的 GitHub Release。

---

## 📂 仓库结构

- [`client/`](client/)：星辰客户端唯一活跃开发、测试与发布主线（Flutter + Android Media3 Kotlin 原生桥接 + iOS SwiftPM 工程）
- [`scripts/`](scripts/)：一键检查（`fast_check.sh`）、正式/RC 打包验签上传（`release_android.sh`）与更新清单生成脚本
- [`updates/`](updates/)：应用内更新检查清单（`latest.json`）
- [`docs/`](docs/)：架构说明、发版记录（`docs/releases/`）与截图资源

---

## 📄 开源许可与致谢

- 播放器部分 UI 组件与弹幕设置面板参考并遵循 [Kazumi](client/lib/kazumi/LICENSE) 开源许可协议。
- 仅用于个人与亲友间的同步观影学习与技术交流，请遵守相关平台服务条款与版权法规。

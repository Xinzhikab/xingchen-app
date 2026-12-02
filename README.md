<div align="center">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" height="96" alt="星辰 Logo" />

# ✨ 星辰 (XingChen)

**情侣 / 好友异地同步观影 Android 客户端**

[![Latest Release](https://img.shields.io/github/v/release/Xinzhikab/xingchen-app?style=flat-square&color=6366f1&label=Release)](https://github.com/Xinzhikab/xingchen-app/releases/latest)
[![Build Status](https://img.shields.io/github/actions/workflow/status/Xinzhikab/xingchen-app/release.yml?style=flat-square&label=APK%20Build)](https://github.com/Xinzhikab/xingchen-app/actions/workflows/release.yml)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.2-02569B?style=flat-square&logo=flutter)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-arm64--v8a-3DDC84?style=flat-square&logo=android&logoColor=white)](https://github.com/Xinzhikab/xingchen-app/releases)

[功能亮点](#-功能亮点) · [界面预览](#-界面预览) · [下载安装](#-下载与安装) · [构建教程](#️-客户端构建教程) · [云端发版](#-github-actions-自动发版) · [服务器搭建](#️-服务器搭建教程) · [常见问题](#-常见问题)

</div>

---

## ✨ 功能亮点

| 模块 | 说明 |
|---|---|
| 🎬 **实时同步观影** | 播放、暂停、拖拽进度、倍速、切集毫秒级同步，支持房间权限控制与断点续播 |
| 📦 **多片源片库** | 支持**夸克网盘**（服务端解析直链）、**红果短剧**（本地解密播放）与 NAS 本地片源，自动归类季/集 |
| 🎥 **高性能播放器** | 基于 `media_kit`（MPV 内核），支持画中画（PiP）、手势调亮度/音量/进度、多缩放比例与外挂字幕 |
| 💬 **实时互动** | 内置弹幕、房间文字聊天、WebRTC 语音/视频连麦、动态表情与一键截图存相册 |
| 🎨 **个性化界面** | 多套主题配色、伴侣在线状态卡、一起看统计与完整观影历史记录 |

---

## 📱 界面预览

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="docs/screenshots/01-home.png" width="210" alt="首页 · 一起看" /></td>
      <td align="center"><img src="docs/screenshots/02-library.png" width="210" alt="片库管理" /></td>
      <td align="center"><img src="docs/screenshots/03-source.png" width="210" alt="多片源入口" /></td>
      <td align="center"><img src="docs/screenshots/04-player.png" width="210" alt="同步播放与互动" /></td>
    </tr>
    <tr>
      <td align="center"><b>一起看 · 首页</b></td>
      <td align="center"><b>片库 · 剧集海报墙</b></td>
      <td align="center"><b>片源 · 直播 / 短剧 / 夸克</b></td>
      <td align="center"><b>播放页 · 弹幕与语音连麦</b></td>
    </tr>
  </table>
</div>

---

## 📥 下载与安装

1. 前往 [**Releases 页面**](https://github.com/Xinzhikab/xingchen-app/releases/latest) 下载最新的 `XingChen-vX.Y.Z-arm64.apk`（适用于主流 `arm64-v8a` 安卓手机）。
2. 所有正式版均由 GitHub Actions 使用**固定签名**构建，后续升级直接**覆盖安装**即可，无需卸载旧版（保留本地登录与设置数据）。

---

## 🛠️ 客户端构建教程

### 1. 环境要求

| 工具 | 推荐版本 | 说明 |
|---|---|---|
| **Flutter** | `3.47.2`（`stable`） | Dart SDK `^3.13.0` |
| **JDK** | `21`（Temurin / OpenJDK） | 匹配 Gradle `9.1.0` + AGP `9.0.1` |
| **Android SDK** | `compileSdk 36` | 已在 `android/build.gradle.kts` 自动统一子模块版本 |

### 2. 克隆源码并获取依赖

```bash
git clone https://github.com/Xinzhikab/xingchen-app.git
cd xingchen-app
```

国内网络建议先配置 Flutter 镜像再拉取依赖：

<details>
<summary><b>Windows (PowerShell)</b></summary>

```powershell
$env:FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
$env:PUB_HOSTED_URL="https://pub.flutter-io.cn"
flutter pub get
```

</details>

<details>
<summary><b>macOS / Linux (Bash / Zsh)</b></summary>

```bash
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
export PUB_HOSTED_URL=https://pub.flutter-io.cn
flutter pub get
```

</details>

### 3. 本地编译 APK

```bash
# 静态检查（可选）
flutter analyze

# 构建 Debug 测试包
flutter build apk --debug

# 构建 arm64-v8a Release 正式包（体积更小，推荐）
flutter build apk --release --split-per-abi
```

产物路径：`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`。

> **提示**：未配置 `android/key.properties` 时，Release 构建会自动回退为 debug 签名，方便本地直接测试编译。

### 4. 配置本地正式签名（可选）

1. 在**项目目录外**生成签名证书（妥善备份，切勿提交到 Git）：

   ```bash
   keytool -genkeypair -v -keystore release.jks -storetype JKS \
     -keyalg RSA -keysize 2048 -validity 10000 -alias xingchen
   ```

2. 将 `release.jks` 放到 `android/app/release.jks`，并新建 `android/key.properties`（已在 `.gitignore` 中排除）：

   ```properties
   storePassword=你的keystore密码
   keyPassword=你的key密码
   keyAlias=xingchen
   storeFile=release.jks
   ```

---

## 🚀 GitHub Actions 自动发版

本项目已内置 [`.github/workflows/release.yml`](.github/workflows/release.yml)，支持**本地只推源码、云端固定签名打包并自动生成中文 Release**。

### 1. Fork 后配置 Secrets

进入仓库 **Settings → Secrets and variables → Actions → New repository secret**，添加两项：

| Secret 名称 | 内容说明 |
|---|---|
| `KEYSTORE_BASE64` | `release.jks` 的单行 Base64 字符串 |
| `KEY_PROPERTIES` | 与上方 `android/key.properties` 一致的 4 行配置内容 |

生成单行 Base64（PowerShell 直接写入剪贴板，不在终端回显）：

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('D:\path\to\release.jks')) | Set-Clipboard
```

### 2. 触发发版

修改 `pubspec.yaml` 中的 `version:`，提交源码后推送 `v*` 标签即可：

```bash
git push origin main
git tag v3.6.10
git push origin v3.6.10
```

也可以在仓库 **Actions → Build & Publish Android APK Release → Run workflow** 中手动触发构建。

---

## 🖥️ 服务器搭建教程

星辰客户端配套 **SyncWatch 服务端**使用（默认监听 `20311` 端口，Node.js ≥ 22，推荐 Node 24）。

### 方案一：Docker Compose 部署（🌟 推荐，适配 Linux / 飞牛 NAS / 群晖）

> 内置国内 apt / npm 镜像，自动安装系统 `ffmpeg` 并软链到 `node_modules`，绕开 `ffmpeg-static` 访问 GitHub 超时的问题。

#### 1. 准备目录结构

```text
/opt/syncwatch/
├─ app/                  # 解压 SyncWatch 独立服务端包（根目录需含 package.json 与 server-standalone.js）
├─ data/                 # 空目录：持久化数据库、账号、聊天记录与房主密钥
└─ docker-compose.yml    # 下方配置
```

#### 2. 创建 `docker-compose.yml`

```yaml
services:
  syncwatch:
    image: node:24-bookworm-slim
    container_name: syncwatch-server
    restart: unless-stopped
    stop_grace_period: 90s
    working_dir: /app
    ports:
      - "20311:20311"
    environment:
      PORT: "20311"
      NODE_ENV: production
      TZ: Asia/Shanghai
      SYNCWATCH_DATA_DIR: /data
      npm_config_registry: https://registry.npmmirror.com
      npm_config_audit: "false"
      npm_config_fund: "false"
      npm_config_fetch_timeout: "600000"
      # 可选：自动扫描挂载的本地媒体目录（多目录用英文逗号分隔）
      # SYNCWATCH_IMPORT_DIRS: /media/movies,/media/anime
    volumes:
      - ./app:/app
      - ./data:/data
      # 可选：只读挂载 NAS 本地片源目录
      # - /path/to/your/media:/media/movies:ro
    command:
      - /bin/sh
      - -c
      - |
        set -e
        command -v ffmpeg >/dev/null 2>&1 || {
          sed -i 's|deb.debian.org|mirrors.aliyun.com|g' /etc/apt/sources.list.d/debian.sources 2>/dev/null || true
          apt-get update -qq
          apt-get install -y -qq ffmpeg ca-certificates
        }
        cd /app
        if [ ! -d node_modules ]; then
          npm ci --omit=dev --ignore-scripts --no-audit --no-fund
        fi
        mkdir -p node_modules/ffmpeg-static node_modules/ffprobe-static/bin/linux/x64
        ln -sf /usr/bin/ffmpeg  node_modules/ffmpeg-static/ffmpeg
        ln -sf /usr/bin/ffprobe node_modules/ffprobe-static/bin/linux/x64/ffprobe
        mkdir -p /data
        exec node server-standalone.js
```

#### 3. 启动与查看日志

```bash
cd /opt/syncwatch
docker compose up -d
docker compose logs -f
```

首次启动会自动安装 `ffmpeg` 与依赖（约 3–5 分钟），后续重启仅需数秒。看到以下输出即部署成功：

```text
访问地址：
- http://<你的服务器IP>:20311
服务器房主入口（请勿公开）：
- http://127.0.0.1:20311/#host=<你的房主Token>
```

---

### 方案二：Node.js 直接部署（systemd 托管）

适合已有 Node.js 22/24 环境的 Linux 服务器：

```bash
# 1. 安装 ffmpeg（Debian / Ubuntu）
sudo apt-get update && sudo apt-get install -y ffmpeg

# 2. 解压服务端到 /opt/syncwatch/app 并安装依赖
cd /opt/syncwatch/app
npm config set registry https://registry.npmmirror.com
npm ci --omit=dev --ignore-scripts --no-audit --no-fund

# 3. 软链系统 ffmpeg / ffprobe
mkdir -p node_modules/ffmpeg-static node_modules/ffprobe-static/bin/linux/x64
ln -sf /usr/bin/ffmpeg  node_modules/ffmpeg-static/ffmpeg
ln -sf /usr/bin/ffprobe node_modules/ffprobe-static/bin/linux/x64/ffprobe

# 4. 前台试运行
PORT=20311 SYNCWATCH_DATA_DIR=/opt/syncwatch/data node server-standalone.js
```

验证通过后可用 `systemd` 创建 `/etc/systemd/system/syncwatch.service` 实现开机自启：

```ini
[Unit]
Description=SyncWatch Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/syncwatch/app
Environment=PORT=20311
Environment=NODE_ENV=production
Environment=SYNCWATCH_DATA_DIR=/opt/syncwatch/data
ExecStart=/usr/bin/node /opt/syncwatch/app/server-standalone.js
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now syncwatch
```

---

### 公网访问与反向代理（Nginx）

若通过域名 + HTTPS 暴露服务，**务必透传 WebSocket 协议头**（否则页面能打开但无法同步/进房）：

```nginx
server {
    listen 443 ssl http2;
    server_name watch.your-domain.com;

    location / {
        proxy_pass http://127.0.0.1:20311;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 3600s;
    }
}
```

> **数据备份**：只需定期备份 `data/` 目录（含数据库、账号、聊天记录与房主密钥），升级服务端时替换 `app/` 即可。

### 客户端连接

1. 打开**星辰** App，在连接页填写服务器地址（如 `https://watch.your-domain.com` 或 `http://局域网IP:20311`）。
2. 登录账号或输入房间号，即可开始同步观影。

---

## ❓ 常见问题

| 问题 | 解决方法 |
|---|---|
| 安装新版提示「签名不一致」 | 请确保均使用本仓库 Release 的正式包；若之前装过本地 debug 包，需先备份数据或统一签名后安装 |
| 网页能打开，但 App 连不上或不同步 | 检查反向代理是否配置了 `Upgrade` / `Connection: upgrade` WebSocket 头，并放行 `20311` 端口 |
| 容器首次启动卡在 `ffmpeg-static` | 使用上方 `docker-compose.yml` 中的 `--ignore-scripts` + 系统 `ffmpeg` 软链方案 |
| 本地 `flutter pub get` 超时 | 配置上方 `FLUTTER_STORAGE_BASE_URL` 与 `PUB_HOSTED_URL` 国内镜像环境变量 |

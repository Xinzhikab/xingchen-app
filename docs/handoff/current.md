# 当前任务卡：接入 Android Chromium WebView 播放

- **分支**：`feature/source-picker`
- **范围**：解决 vivo 上 MPV 4K HEVC 黑屏，按 SyncWatch 的 Android WebView `<video>` 链路播放在线直链，保留 MPV 作为本地和非 Android 回退。
- **实现**：新增可见 `flutter_inappwebview` 播放组件，使用 Chromium `<video>` 直接加载在线地址，监听 metadata、缓冲、播放、暂停、进度、结束和错误事件。播放、暂停、seek、倍速、音量与房间同步均桥接到 WebView。用 generation token 隔离切集后的旧 WebView 回调。
- **路由规则**：Android 在线片源 `PlaybackInitParams.useWebView=true`，本地片源、桌面平台和同源授权片源继续走 MPV。
- **代码提交**：`d3fad87`（WebView 播放链路）、`455c2cc`（v1.1.16 构建版本）。
- **发布**：`v1.1.16`，versionCode 122，下载地址 https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.16
- **测试**：定向播放器测试通过，全量 126 项通过、3 项跳过。`flutter analyze --no-pub --no-fatal-infos` 仅保留项目既有 info。
- **验包**：ARM64、正式签名、包名、权限和回下载校验由 `scripts/release_android.sh --release` 完成。
- **SHA-256**：`da6b625fd0115b96bd3ca2f50e89bf574e9cc72ef23a417691c783833e0d7fc1`
- **验收状态**：未做真机验证，等待 vivo 安装后确认 4K 首帧、拖动和房间同步表现。

# 当前任务卡：修复 Android Chromium WebView 播放首帧死等

- **分支**：`feature/source-picker`
- **范围**：解决 vivo 上 Android 在线片源进入房间后 WebView 未挂载却同步等待首帧，20 秒后误报“MPV 初始化失败”的问题。
- **根因**：`VideoPageController.loading` 为 true 时不会挂载 `PlayerItem/WebView`，而 `roomOpen()` 在 WebView 分支等待 `waitForWebVideoReady()`，形成首帧死锁。
- **修复**：WebView 分支在播放器初始化后立即返回，让页面先挂载 Chromium `<video>`，首帧等待改为异步观察。日志阶段使用 `params.useWebView && Platform.isAndroid` 判断，避免初始化前误记为 MPV。MPV 分支保持原有首帧等待逻辑。
- **代码提交**：`b327b04`（修复 WebView 挂载与首帧等待）；`78a834f`（v1.1.17 构建版本）。
- **发布**：`v1.1.17`，versionCode 123，下载地址 https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.17
- **测试**：定向播放器、房间和进度测试 28 项通过。全量测试 126 项通过、3 项跳过。`flutter analyze --no-pub --no-fatal-infos` 无 error，仅项目既有 info。
- **验包**：ARM64、正式签名、包名、权限、ABI 与回下载逐字节校验由 `scripts/release_android.sh --release` 完成。
- **SHA-256**：`b4d1d9315cdaa2e6c3d5d2e29715fc89bfaeb8c0ed646508a3545ce00b878cb5`
- **验收状态**：未做 vivo 真机验证，等待安装 `v1.1.17` 后确认日志顺序为“初始化 WebView → 浏览器加载中 → WebView 首帧就绪”，且不再出现 MPV 超时。

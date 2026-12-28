# 当前任务卡：修复 Android WebView 黑屏与假进度

- **分支**：`feature/source-picker`
- **范围**：vivo 上 WebView 播放区黑屏，播放控件显示 `00:50 / 00:00`，日志停在“浏览器加载中”。
- **Neon 结论**：视频尺寸不是 0，主要缺陷是 WebView 初始化竞态、伪造 Referer、混合内容限制、硬件 FBO 风险，以及媒体错误被静默吞掉。房间同步在 WebView 首帧前提前写入假进度和假播放状态。
- **修复**：
  - 先注册 JavaScript bridge，再 `loadData`，避免首个媒体事件丢失。
  - 增加 `no-referrer`、随机 Chrome UA、混合内容兼容模式。
  - 关闭 InAppWebView 额外硬件层，保留 Activity 硬件加速，降低 vivo/OriginOS 黑屏风险。
  - 修正 autoplay 布尔属性，补齐 loadeddata、canplay、error、HTTP 错误和控制台错误事件。
  - 所有 WebView 错误写入脱敏网络日志，不记录播放 URL、Token 或签名参数。
  - WebView 未首帧前禁止同步伪造 seek/play，首帧后主动重新对齐房间时钟。
  - 同步视频宽高到播放信息，便于判断是否已得到首帧。
- **代码提交**：`6119ed4`。
- **发布**：`v1.1.18`，versionCode 124，正式 ARM64 APK。
- **下载**：https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.18
- **SHA-256**：`32dd80a839fc2b9849bba655a3377b29c837a770f2ebd2f7453ce50a79fc2c7f`
- **测试**：定向 28 项通过。全量测试 126 项通过、3 项跳过。`flutter analyze --no-pub --no-fatal-infos` 无 error，仅项目既有 info。
- **验收**：未做 vivo 真机验证。安装后若仍无法播放，请把日志中新的 `WebView 媒体错误 · code=` 或 `WebView 片源请求失败 · HTTP` 行发回，以便区分容器/编码与请求问题。

# Android 房间播放 · Media3 真机验收

## 2026-12-29 预发布（UTC）
- 分支 `feature/source-picker`，代码 `841ae69`，构建 `5d477c4`。上版记录见 [rc.5 交接卡](https://github.com/Xinzhikab/xingchen-app/blob/d715ff98d9d05daeb0dee3432c951882ec89424b/docs/handoff/current.md)。
- [v1.1.19-rc.6](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.6) 为 GitHub Pre-release，客户端 `1.1.19+131`。Latest 仍为 [v1.1.19](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19)（+125）。
- [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261228-v1.1.19-rc.6/xingchen-v1.1.19-rc.6-arm64-v8a.apk)，54,935,186 字节。
- SHA-256 `5ca72f3182dfa218eeb489a38f74a8bfd61f50052059bbd7a2d0da0b3b789174`（本地 APK 与发布正文一致）。

## 播放与同步
- Android Media3 视频输出改用 `SurfaceView` + Hybrid Composition，保留 Flutter 弹幕和手势层。旋转或重绑后只认当前有效 Surface 的首帧。播放就绪和前台首帧分别限时 100 秒和 20 秒。
- FLAC 在扩展可用且支持时优先走 FFmpeg。扩展渲染失败时，同一会话只退回系统音频解码器一次，保留进度和播放意图。其他音频优先走系统解码，视频保持硬解。
- 片源解析完成后，按最新房间进度、延迟和播放中按倍速折算的经过时间计算起播点。首次 READY 后给同一播放指令 2.5 秒宽限，待位置推进再复核偏差。缓冲时若已可跳转，优先响应新的房间进度指令。
- 房间要求播放时，进度和缓冲连续 24 秒不动且无读取重试，自动重开一次。缓冲增长或读取重试时最多等到停滞 90 秒。重开后仍停滞则报错，实际播放推进后才恢复重试额度。
- 已知片长时起播点限制在片尾前。播完后忽略重复快照和已到达或越过片尾的目标，保留房间主动回退与重播。
- `AnalyticsListener` 与数据源按白名单记录音视频格式、渲染器就绪、音频时钟、跳转耗时、Range 状态和停滞采样。日志排除直链、请求头和原始异常文本。

## 验证结果
- Flutter analyze 为 0 error、0 warning。全量 Flutter 测试 172 通过、0 失败、3 跳过。Kotlin 单测 6/6 通过。
- ARM64（`arm64-v8a`）Release APK 正式签名校验通过。GitHub 回下载 `cmp` 一致。

## 待办
- [ ] 在 vivo 真机复测 4K MKV（HEVC、FLAC、ASS）的首帧、声音和字幕，复测原 ORB 报错剧集，检查旋转、后台恢复、拔耳机后恢复及 5.69 GB 夸克文件拖动。
- [ ] 双机验证加入播放中的房间、缓冲时远程跳转、片尾回退与重播。若仍卡住，保留脱敏诊断日志。
- [ ] 下一阶段开展 `ghn-ui` 液态玻璃美化。

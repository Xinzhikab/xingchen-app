# 房间 MKV 播放与 WebView 回退，待 vivo 验收

- 2026-12-28，`feature/source-picker`。终审 PASS，客户端提交 `326f728`，构建提交 `282c599`。
- [v1.1.19-rc.2](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.2) 为 GitHub 预发布，versionCode 127，Latest 仍为 v1.1.19。 [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261228-v1.1.19-rc.2/xingchen-v1.1.19-rc.2-arm64-v8a.apk)（53,247,920 字节）。
- SHA-256 `b7fc556ddec60fd6516d2a02b092307a14d7764f9ca235d018f66d309dad5259`
- Android 外部直链的 MKV、TS、M2TS、AVI、FLV、WMV、RMVB 直接使用 MPV。MP4、M4V、WebM 和未知容器默认使用 WebView。
- WebView 视频致命错误或首帧等待 20 秒超时后，复用本次解析结果回退 MPV 一次。回退期间暂停停滞监控，刷新立即取消旧初始化。MPV 初始化限时 35 秒，首帧限时 20 秒，失败可手动刷新。
- 区分页面子资源与视频错误，保留脱敏的网络错误码、HTTP 状态、JS MediaError.code、networkState 和 readyState。
- `scripts/release_android.sh --rc` 退出码 0。分析 0 error、0 warning、179 info。全量测试成功，按同环境注册清单复核 27 个文件共 157 项，154 通过、0 失败、3 跳过（预览模式 2 项，未提供本地媒体样本 1 项）。
- Manifest 校验通过（`top.syncwe.xingchen`、星辰、版本与 INTERNET），仅 `arm64-v8a`，正式证书验签通过。GitHub 回下载 `cmp` 一致。
- 待 vivo 真机复播原 MKV，检查画面和声音、MP4 首帧、回退与房间同步、连续切集和手动刷新。
- [上次交接](archive/2026-12-28-quark-pds.md) 记录 xc-smoke 返回 200，watch 公网入口返回 504，仍待排查。本次未复测网关。

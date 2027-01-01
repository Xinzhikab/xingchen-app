# v1.1.47 发布后交接

分支 `feature/source-picker`，修复提交 `ff792d7`，构建/标签目标 `e569649`。[发布记录](../releases/v1.1.47-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.46.md)

- [x] `v1.1.47 (+163)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.47) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.47/xingchen-v1.1.47-arm64-v8a.apk)，回下载 `cmp` 一致。
- [x] API 无 `$` 电影/单集直链兼容，单条正片、多条第N集，非 URL 仍跳过；明确媒体直链即时返回。
- [x] Android/备用 WebView 自动播放放行，补齐 mp4/flv/Range 嗅探、广告域与静态资源过滤。
- [x] 阶段日志仅保留 host/错误码；失败/超时写最近 6 条摘要，取消屏蔽并保持两秒清理上限。
- [x] 新增 19 项合成回归；定向 57、Python 36、Flutter 全量 1201 项通过（3 跳过）；Analyze 0 error / 0 warning（192 info）；只读复审 0 P0 / 0 P1。
- [x] 正式签名、包名、应用名、`1.1.47+163`、INTERNET 与仅 `arm64-v8a` 校验通过；加载指示器红线 0 处、MPV SurfaceProducer 启用。
- [x] `updates/latest.json` 为 `1.1.47 / 163`；APK 58,614,762 字节；SHA-256 `38ddfa43a59dea9e896502a365cfd7960c8147af8ce80464d0f30d8e34f8b226`。
- [x] iOS 标签 Actions [53132492067](https://github.com/Xinzhikab/xingchen-app/actions/runs/53132492067) 已触发，仅查询不等待。
- [x] Flutter 构建缓存仅保留最新 2 个；磁盘剩余 6,721,118,208 字节（6.26 GiB）。
- [ ] **待主会话热同步 NAS 更新源** `latest-update.json` 到 `1.1.47 / 163`；本会话未调用 NAS SSH 或 `suggest_workflow`。
- [ ] 实体机回归：纯直链电影、网页自动播放、连续切集/换线、多人联播、横竖屏/PiP 与切号/切房取消。
- [ ] `v1.1.50` 执行逢十正式版自我进化复盘。

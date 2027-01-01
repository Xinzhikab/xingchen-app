# v1.1.45 发布后交接

分支 `feature/source-picker`，修复 `237b4c5`，构建/发布目标 `9deb6de`。[发布记录](../releases/v1.1.45-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.44.md)

- [x] `v1.1.45 (+161)` 已正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.45)，ARM64 APK 回下载 `cmp` 一致。
- [x] 片库全分类搜索房间共享网络分组，逐源实时结果、403 隔离、旧接口兼容去重；普通成员可查看选集，播放仍检查房间播控权。
- [x] 修复 Android/Apple/fallback WebView 未等控制器创建即导航的竞态；Android 增加有效视口与原生嗅探，明确媒体直链即时直通，播放解析与房间同步分阶段提示和脱敏日志。
- [x] 新增 34 项离线合成回归；定向 59 项、Python 36 项、Flutter 全量 1110 项通过，3 项跳过；Analyze 0 error / 0 warning（190 info）；独立最终审查 0 P0 / 0 P1。
- [x] 正式证书、应用名「星辰」、包名 `top.syncwe.xingchen`、版本 `1.1.45+161`、INTERNET 与仅 `arm64-v8a` 已核验；加载指示器红线 0 处，MPV SurfaceProducer 保持启用。
- [x] `updates/latest.json` 已更新为 `1.1.45 / 161`；APK 58,286,978 字节，SHA-256 `0f185dd6ff08b0b5a6b59c32069976d4fa001a478f6934b97223dbd03cc6199e`。
- [x] iOS 标签 Actions 已触发：[53125853050](https://github.com/Xinzhikab/xingchen-app/actions/runs/53125853050)，不等待结束。
- [x] Flutter 构建散列缓存仅保留最新 2 个；清理后检查时磁盘剩余 6,165,012,480 字节（5.74 GiB）。
- [ ] 待主会话热同步 NAS 主备 `latest-update.json` 到 `1.1.45 / 161`，不得重启容器；本会话未调用任何 NAS SSH 工具。
- [ ] 实体机回归：冷启动片库搜「蜡笔小新」、部分站点 403、电影/剧集分类、`7sefun` HD高清选集起播、WebView/直链联播、横竖屏/PiP。
- [ ] 正式版本累计至 `v1.1.50` 时执行逢十自我进化复盘。

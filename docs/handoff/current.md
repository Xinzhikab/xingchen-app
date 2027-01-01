# v1.1.49 发布后交接

分支 `feature/source-picker`，功能提交 `d0a6c2e`，构建/标签目标 `2d9454c`。[发布记录](../releases/v1.1.49-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.48.md)

- [x] `v1.1.49 (+165)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.49) · [ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.49/xingchen-v1.1.49-arm64-v8a.apk)，正式签名、Manifest、仅 `arm64-v8a` 与回下载 `cmp` 一致。
- [x] 网络剧集选集/播放页爱心、片库「我的收藏」搜索/直达/取消及「我的」收藏计数，按账号隔离。
- [x] 分类仅按规则 `plugin.type`；收藏优先当前匹配规则类型、回退 `ruleType`；分组名不参与分类。
- [x] 独立解析取消令牌支持取消后再次换集；历史网络标签兼容旧记录；畸形上游安全回退。
- [x] 定向 128 项、补强 29 项、Python 36 项、Flutter 全量 1319 项通过（3 跳过）；Analyze 0 error / 0 warning（192 info）；独立只读复审 `0 P0 / 0 P1`。
- [x] 加载指示器红线 0 处，MPV SurfaceProducer 保持启用；未修改主题商店、用户主题或根目录旧应用。
- [x] `updates/latest.json` 为 `1.1.49 / 165`；APK 58,614,994 字节；SHA-256 `d9013a389ac6fe47071550d55808f060bc06aacab084c39f04064575536e6bee`。
- [x] iOS [Actions](https://github.com/Xinzhikab/xingchen-app/actions/runs/53138701725) 已触发，仅查询不等待。
- [x] 构建散列缓存保留最新 2 个；剩余磁盘 6,304,010,240 字节（5.87 GiB）。
- [x] 主会话已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.49 / 165`，原 inode 写盘，未重启容器），并合入 `README.md` 网络片源制作指南。
- [ ] 实体机回归：两处爱心、收藏搜索/分类/直达、切号/登出、取消换集、连续切集及多人联播。
- [ ] `v1.1.50` 执行逢十正式版自我进化复盘。

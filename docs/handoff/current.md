# v1.1.46 发布后交接

分支 `feature/source-picker`，功能提交 `259eeaa`，构建/发布目标 `ba14b7e`。[发布记录](../releases/v1.1.46-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.45.md)

- [x] `v1.1.46 (+162)` 已正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.46)，[ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20270101-v1.1.46/xingchen-v1.1.46-arm64-v8a.apk) 回下载 `cmp` 一致。
- [x] 搜片卡片接入验证码/HTTP 403 手动验证；网页结果直接命中置顶，无采集结果仅重试目标规则，非法地址清晰提示。
- [x] 播放页网络片源全线路/分集高亮、连续切集与换线同步；普通成员或无上下文单集回退；下一集不跨备用线路。
- [x] 房间确认通知内同步记录上下文，修清早于 ACK 的播放器重建竞态；切号/登出/切房/代次清空，取消与并发防重入。
- [x] 新增 24 项主链路合成回归；最终定向 228 项、Python 36 项、Flutter 全量 1182 项通过、3 项跳过；Analyze 0 error / 0 warning（190 info）；独立最终审查 0 P0 / 0 P1。
- [x] 正式证书、包名、应用名、`1.1.46+162`、INTERNET 与仅 `arm64-v8a` 已核验；加载指示器红线 0 处，MPV SurfaceProducer 保持启用。
- [x] `updates/latest.json` 为 `1.1.46 / 162`；APK 58,614,762 字节，SHA-256 `52e5ea7bb784cf8387e8a814f26a8b3fbde9f8c50ba86bac36a32973107296c3`。
- [x] iOS 标签 Actions 已触发：[53127975923](https://github.com/Xinzhikab/xingchen-app/actions/runs/53127975923)，仅查询，不等结束。
- [x] Flutter 构建散列缓存仅保留最新 2 个；清理后磁盘剩余 6,908,076,032 字节（6.43 GiB）。
- [ ] 待主会话热同步主备 NAS 更新源 `latest-update.json` 到 `1.1.46 / 162`，不得重启容器；本会话未调用 NAS SSH。
- [ ] 实体机回归：验证码/WAF 网页、起播后连续切集/换线、房主/管理员/普通成员、横竖屏/PiP、切号/切房与断网重连。
- [ ] 正式版本累计至 `v1.1.50` 时执行逢十自我进化复盘。

# v1.1.44 发布后交接

分支 `feature/source-picker`，修复 `f63dcc7`，构建/发布目标 `2e7b785`。[发布记录](../releases/v1.1.44-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.43.md)

- [x] `v1.1.44 (+160)` 已正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.44)，ARM64 APK 回下载 `cmp` 一致。
- [x] 修复 Kazumi 存储冷启动与并发初始化、WebView 特性探测/首个解析事件/失败重试清理；搜片命中置顶、分类中文错误与脱敏诊断上线。
- [x] Python 36 项、Flutter 1076 项通过，3 项跳过；Analyze 0 error / 0 warning（184 info）；独立只读复审 0 P0 / 0 P1。
- [x] 正式证书、应用名「星辰」、包名 `top.syncwe.xingchen`、版本 `1.1.44+160`、INTERNET 与仅 `arm64-v8a` 已核验；加载指示器红线 0 处。
- [x] `updates/latest.json` 已更新为 `1.1.44 / 160`；APK 58,286,978 字节，SHA-256 `d0f0db4f5417aa57a6f3f7fb0bba1da7ebe141c90e2c2a8b70d0ac719adec3f9`。
- [x] iOS 标签 Actions 已触发：[53122537940](https://github.com/Xinzhikab/xingchen-app/actions/runs/53122537940)，不等待结束。
- [x] Flutter 构建散列缓存仅保留最新 2 个；清理后检查时磁盘剩余 7,225,864,192 字节（6.73 GiB）。
- [ ] 主会话热同步 NAS 主备 `latest-update.json` 到 `1.1.44 / 160`；本会话未调用任何 NAS SSH 工具，不重启容器。
- [ ] 实体机回归：不进播放页直接搜片、14 源结果排序/错误提示、选集/WebView 解析与多人联播、横竖屏/PiP。
- [ ] 正式版本累计至 `v1.1.50` 时执行逢十自我进化复盘。

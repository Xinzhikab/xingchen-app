# v1.1.58 发布后交接（下一项：v1.1.59 播放手势、字幕编码与多线路并发优化）

分支 `feature/source-picker`（将同步 `main` 并保留远端 `origin/feature/source-picker`）。功能 `9620999`..`25f4238`，构建及标签目标 `31c283b`。[发布记录](../releases/v1.1.58-20270102.md) · [上轮交接](archive/2027-01-02-v1.1.57.md)

- [x] `v1.1.58 (+174)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270102-v1.1.58)；正式签名、Manifest、仅 ARM64、上传回下载 `cmp` 一致；iOS Actions Run `53293120729` 已自动触发。
- [x] 全链路接入 **115 网盘**（NAS 后端已部署健康 + 客户端本机扫码/备用 Cookie + 三层一致 115 CDN 仅透传 `User-Agent` 零 Cookie 泄露）。
- [x] 完成 **杜比视界 Profile 5 净室着色器 + Profile 7/8 Media3 原生硬解 + Media3 高帧率/冻帧看门狗调优 + 双核音轨与四档人声增强 + 抖音 64 KB/JSON Cookie 导入兼容**；多轮独立只读 P0/P1 审查问题全部修清。
- [x] 全量门禁全绿（Kotlin `:app` Release 144/144 + 全工程 BUILD SUCCESSFUL、Python 39/39、Flutter 1,600 passed / 3 skipped / 0 failed、Analyze 0 error / 0 warning、0 `CircularProgressIndicator`、Android MPV `enableAndroidSurfaceProducer: true`）。
- [x] `updates/latest.json`：`1.1.58 / 174`，7 条非空 notes，`mirrors=[]`；APK `59,027,237` 字节，SHA-256 `e8475ed1490a13a8cee6dc4f33bbbbd612e2b1efa1735fdd0d2e42cc8ff21067`。
- [x] 主备 NAS 更新源 `latest-update.json` 热同步验证通过（原 inode `6886676` / `xin:Users` / `644`，零重启）。
- [ ] **下一阶段候选（v1.1.59，100% 净室实现）**：播放器手势状态机（边缘防误触、左中右多击快进/退、长按横滑变速与上滑锁速）、外挂字幕 GBK/GB18030/Big5 自动识别与多对象 PGS、多线路并发竞速与下一集静默预载、跨站网络片源聚合搜索。
- [ ] 实体机外部验收：115 网盘扫码/Cookie 入库直连播放、高通 4K 杜比视界 Profile 5/7/8 色彩与流畅度、双核音轨与人声增强、360dp 竖屏与横屏播放控制栏、抖音 Cookie 整段粘贴；无 ADB 不阻塞软件流。

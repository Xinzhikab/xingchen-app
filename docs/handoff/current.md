# v1.1.57 发布后交接（下一项：v1.1.58 接入 115 网盘）

分支 `feature/source-picker`（已同步 `main` 并保留远端 `origin/feature/source-picker`）。功能 `9f7e2bc`..`3b4fa78`，构建及标签目标 `a67e5cf`。[发布记录](../releases/v1.1.57-20270102.md) · [上轮交接](archive/2027-01-01-v1.1.56.md)

- [x] `v1.1.57 (+173)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270102-v1.1.57)；正式签名、Manifest、仅 ARM64、上传回下载 `cmp` 一致；iOS Actions Run `53266821804` 已自动触发。
- [x] 新增「抖音」片源与 `xingchen/douyin` 双端本机加密槽（网页登录 + 备用 Cookie + 收藏夹 + 网页解析兜底），直播广场抖音分区同步复用同一份本机 Cookie（严禁上传或广播）。
- [x] Android 与 iOS 正式发版均已接入官方弹弹play 弹幕凭据（iOS 仅限 tag push 注入）；独立只读审查的 P1/P2 已全部修清。
- [x] 全量门禁通过（Kotlin 308、Python 39、Flutter 1,518 passed / 0 failed、Analyze 0 error / 0 warning、0 `CircularProgressIndicator`、Android MPV `enableAndroidSurfaceProducer: true`）。
- [x] `updates/latest.json`：`1.1.57 / 173`，6 条非空 notes，`mirrors=[]`；APK `58,877,518` 字节，SHA-256 `4912a613159e58115d301fdf0b9389cfc57427c05a25e79c9dc791bf915a67c6`。
- [x] 主备 NAS 更新源 `latest-update.json` 已热同步并核验返回 `1.1.57 / 173`（原 inode `6886676` / `xin:Users` / `644`，未重启容器）。
- [ ] **进行中（v1.1.58）**：接入 **115 网盘**（方案 1：`115 Cloud` 扫码授权 + 备用 Cookie 绑定，复用 `RoomDrive` 入库与 115 CDN 直链 + 统一 `User-Agent` 零 Cookie 泄露直播）。
- [ ] 实体机外部验收：抖音片源登录/解析/同房播放/退出清空、抖音直播 Cookie 复用、弹弹play 弹幕匹配；无 ADB 不阻塞软件流。

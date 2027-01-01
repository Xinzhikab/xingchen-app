# v1.1.56 发布后交接

分支 `feature/source-picker`。功能 `d7ef26a` / `ecb83ff` / `c0fcec7`，版本构建及标签目标 `31ff509`。[发布记录](../releases/v1.1.56-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.55.md)

- [x] `v1.1.56 (+172)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.56)；正式签名、Manifest、仅 ARM64、上传回下载 cmp 一致。
- [x] 接入双核（Media3 + MPV）统一字幕功能：内封字幕轨检测/切换/关闭、本地 SRT/ASS/SSA/VTT 外挂零中断渲染、双语重叠、±0.5s 时间微调、样式持久化及竖屏/横屏字幕面板入口。
- [x] 独立只读审查发现的 1 项 P1（畸形未闭合标签平方级正则回溯阻塞 UI）已修清：改为 O(N) 线性扫描、单条正文限长、后台 isolate 解析并保留 `epoch` 代次隔离。
- [x] 全量门禁通过（Kotlin 132、Python 39、Flutter 全量 + Analyze 0 error / 0 warning）；`CircularProgressIndicator` 为 0，Android MPV `enableAndroidSurfaceProducer: true` 保持启用。
- [x] `updates/latest.json`：`1.1.56 / 172`，4 条非空 notes，`mirrors=[]`；APK `58,680,642` 字节，SHA-256 `22ef3ed5e7aef46dbe3f3191921afbd27f55b209d84032e5eb2ae5de08e9d24f`。
- [x] 顶层已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.56 / 172`，原 inode `6886676` / `xin:Users` / `644`，未重启容器；主备 `/api/app-update/latest` 均已返回 `1.1.56 / 172`）。
- [x] Flutter 构建散列缓存仅保留最新 2 个目录；未修改旧应用、商店清单或用户主题包。
- [ ] 实体机外部验收：MKV/MP4 内封多语字幕切换、本地 SRT/ASS/VTT 导入与时间微调、样式调节与切集重置、横竖屏面板无溢出；无 ADB 不阻塞软件流。

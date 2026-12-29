# Android 房间播放 · Media3 真机验收

## 2026-12-28 预发布
- 分支 `feature/source-picker`，代码 `b71f4f0`，构建 `0b48df8`。上一版见 [rc.4 归档](archive/2026-12-28-rc4-webview.md)。
- [v1.1.19-rc.5](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19-rc.5) 为 GitHub Pre-release，versionCode 130，Latest 仍为 v1.1.19。
- [直接下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261228-v1.1.19-rc.5/xingchen-v1.1.19-rc.5-arm64-v8a.apk)，54,918,802 字节（54.9 MB）。
- SHA-256 `a509d981449270db188ed864759cfaf85a38e5534872b4479370cc8293917726`

## 已完成
- Android 房间外链与同源视频从 WebView 切换至原生 Media3 1.9.2 ExoPlayer。手机经 OkHttp DataSource 直连片源，画面使用 TextureView + Hybrid Composition（HC）。非 Android 保留 media_kit。
- Jellyfin FFmpeg 1.9.0+1 仅用于音频，初始化异常时保留系统音频渲染器。视频走硬件解码。
- 慢速纠偏在 READY 后冷却 5 秒，连续最多 2 次。新指令与主动拖动不受限。视图重绑补发状态，首帧由新视图确认。
- 成员可在本机解除音频中断并追齐房间。片尾过滤重复快照，重播和换集由房间驱动。独立终审 PASS。

## 验证结果
- JDK 21 + NDK 28.2.13676358 Clang + CMake 3.22.1。Kotlin 单测 4 通过、0 失败、0 跳过（Gradle UP-TO-DATE）。
- `scripts/release_android.sh --rc` 完整执行。Flutter analyze 为 0 error、0 warning、175 info。全量 Flutter 测试 159 通过、0 失败、3 跳过（2 项仅限片源预览构建，1 项缺本地 libmpv 视频样本）。
- Release APK 经 R8 压缩。Manifest（星辰、`top.syncwe.xingchen`、版本及 INTERNET）、仅 arm64-v8a、正式签名均通过。GitHub 回下载 `cmp` 一致。

## 待办
- [ ] vivo 真机验证原 ORB 报错剧集及 MKV（4K HEVC、FLAC、ASS），复测 5.69 GB 夸克大文件拖动、旋转首帧、后台恢复、拔耳机后本机恢复及双机片尾回退。
- [ ] 下一阶段开展 `ghn-ui` 液态玻璃美化。

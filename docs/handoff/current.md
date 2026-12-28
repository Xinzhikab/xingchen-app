# Android 房间播放器迁移至原生 Media3

- feature/source-picker，基线 [rc.4](archive/2026-12-28-rc4-webview.md)。
- Android 外链及同源房间视频走 Media3 1.9.2，手机直连，TextureView 显示，FFmpeg 仅用于音频。非 Android 保留 media_kit。
- 本阶段仅开发与定向验证。待总管独立审查通过再做全量验证与发布。
- 指定 6 个 Flutter 测试文件 45 项通过，分析仅 176 条 info。原生 Media3DataSourceTest 4 项通过，compileReleaseKotlin 与 minifyReleaseWithR8 成功，已核对 JNI 保留规则。
- 当前未提交、未构建新 APK、未上传。待 vivo 验证原 ORB 剧集、4K HEVC + FLAC + ASS、后台恢复、旋转叠加与双机同步。

# Android Media3 解码器兼容修复

## v1.1.19-rc.9 预发布
- 分支 `feature/source-picker`。修复提交 `e3a0920`，构建提交 `9e6c9fd`。独立 6.3 Astra High 只读审查 PASS，无 P0 阻塞项。
- [GitHub Pre-release](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.19-rc.9)。标签 `client-release-20261229-v1.1.19-rc.9`，versionCode 134。
- [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.19-rc.9/xingchen-v1.1.19-rc.9-arm64-v8a.apk)，55,037,778 字节。SHA-256 `d5732effb6a5a11e59b75a4c03f5d8715d511c817bfab7953da65abb3a856844`。
- Manifest 包名 `top.syncwe.xingchen`，应用标签星辰，包含 INTERNET 权限，仅含 `arm64-v8a`。正式签名、GitHub 资产摘要及回下载 `cmp` 均已校验。
- 正式版 Latest 仍为 `v1.1.19 (+125)`。标签指向、发布记录、APK 字节数和 SHA-256 与发布前一致。

## 修复与验证
- 视频优先选用支持输入格式的硬件解码器，保留系统软件 MediaCodec，由 Media3 判断 Dolby Vision 兼容基础层。FLAC 的 FFmpeg 音频优先及失败后系统回退保持不变。
- 轨道选择与 4004/4005 前输出白名单诊断。初始化成功后标记硬解、系统软解或 FFmpeg 软解。
- 全量 Flutter analyze 为 0 error、0 warning、175 info。全量 Flutter 测试 212 通过、0 失败、3 跳过。全量 Kotlin 单测 43 通过、0 失败、0 跳过。
- 通过 `scripts/release_android.sh --rc` 完成构建、上传和回下载，没有跳过检查或重复执行 `flutter pub get`。本次发布未纳入液态玻璃 UI worktree 的新增改动。

## 待真机复测
- 用 rc.8 上预读正常、随后报 4005 的同一 24.19 GB 片源确认实际编码、解码器与首帧，并回归 1080p AVC、4K HEVC、FLAC 和四路预读。
- Track D 断链修复保留为独立任务。上一轮见 [rc.8 交接归档](archive/2026-12-29-rc8-merge.md)。

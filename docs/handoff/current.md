# Media3 首次缓冲 · vivo 真机验收

## 2026-12-29 预发布（UTC）
- 分支 `feature/source-picker`，代码 `382e23734aa95ccd999a3c8b68077d6797e5cbe2`，构建 `30f945b4a2dea2c7dee9af3d4bde1cea981327b3`。独立只读终审已通过。上一版见 [rc.6 交接卡](archive/2026-12-29-rc6-media3.md)。
- [v1.1.19-rc.7](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.19-rc.7) 已发布为 GitHub Pre-release，`versionCode 132`。Latest 仍为 [v1.1.19](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.19)（+125），正式版标签指向和 APK 大小、摘要均未变化。
- [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.19-rc.7/xingchen-v1.1.19-rc.7-arm64-v8a.apk)，54,935,186 字节。
- SHA-256 `60876ce2af3774e04caa5d86bbfa73e561a7d953aeffba0a1095c94364159726`。本地 APK、Release 正文及 GitHub 资产摘要一致。

## 本版变更
- 同片源的新旧房间快照投影到同一时刻比较。首次 READY 与有效首帧齐备前，自然推进或近距更新只更新待复核目标，播放、暂停和倍速可独立应用。
- 待派发的显式跳转可跨后续暂停或倍速指令保留，并采用更新后的目标。实际派发后按 revision 去重。已起播后的显式小幅回退仍可立即帮助脱离缓冲。
- 首次缓冲第 5、12、20 秒各记录一次脱敏快照。以单调时钟计算区间吞吐，并记录选中渲染器的音视频就绪状态、AudioTrack、帧数、跳转序号及加载采样。切集、暂停、后台、释放或首次 READY 时清理采样。
- 保留 `SeekParameters.EXACT`、默认 `DefaultLoadControl` 和系统 AAC 解码。首缓冲诊断与 24 秒自动重开分别计时。

## 验证结果
- 全量 Flutter analyze 为 0 error、0 warning、175 info。全量 Flutter 测试 188 通过、0 失败、3 跳过。
- `:app:testDebugUnitTest` 构建成功，Gradle 复用有效结果，Kotlin 单测 8 通过、0 失败、0 跳过。
- ARM64 Release APK 启用 R8。Manifest 校验通过，应用标识为 `top.syncwe.xingchen`，具备 `INTERNET` 权限，仅含 `arm64-v8a`。正式签名校验通过，GitHub 回下载 `cmp` 一致。

## 待办
- [ ] 在 vivo 真机复测同一 15.8 GB 4K HEVC + 6ch AAC 片源。确认加入房间后首次缓冲不会因自然推进重开同一 Range，观察 READY、首帧和声音。若仍卡住，保留第 5、12、20 秒的脱敏日志。
- [ ] 双机复测显式 40s→39s 回退只跳一次，并检查连续切集、暂停、后台恢复后诊断不会串会话。
- [ ] 延续 [rc.6 交接卡](archive/2026-12-29-rc6-media3.md) 中的 4K MKV（HEVC、FLAC、ASS）和其他真机验收项。
- [ ] 下一阶段开展 `ghn-ui` 液态玻璃美化。

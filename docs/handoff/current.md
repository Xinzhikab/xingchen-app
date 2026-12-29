# 三轨合流 · Track D 断链修复与 vivo 验收

## 2026-12-29 预发布（UTC）
- 分支 `feature/source-picker`，Track A `b688912` → C `7108124` → B `e0a7a5d`，线性合流无冲突。构建提交 `7290dd92b0acf0aefa4baf9328f4ecb57e375037`。上一版见 [rc.7 交接卡](archive/2026-12-29-rc7-media3.md)。
- [v1.1.19-rc.8](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.19-rc.8) 已发布为 GitHub Pre-release，versionCode 133。Latest 仍为 v1.1.19 (+125)，正式版标签指向、APK 大小和摘要均未变。
- [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.19-rc.8/xingchen-v1.1.19-rc.8-arm64-v8a.apk)，55,037,778 字节。
- SHA-256 `204ae76e99c12ba4ffc67b11692c0e255a1a28ff1bdfff7fd27d88ecb95264ba`。本地、Release 正文及资产摘要一致，回下载 cmp 一致。

## 本版变更
- A · Media3 DataSource 支持四路并发 Range 预读，每段 1 MiB。Range 不适用时回退单路，诊断记录预读模式及网络吞吐。
- B · ghn-ui 液态玻璃底栏、播放器渐进模糊与胶囊、融球菜单、弹簧弹窗及设置开关和滑块。
- C · Android 独立 specialUse 房间保活服务取代旧下载服务保活调用。NetworkCallback 监听切网，半开探活超时 2.5 秒，并发唤醒合并成一次重连。

## 验证结果
- Flutter analyze 为 0 error、0 warning、175 info。全量 Flutter 测试 209 通过、0 失败、3 跳过。
- Kotlin :app:testDebugUnitTest 共 34 通过、0 失败、0 跳过（Media3 基础 8、分段预读 21、房间保活 5）。
- R8 Release APK 仅含 arm64-v8a，3 份编译着色器与构建输出一致。Manifest 已核对 top.syncwe.xingchen、targetSdk 36、INTERNET 和 specialUse 服务。正式签名通过。

## 下一轮
- [ ] Track D P0 断链待定位、修复并补回归测试。
- [ ] vivo 真机复测 15.8 GB 4K HEVC + 6ch AAC 首缓冲、首帧、声音及四路预读，双机验证 40s→39s 回退、连续切集和暂停恢复。卡住时保留 5、12、20 秒脱敏快照。
- [ ] vivo 验收锁屏、前后台切换、断网重连、切网、退出登录停止保活及液态玻璃显示和手势，延续 rc.7 中的 4K MKV 等验收项。

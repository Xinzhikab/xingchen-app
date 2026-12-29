# Apple 液态玻璃 UI 重塑

## v1.1.19-rc.10 (+135) 预发布
- [GitHub Pre-release](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261229-v1.1.19-rc.10) · 标签 `client-release-20261229-v1.1.19-rc.10` · 构建提交 `93b3707`。
- [下载 ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261229-v1.1.19-rc.10/xingchen-v1.1.19-rc.10-arm64-v8a.apk)，55,038,214 字节。SHA-256 `b4417f853d03eef0acaf39536dca2de0cf38e77f657d47ac8aee0549ce4c45b9`。
- 包名 `top.syncwe.xingchen`，应用名星辰，包含 INTERNET 权限，仅含 `arm64-v8a`。正式签名、GitHub 资产摘要及回下载 `cmp` 均校验通过。
- Latest 正式版仍为 `v1.1.19 (+125)`，发布记录、标签指向、APK 字节数和 SHA-256 未变。

## 合入与验证
- 在 `feature/source-picker` 上将已通过独立审查的 `051ed32` 无冲突合入为 `80ab92a`。更新悬浮底栏、房间快捷卡、片源、设置和播放器控件，保留 rc.9 解码器修复与房间保活逻辑。
- `15e44ac` 更新首页测试。常规尺寸下四张快捷卡均可见且无需滚动，窄屏下能滚到悬浮底栏上方。两份相关测试共 38 项通过。
- `scripts/release_android.sh --rc` 全量检查通过。Flutter analyze 为 0 error、0 warning、175 info。Flutter 测试 223 通过、0 失败、3 跳过。Kotlin 单测 43 通过、0 失败、0 跳过。

## 待真机复测
- 在 vivo 手机上检查深浅色、底栏滑动、窄屏快捷卡和横屏播放手势。解码器复测与其他待办见 [rc.9 交接归档](archive/2026-12-29-rc9-media3.md)。

# v1.1.42 发布后交接

分支 `feature/source-picker`，修复提交 `57219a4`，构建提交 `976b8194d33117e9d0172af10f452937c1ab96e9`。[发布记录](../releases/v1.1.42-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.41.md)

- [x] `v1.1.42 (+158)` 已正式签发并上传 GitHub Latest，ARM64 APK 已回下载 `cmp` 校验。
- [x] 横竖屏、全屏和 PiP 往返保留播放器及竖屏 tabs 状态与草稿；选集工具栏仅在滚动遮挡时显示底色和边框。
- [x] Python 36 项通过；Flutter 910 项通过、3 项跳过；Analyze 0 error / 0 warning（207 info）；只读复审 0 P0 / 0 P1。
- [x] 正式证书、应用名「星辰」、包名 `top.syncwe.xingchen`、版本 `1.1.42+158`、仅 `arm64-v8a` 已核验。
- [x] `updates/latest.json` 已更新为 `1.1.42 / 158`，APK 57,565,894 字节，SHA-256 `19fa6db4ae873f4439f479bae1621ba0507f3e259d0b592a7a08f3f39bb09365`。
- [x] iOS 无签 IPA Actions 已触发：[53110749276](https://github.com/Xinzhikab/xingchen-app/actions/runs/53110749276)，不阻塞等待完成。
- [ ] 待主会话热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.42 / 158`）；本会话未调用 NAS SSH，热同步无需重启容器。
- [ ] 实体机回归状态栏明暗、横竖屏/全屏/PiP 播放连续性、聊天草稿与选集工具栏遮挡，以及登录、4K 播放、连续切集、弱网重连和多人联播。
- [ ] 后续正式版本累计至 `v1.1.50` 时执行逢十自我进化复盘。

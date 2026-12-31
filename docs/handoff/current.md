# v1.1.40 规划与 v1.1.39 实机验收

分支 `feature/source-picker`，`v1.1.39 (+155)` 已正式发布。

## v1.1.39 发布证据

- GitHub Release：[client-release-20261231-v1.1.39](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261231-v1.1.39)
- ARM64 APK：57,565,894 字节，SHA-256 `7341b6c8d75247330693705b032d172cdb4e7bef7ea0e5ee34d258250dced3a9`
- 构建提交：`a3e95de424b26f5abe420183a203c17455ae3747`
- 全量门禁：Python 36 通过、Android 293 通过、Flutter 852 通过（3 跳过）、Analyze 0 error/warning、0 `CircularProgressIndicator`
- NAS 服务端：签到/星尘/装扮佩戴与同房广播已上线（10/10 冒烟通过），`latest-update.json` 双线已同步 `1.1.39 / 155`
- iOS Actions：[52969335439](https://github.com/Xinzhikab/xingchen-app/actions/runs/52969335439)

## 下一阶段待办（v1.1.40）

- [ ] 跟进用户 `v1.1.39` 真机实测反馈（MPV VC-1 画面恢复、装扮中心与好友互见、全平台关注、观影相册分组、输入法背景锁定）
- [ ] 发完 `v1.1.40` 后自动触发 5 步自进化复盘工作流
- [ ] 待用户提供弹弹play `AppId/Key` 后落地 `$HOME/.xingchen_dandan.env`（`chmod 600`）

## 发布后外部验收

- [ ] Android 实机回归《瑞克和莫蒂》VC-1 蓝光画面、签到/发星尘/购买佩戴、同房好友头像框与气泡、全平台关注、B 站收藏 URL 与相册分类分享。
- [ ] 核验 iOS Actions 无签 IPA 附件及自签运行表现。

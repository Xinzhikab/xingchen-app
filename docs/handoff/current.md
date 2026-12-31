# v1.1.39 规划与发布后验收

分支 `feature/source-picker`，`v1.1.38 (+154)` 已正式发布。

## v1.1.38 发布证据

- GitHub Release：[client-release-20261231-v1.1.38](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261231-v1.1.38)
- ARM64 APK：57,303,014 字节，SHA-256 `9c0d198dde13dc7a41922417df84a2979f0fd84e25ab618a860d3a9370d95467`
- 构建提交：`bf864b03e7d0f09dd07c955b65886d5d7b51fa3d`
- 全量 Flutter 门禁：754 项通过，3 项既有跳过。Android Release 单测、更新清单和主题打包脚本均通过。
- 远端主题清单保留 5 套主题，按 `sakura-breeze`、`starlight-cinema`、`mist-aurora`、`my_melody`、`shinchan` 顺序展示。

## v1.1.39 下一里程碑

- [ ] 每日签到
- [ ] 「星尘」商店
- [ ] 装扮中心，支持主题、头像框、个人卡面、聊天气泡
- [ ] 头像框与聊天气泡在同房好友之间互见

## 发布后外部验收

- [ ] Android 实机回归登录、4K 播放、连续切集、断网重连与多人联播。
- [ ] 核验双线更新源、GitHub 主题商店直链和 iOS Actions 无签 IPA 附件。
- [ ] 完成远端更新清单缓存刷新与客户端更新提示检查。

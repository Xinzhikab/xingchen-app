# v1.1.43 发布后交接

分支 `feature/source-picker`，修复 `775a14f`，构建 `956eae5`，发布目标 `ef09dc1`。[发布记录](../releases/v1.1.43-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.42.md)

- [x] `v1.1.43 (+159)` 已正式发布 GitHub Latest，ARM64 APK 回下载 `cmp` 一致。
- [x] 房间共享网络片源分组上线；已修清 3 P1 / 4 P2，独立只读复审 0 P0 / 0 P1。
- [x] Python 36 项、Flutter 1056 项通过，3 项跳过；Analyze 0 error / 0 warning（184 info），加载指示器红线 0 处。
- [x] 正式证书、应用名「星辰」、包名 `top.syncwe.xingchen`、版本 `1.1.43+159`、INTERNET 与仅 `arm64-v8a` 已核验。
- [x] `updates/latest.json` 已更新为 `1.1.43 / 159`，APK 58,286,978 字节，SHA-256 `2bd77c594fe56847ec56ab42c0114b076ac5a721f49f6bf395880e55c40d62d2`。
- [x] iOS 标签 Actions 已触发：[53119490909](https://github.com/Xinzhikab/xingchen-app/actions/runs/53119490909)，不等待结束。
- [x] 原样合并远端并发的用户主题维护提交，客户端和脚本与已验收构建无差异；旧构建散列缓存仅保留最新 2 个。
- [x] 主会话已完成 NAS 服务端 `/api/source-v2/network-groups` 与 `net://` 联播白名单部署（容器 healthy），并热同步核验主备 `latest-update.json`（`1.1.43 / 159`，原 inode 写盘，未重启容器）。
- [ ] 实体机回归管理员/成员权限、导入搜片/选集联播、无快照重连、私网拒绝、登录/4K/横竖屏/PiP。
- [ ] 后续正式版本累计至 `v1.1.50` 时执行逢十自我进化复盘。

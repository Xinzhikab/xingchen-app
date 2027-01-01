# v1.1.53 发布后交接

分支 `feature/source-picker`。修复 `201a8ae`，版本构建 `c17fa2a`，发布标签目标 `345cb0d`。[发布记录](../releases/v1.1.53-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.52.md)

- [x] `v1.1.53 (+169)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.53)；正式签名、Manifest、仅 ARM64、上传回下载 cmp 一致。
- [x] 完成全站弹簧、错峰、数字脉冲、轻视差、按压与玻璃进出场动效；统一 15 个二级页及深浅色主题令牌。
- [x] 主题新增 player_loading / chat_bg / empty_state / splash_bg，官方模板 35 槽位；GIF 完整遍历、帧边界与 300 帧限制，APNG/WebP 上限合成回归；启动遮罩在已打开页面或弹窗时跳过。
- [x] 只读发布前审查 P0 0 / P1 0；定向 Flutter 104、Python 39、全量 Flutter 1422 项通过（另 3 项跳过）；Analyze 0 error / 0 warning，192 条既有 info。
- [x] updates/latest.json：1.1.53 / 169，8 条非空 notes，mirrors=[]；APK 58,680,530 字节，SHA-256 `c486932d6827d88f1e8b6211923814578b7ab84555d0afedd9bfa2058f9cdabe`。
- [x] 远端独立主题提交原样合入并逐文件核验与远端一致；客户端构建输入未变；未编辑商店清单或用户主题内容。
- [x] 临时 notes、Python 字节码已删除，构建散列缓存仅保留最新 2 个；根目录旧应用未改，未执行 NAS SSH 或 suggest_workflow。
- [x] 顶层已热同步并核验主备 NAS 更新源 `latest-update.json`（`1.1.53 / 169`，原 inode `6886676` / `xin:Users` / `644`，未重启容器；主备 `/api/app-update/latest` 均已返回 `1.1.53 / 169`）。
- [ ] 实体机外部验收：动效与深浅色、横竖屏/前后台、四个主题槽位、启动页晚恢复与弹窗，以及 Hi10P + FLAC 自动软解、切集和网络/Range/DRM 排除回归。

# v1.1.54 发布后交接

分支 `feature/source-picker`。热修 `28b915a`，版本构建 `170ce05`，发布标签目标 `67bb5b0`。[发布记录](../releases/v1.1.54-20270101.md) · [上轮交接](archive/2027-01-01-v1.1.53.md)

- [x] `v1.1.54 (+170)` 正式发布 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20270101-v1.1.54)；正式签名、Manifest、仅 ARM64、上传回下载 cmp 一致。
- [x] 修复片库详情进入房间时首帧前透明穿透：Media3 原生 shutter + Flutter 不透明黑底；首帧后缓冲保留画面，纯音频不持续显示加载动画。
- [x] 首帧状态通过 MobX 单一可观察源同步，覆盖切面、挂起/恢复、重挂、切集及 FLAC/MPV 回退；原生首帧保留有效 Surface/时间戳/生命周期校验。
- [x] 独立只读审查 0 P0 / 0 P1；新增 Widget 5 项通过，既有定向 167 项通过，Python 39 项、app Kotlin 125 项全过。
- [x] 全量 fast_check：Analyze 0 error / 0 warning，192 条既有 info；Flutter 1427 项通过、3 项既有跳过。未改依赖、未执行 pub get。
- [x] updates/latest.json：1.1.54 / 170，3 条非空 notes，mirrors=[]；APK 58,680,526 字节，SHA-256 `c90b4a3e4032cdcf3329ee65a007c104755915dd264db165503e2d96b09103f8`。
- [x] 远端独立主题提交原样保留，并核验客户端构建输入不变；本会话未编辑主题清单/包，未改旧应用，未执行 NAS SSH 或 suggest_workflow。
- [x] 临时 notes、Python 字节码已删除，构建散列缓存仅保留最新 2 个目录；旧交接已原样归档，PROJECT 保留最近 6 条里程碑。
- [ ] 待顶层热同步 1.1.54 / 170 至主备 NAS 更新源（保留 inode/属主/权限，不重启容器），并核验更新接口。
- [ ] 实体机外部验收：片库详情→房间首帧纯黑、播放中缓冲保帧；横竖屏/PiP/前后台/切集，Hi10P + FLAC 软解回退。

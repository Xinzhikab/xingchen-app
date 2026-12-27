# 当前任务卡：直接移植 Kazumi 弹幕控件

- **分支**：`feature/source-picker`
- **范围**：全屏播放底栏输入、发送目标面板、设置面板与现有弹幕画布。
- **操作次序**：先删除自制全屏输入和设置，再复制 Kazumi `7f32341` 的面板文件和输入条源码，最后适配星辰。
- **源码与差异**：[Kazumi 弹幕源码清单](../workflows/kazumi_danmaku_source_inventory.md)
- **验证**：播放器交互测试覆盖开关、两个目标、空输入、失败保留草稿和设置变更持久化。Android 实体机验收待做。
- **历史**：[rc.15 自制适配版](archive/2026-12-27-rc15-danmaku.md)

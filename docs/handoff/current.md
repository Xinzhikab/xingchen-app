# 当前任务卡：直接移植 Kazumi 弹幕控件

- **分支**：`feature/source-picker`
- **范围**：全屏播放底栏输入、发送目标面板、设置面板与现有弹幕画布。
- **操作次序**：先删除自制全屏输入和设置，再复制 Kazumi `7f32341` 的面板文件和输入条源码，最后适配星辰。
- **源码与差异**：[Kazumi 弹幕源码清单](../workflows/kazumi_danmaku_source_inventory.md)
- **发布**：[v1.0.47-rc.16](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.16)，versionCode 71，移植提交 `861faaf`，构建提交 `3e4af18`。
- **测试**：全量 114 项通过、3 项跳过，静态分析 14 条 info，无 error 或 warning。播放器交互测试覆盖开关、两个目标、空输入、失败保留草稿和设置写入。
- **验包**：包名 `top.syncwe.xingchen`、INTERNET 权限、三种 ABI、正式签名和回下载逐字节比较均通过。
- **SHA-256**：`7edbea3a53b0c1f192b81796f80a9478ee96511b1a6778d9ff8d0255f20bf4d2`
- **验收状态**：原 Kettu 任务已取消，Neon 的退回结论针对旧工作树提交 `7eb5060`。RC.16 尚无独立审查结论，本机未连接 Android 设备，实体机交互待验收。
- **历史**：[rc.15 自制适配版](archive/2026-12-27-rc15-danmaku.md)

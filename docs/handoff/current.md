# 当前任务卡：修复 Android 播放链路

- **分支**：`feature/source-picker`
- **范围**：对齐 Kazumi Android 播放配置，修复 4K HEVC 初始化 Surface 和恢复进度 seek 竞态。
- **实现**：自动渲染器按 Android SDK 选择 `gpu-next` 或 `gpu`，保留 `mediacodec-copy`，关闭 SurfaceProducer 延后挂载路径，Android 恢复进度改为播放器和视频控制器初始化后再 seek。
- **代码提交**：`e44d50f`；发布构建提交 `e0c5aa1`。
- **发布**：`v1.1.13`，versionCode 119，下载地址 https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261228-v1.1.13
- **测试**：定向测试通过，全量 126 项通过、3 项跳过，静态分析仅保留项目既有 info。
- **验包**：ARM64、正式签名、包名、权限和回下载逐字节校验均通过。
- **SHA-256**：`7d63358e549e598584e552c71ff203bec9b6f96b560c8a9a837a6780ec704363`
- **验收状态**：未做真机验证，等待 vivo 新播放日志确认黑屏和首帧恢复情况。

# 星辰项目总览

## 项目目标
星辰是一个 Flutter Android 观影房间客户端，提供房间首页、登录注册、房间播放和网络连接诊断能力。

## 当前阶段
新应用持续开发与稳定性迭代。

## 应用架构边界
- `client/` 是当前正在开发的新应用，也是唯一正式构建和发布来源。
- 仓库根目录的 Flutter 应用是旧项目，仅保留作历史归档，不再作为新功能或 Release 来源。
- 新需求、版本号、签名、CI 和 GitHub Release 都只修改 `client/` 链路。

## 当前任务
[后台恢复图片 · 待真机验收](docs/handoff/current.md)

## 现行依据
- 协作工作架构：`docs/WORKING_ARCHITECTURE.md`
- 客户端入口：`client/lib/main.dart`
- 认证与 Socket.IO：`client/lib/auth_service.dart`
- Android 构建配置：`client/android/app/build.gradle.kts`
- 服务端核查记录：`docs/handoff/auth-20261224.md`
- 发布记录索引：[docs/releases/README.md](docs/releases/README.md)
- 决策记录索引：[docs/decisions/README.md](docs/decisions/README.md)

## 当前任务进展
- v1.0.31 已发布，包含回前台图片原位重试修复，待真机验证。
- v1.0.30 已发布，包含文件夹导入与自动匹配、标题栏精简、缺图恢复和片库年份分类稳定性修复。真机和授权网盘待验。

## 当前版本
- 应用名称：星辰
- Android 包名：`top.syncwe.xingchen`
- 版本：`1.0.31+39`（已发布）
- 真机与网络登录回归待验证
- 当前开发分支：`feature/source-picker`
- 最新 GitHub Release：[星辰客户端 v1.0.31](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.31)

## 已验证成果
- 登录、注册、找回密码使用真实 Socket.IO 接口
- 正式 APK 包含 Android 网络权限
- 应用名称、图标和包名已更新
- 网络日志悬浮窗支持展开、收起、拖动和清空
- `flutter analyze` 通过
- Widget tests 通过
- Release APK 已上传 GitHub，并完成下载校验值复核
- GitHub Actions 已用正式签名构建并校验 APK
- 网络日志只按 Socket.IO 生命周期显示连接状态，初始状态显示“待连接”
- Flutter Socket.IO 使用 WebSocket 传输，已验证服务端登录 ACK 可返回

## 里程碑
- [x] v1.0.31 从 2056985 发布，后台恢复补图，GitHub 回下载与本地 APK 逐字节一致。
- [x] v1.0.30 从 b1d1b79 发布，GitHub 回下载与本地 APK 逐字节一致。
- [x] 绑定网盘按作品编号和季集合并版本，普通挂载按视频文件及季集识别导入。
- [x] 两页标题栏已调整，窄屏及管理菜单交互测试通过。
- [x] 片库取图失败后支持备用图、延时补试和重连恢复。
- [x] 片库元数据按账号和房间隔离，后台刷新失败时保留上次显示的资料。
- [x] v1.0.29 从 b4fceb9 发布，GitHub 回下载逐字节一致。
- [x] 图片按作品及图片类型复用，播放卡保留已选封面，同一图片的并发请求合并。
- [x] v1.0.28 已发布并核对下载，构建提交 2f94b6a。
- [x] 从 main 的 ae52449 移植影片详情、作品资料、片源查找和版本设置。真机与真实房间验收待办。
- [x] v1.0.27 正式版基线为 343e243。
- [x] [RC7](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-rc-20261226-v1.0.23-rc.7) 首页和片库共用播放海报，已回下载验证。
- [x] [RC4](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-rc-20261225-v1.0.23-rc.4) 与 RC3 同签名，预发布回下载一致，正式 Latest 仍为 v1.0.22。
- [x] 已核对 RC3 基线 75a82ca 和接口。客户端阶段实现见唯一任务卡，提交 411b166、ab65388、b6b5cb3、64d17aa、5d5b411 待审。
- [x] [v1.0.23-rc.1](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-rc-20261225-v1.0.23-rc.1) 正式签名候选包已回下载核验，待真机测试。正式 Latest 保持 v1.0.22。
- [x] d5d1b2f 接入夸克扫码、按文件导入和首选版本。客户端双模式与本地服务端专项测试通过，待真机扫码验收。
- [x] 7516003 正式版默认关闭示例，房间影片搜索、直播分流和切房隔离通过双模式自动化测试。待真机验收。
- [x] 房间独立片源与片库隔离预览版 1.0.23-preview.3 已发布并回下载校验，待真机验收。
- [x] 统一片源列表与右上角添加菜单已发布 v1.0.23-preview.2，回下载校验通过，待真机验收
- [x] 片源选取、本机示例导入、片库搜索与直播入口已发布独立体验版并完成回下载校验，真实网盘导入与真机联调待完成
- [x] 已登录会话 DNS 备用入口与前台重试已随 v1.0.22 发布，待 5G 真机验收
- [x] v1.0.21+22 删房保留有效登录，服务端补丁和客户端本地联调通过，NAS 小测服已部署，客户端已发布，待真机验收
- [x] 区分已有自建房和当前入房状态，细化拒绝提示（已随 v1.0.21 发布）
- [x] 首页布局和底栏
- [x] 居中登录弹窗
- [x] 注册和找回密码真实接口
- [x] 星辰名称、图标和 Android 包名
- [x] 网络登录超时修复
- [x] 网络日志悬浮窗
- [x] 正式签名配置注入并完成 CI 构建
- [x] GitHub Actions 质量检查、签名构建和 Artifact 上传
- [x] 网络日志连接状态修复
- [x] Socket.IO 连接和登录超时修复
- [x] 首页区分登录与入房，记住账号支持回填和清除（组件测试）
- [x] v1.0.14 子会话打包并核对上一版签名证书
- [x] v1.0.14 正式发布及回下载校验，接入签名包自动上传
- [x] v1.0.15 房间加入、切换、创建、成员和播放状态同步，签名包自动上传及下载核验
- [x] v1.0.16 断线保留会话和房间、自动重试及灰点提示（模拟服务验证）
- [x] v1.0.17 复制房号、粘贴口令、切换失败保留输入及房间信息，正式发布及下载核验
- [x] v1.0.18 建房码、自定义房号、情侣房间及管理员删房入口，发布和下载核验
- [x] v1.0.19 修复键盘挤压房间首页，发布及下载核验
- [x] v1.0.20 自动登录和房间恢复通过模拟测试，签名 APK 已发布至 GitHub
- [ ] 实体机回归测试
- [ ] 生产服务地址和健康检查

## 当前风险和待决事项
- 当前版本已禁止无签名材料的 Release 构建，正式 keystore 保存在仓库外，GitHub Secrets 已配置
- 正式 keystore 需要离线备份，丢失后无法继续发布可升级版本
- 尚未完成实体 Android 设备上的登录、注册、断网恢复和升级测试
- 客户端仍使用小测入口 `https://xc-smoke.xzkb0703.xyz`
- `t3/six-stage-setup` 尚未合并到 `main`
- 服务端旧服 `syncwatch-server` 不在本项目整改范围内
- 根目录旧应用不参与当前新应用开发和发布

## 工作分支
- `main` 稳定可发布版本
- `develop` 集成验证版本
- `feature/*` 功能开发
- `fix/*` 缺陷修复
- `release/*` 发布候选版本

每个任务使用独立分支和任务卡。发布前必须记录版本、提交、APK 路径、校验值和验收结果。

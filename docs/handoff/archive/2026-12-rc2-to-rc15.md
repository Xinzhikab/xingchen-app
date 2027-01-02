# Kazumi 弹幕控件移植（rc.15）

- 负责人 Codex。按 `docs/workflows/third_party_player_migration.md` 和 `kazumi_danmaku_source_inventory.md` 执行。来源为 `/tmp/Kazumi` 的 `player_item_panel.dart`、`danmaku_destination_sheet.dart`、`danmaku_settings_sheet.dart` 和 `player_item.dart`。
- 已接入全屏弹幕输入、发送目标选择、显示开关、字体大小、不透明度、显示区域、行间距、停留时间和滚动/顶部/底部类型。弹幕画布监听动态 `DanmakuOption`，切房和销毁时释放监听器。
- 发送目标已写入 `destination` 字段，但当前服务端仍统一使用房间 `danmaku` 事件，因此“聊天室/视频弹幕”是协议适配，不是 Kazumi 远程弹幕源的完整移植。时间校准、屏蔽规则、中日文转换、弹幕源搜索暂未支持，界面不伪装这些入口。
- 验证：`flutter analyze --no-pub` 无错误，仅有既有 lint 提示。专项播放与弹幕相关测试 15 项通过，全量测试 113 项通过、3 项跳过。
- rc.15 已构建并上传。`top.syncwe.xingchen`、versionCode 70、INTERNET、arm64-v8a/armeabi-v7a/x86_64 已核对。APK SHA-256 为 `0ace845b5ed807fa1202636e56a1636cf5509e6282860bd9bc9895e0cfedb07d`，GitHub 回下载已 `cmp` 一致。下载地址：https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.15。移植工作流按用户要求不设置实体机验收和 Release 签名为门禁。

# Kazumi 详情运行接入（rc.2 待真机验收）

- 图片修复 3c24f99。客户端 publicBytes 读取公开样本 p480747492.jpg，img3、img9、img2 原先分别返回 403、418、403，使用星辰图片请求标识后三者均返回 JPEG。保留合法演员图，旧槽位只读磁盘，拒绝响应与磁盘未命中不再两秒补试。旧资料缺失的地址需重新匹配或刷新获取。
- 静态检查通过，专项 25 项通过，完整 108 项通过、3 跳过。[rc.2 验收包](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.47-rc.2) 构建号 56，包名、网络权限、三 ABI 与签名核验通过，回下载 cmp 一致。SHA-256 为 95f36c2595e41a5fa610cbc755e0f0eaa9e58a8cbeed5036b32971c5407e94bf。无 ADB 设备，下一步真机验证登录、片库海报、角色头像和联播。
- 负责人 Codex。Neon 对旧版的审查发现详情叠加、页签缺少内容。目标是让真实片库只走 Kazumi 详情入口，点开始观看再选集换源。
- 范围为 client 真实片库、收藏和观看历史入口。示例房间、服务端和 Bangumi 账号同步不在范围内。
- cfc3947 移除 WorkDetails。82f7ddc 将 SourceTab.openEntry 接入移动端适配的 InfoPage、BangumiInfoCardV 和 InfoTabView，保留原版模糊背景和五页切换，使用星辰播放底表。移除 lib 下与 third_party/kazumi 逐字节一致的未使用副本，原始源码和许可保留。运行代码已纳入分析。
- 验收证据为 client 下 flutter analyze --no-pub 通过，flutter test --no-pub -r expanded 106 通过、3 跳过。覆盖入口、单标题和评分、五页数据、320 宽双倍字号折叠、收藏及观看换源。折叠收藏按钮消失已修复。
- 本地验收包 ~/Downloads/xingchen-v1.0.47-rc.1.apk。执行 flutter build apk --release --no-pub --build-name=1.0.47-rc.1 --build-number=55，aapt 核对 top.syncwe.xingchen、55、INTERNET 和三 ABI，apksigner 验签与 1.0.46 一致，cmp 校验副本通过。SHA-256 为 d11efd39c6f427fc48405de15654d74794fa8e74c59fa81a3cad458be2dc51c2。
- 风险为吐槽和关联依赖实际输入，现有豆瓣资料通常没有这两项。测试截图字体缺失，不能判定真机视觉一致。ADB 未连接设备，待验证实体机、真实网络登录及房间联播。已按用户要求上传 [v1.0.47-rc.1 验收包](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.47-rc.1)，gh release download 回下载逐字节比对和 SHA-256 一致。正式版仍为 v1.0.46。

# Kazumi 详情运行接入（v1.0.45 已发布，外部验收待设备）

- Kazumi 原始 GPLv3 详情模块已复制到 `client/lib/kazumi/`。`WorkDetails` 运行页面已接入 Kazumi 风格资料卡，显示海报、标题、放送时间、评分、收藏和类型标签。
- 头部高度已收紧，修复详情页撑高导致片源页测试操作区不可见的问题。
- 核心接入提交 `fa84471`，高度修复 `f3de8bc`，发布提交 `a59ed3b`。`flutter analyze --no-pub` 通过，完整回归 104 通过、3 跳过。
- [v1.0.45+53 发布记录](../releases/v1.0.45-20261226.md) 已完成 GitHub Release 回下载校验。APK SHA-256 为 `71fb80babe27da94e6a0da0014dc364c77bec51a800a8cb3303e44de3928557c`。本地重新签名构建因缺少仓库外签名材料暂不重复执行。
- ADB 无实体设备，需真机确认 Kazumi 资料卡视觉、页签和房间联播。该项属于外部验收，不阻塞软件审查和测试完成。

# Kazumi GPLv3 详情页（v1.0.43 已发布，待真机验收）

- 用户明确要求直接复制 Kazumi 详情页。已保留 `lib/pages/info`、资料卡、角色/制作人员组件、Bangumi 模型、LICENSE 和 NOTICE 于 `client/third_party/kazumi/`。
- 星辰详情入口加入概览、吐槽、角色、关联和制作人员页签，星辰适配层继续负责房间播放、片源、收藏和本地资料。
- 核心接入提交 `5397b46`，发布提交 `1307f0d`。`flutter analyze --no-pub` 通过，完整回归 104 通过、3 跳过。
- [v1.0.43+51 发布记录](../releases/v1.0.43-20261226.md) 已完成签名、Manifest、GitHub Release 和回下载校验。APK SHA-256 为 `6749ae7864433460ca6e52a26bb547db57e9c8df80228b9d94b018b981c312db`。
- ADB 无实体设备，需真机确认 Kazumi 页签视觉、资料加载和房间联播。

# Fladder GPLv3 详情页（v1.0.42 已发布，待真机验收）

- 用户明确要求直接复制 Fladder 详情页代码并接受 GPLv3。已保留 Fladder 核心详情源码、LICENSE 和 NOTICE 于 `client/third_party/fladder/`。
- 星辰 `details.dart` 已改为深色 Fladder 风格，含大横图、底部渐变、悬浮胶囊操作栏、海报资料叠层和固定标题栏。星辰数据模型与播放协议仍由适配层负责。
- 核心适配提交 `6ceab03`，发布提交 `b9d97cb`。`flutter analyze --no-pub` 通过，完整回归 104 通过、3 跳过。
- [v1.0.42+50 发布记录](../releases/v1.0.42-20261226.md) 已完成签名、Manifest、GitHub Release 和回下载校验。APK SHA-256 为 `c60291469ac5f34d9b2573b305e4a5d21d087bd749890fdc421792b6043a50b6`。
- ADB 无实体设备，需真机确认视觉、横图裁切、资料滚动、操作栏和房间联播。

# Fladder 风格详情页（v1.0.40 已发布，待真机验收）

- 参考 DonutWare/Fladder 的移动详情页结构独立重写，未复制 GPLv3 源码或资源。核心改动 `477e237`，发布提交 `a683d23`。
- 详情页现在使用横图全屏背景、底部渐变、海报与标题叠加、固定标题收起栏。星辰现有本地资料、选集、换源、收藏、投票和房间播放逻辑保持不变。
- `flutter analyze --no-pub` 通过，完整回归 104 通过、3 跳过。
- [v1.0.40+48 发布记录](../releases/v1.0.40-20261226.md) 已完成 Manifest、签名、GitHub Release 和回下载校验。APK SHA-256 为 `1602e493f466b9091a80b727d46677ad708a77c7956004697335dceb4787d45d`。
- ADB 无实体设备，需真机确认横图裁切、渐变、滚动收起、无图回退和详情页操作。

# 客户端影视资料本地化（v1.0.39 已发布，待真机验收）

- 主会话沿用 `feature/source-picker`。核心提交 `87cc2b6`，发布提交 `60fb77c`。影视资料匹配、缓存、迁移和图片地址处理均在 `client/`，服务器不保存客户端刮削资料。
- `LocalMetadata` 使用 SQLite，按账号和房间隔离，迁移旧片库快照时仅保留展示资料，过滤播放直链、路径和会话字段。资料有效期 30 天，无匹配 3 天，失败退避 10 分钟，并发刮削上限 2。
- 豆瓣公开接口限制域名、重定向、图片白名单和响应大小。自动补充可在设置关闭，手动匹配和清除当前房间资料可用。
- 验证：`flutter analyze --no-pub` 通过，完整测试 104 通过、3 跳过。豆瓣冒烟测试《流浪地球》命中并返回海报、横图。
- [v1.0.39+47 发布记录](../releases/v1.0.39-20261226.md) 已完成 Manifest、签名、GitHub Release 和回下载校验。通用 APK SHA-256 为 `cc05cb8dd07b4c3261d84027e2c46341bca67263b8489d57b00429a526852d16`。
- 风险与下一步：ADB 无实体设备，需真机验证公开豆瓣请求、海报渲染、离线重开、登录和房间联播。豆瓣免 Key 接口存在限流和变更风险，客户端保留片源资料、TMDB 和文字占位回退。

# 电影与剧集详情重构（已发布，待真机验收）

- 主会话沿用 feature/source-picker。参考 [Findroid 手机详情](https://github.com/jarnedemeulemeester/findroid/tree/8bb21834948056e09228d1309c7463be1e73d3b5/app/phone/src/main/java/dev/jdtech/jellyfin/presentation/film) 的布局和交互，在 client/ 独立实现。复用星辰 Artwork、WorkSummary、选集与权限逻辑，不改服务端、播放内核或首页。
- 0dff934、46ad2fd 实现收起后固定片名与导航、海报和评分、换源和进度展示、演员横栏、列表与网格选集。修正切集进度及返回按钮中文标签。模拟渲染检查无图布局，详情相关 8 项通过，覆盖 320 宽、横屏、双倍字号、缺集、版本、收藏和投票权限。
- [v1.0.38+46](../releases/v1.0.38-20261226.md) 已发布并回下载校验，静态检查通过，99 通过、3 跳过。ADB 无设备，下一步验收真实海报、滚动、登录及房间联播。网盘原片复测仍待完成。

# 网盘播放诊断（服务端校验已部署，待原片复测）

- 主会话沿用本卡。用户要求修复服务器。北京时间 12 月 27 日 02:25:00 出现 fs-link / ORIGIN_NOT_ALLOWED，02:25:55 客户端报解析失败。拒绝日志按资源限频 60 秒，无法确定对应关系和实际被拒域名。
- d532fa4 只更新星辰小测服信令服务的夸克下载节点校验，增加脱敏校验成功事件。未改旧服、数据库、客户端及分发方式。备份、适用边界与回滚见 [补丁记录](../../server-patches/quark-origin/README.md)。
- 同版本隔离测试原版 217/219，修改后 219/219。北京时间 02:53 重启后容器健康，文件摘要匹配，两个公网管理入口 200，容器内合成轮换节点通过。真实被拒节点可能不符合本规则，下一步复播原片，对照成功、拒绝和视频加载日志验证。

## 客户端全局悬浮窗


- 主会话沿用 feature/source-picker 播放任务卡。为定位网盘持续缓冲，f38b7c1 将网络悬浮窗上移到应用导航层，覆盖 App 内各页、弹窗与横竖屏播放。支持拖动、分栏清空和单独复制视频日志。仅改 client，不改服务端，不申请系统悬浮窗权限。
- 视频加载页保留最近 120 条内存记录，包含解析、内核、耗时、缓冲、进度、重试与失败类别。仅从明确错误提取 HTTP 状态，不记录原始地址、请求头或异常文本。MPV 首帧回调仅代表插件事件。顺带修复窄屏首页快捷卡文字溢出。
- 静态检查通过，默认测试 98 通过、3 跳过，验证新路由、弹窗、播放页、旋转、拖动、清空隔离、复制和异常脱敏。[v1.0.37+45](../releases/v1.0.37-20261226.md) 已发布并通过下载校验，ADB 无设备。下一步用真实网盘确认缓冲时日志、横屏触控和复制结果。

## 横竖屏播放页与网盘播放基线

- rc.14 待真机验收，负责人 Codex。扩大海报磁盘缓存到 1500 项并保留旧 DefaultCacheManager 回读，展示元数据保留原 poster/backdrop 回退，元数据调度完成后释放 `_scheduled`，海报失败候选允许后续重试，片库 Artwork key 不再随候选列表变化。全量测试 113 项通过、3 项跳过。版本 `1.0.47+69`。


- rc.13 待真机验收，负责人 Codex。全屏顶栏补齐 Kazumi 风格的“输入弹幕”和“弹幕设置”入口。输入调用现有 Socket 弹幕发送，设置面板支持显示/隐藏弹幕。版本 `1.0.47+68`，播放与面板专项通过。


- rc.12 待真机验收，负责人 Codex。切集时先让旧 MPV `Video` 卸载，再延后一帧释放旧 `SurfaceProducer`，新 `Video` 使用独立 `ValueKey`，避免新旧原生 surface 同帧替换造成白雾。MPV Video 禁止后台静默暂停，回前台执行房间同步。版本 `1.0.47+67`，播放专项通过，待 Android 真机连续切集和 4K 验证。


- rc.11 待真机验收，负责人 Codex。修复 Neon 指出的弹幕 P0：DanmakuScreen 保持挂载并用 pause/resume 控制开关，首帧后消费新消息，改用客户端单调序号避免 80 条滑窗卡死，切房/登出清空弹幕，聊天按 roomId 过滤，danmaku 事件补 generation/roomId/_changing 校验。版本 `1.0.47+66`，提交 `3333ede`，专项 15 项和全量 113 项通过、3 项跳过。


- rc.10 待真机验收，负责人 Codex。切集/切源时使用纯黑遮罩，弹幕画布改为不透明合成，加入 Kazumi 风格全屏弹幕开关。完整回归 113 通过、3 跳过。[rc.10+65](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.10) 已校验 APK，SHA-256 39f124b72de97f57126a485af8b24ec195fd7afc591c743af2f21358733d0cb5。无 ADB 设备，下一步验证偶发白雾、弹幕显示、4K 出画与联播。


- rc.9 待真机验收，负责人 Codex。移植 Kazumi 的 canvas_danmaku 控件，竖屏侧栏改为聊天/选集，聊天接入服务端 danmaku 事件。固定上下滑动音量/亮度 HUD 高度，避免全屏约束拉伸。完整回归 113 通过、3 跳过。[rc.9+64](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.9) 已校验 APK，SHA-256 8061cabd49526616ee7e55fc6284f4cc1f106a28336372bf7fe22dc88e0f87a7。无 ADB 设备，下一步验证弹幕显示、登录、4K 出画与联播。


- rc.7 待真机验收，负责人 Codex。恢复旧版 MPV 优先顺序，Android 网盘先用 MPV，仅在 MPV 初始化失败时切系统播放器，避免系统播放器 4K 假就绪后缓冲为 0 并在 24 秒误重试。静态检查通过，完整回归 113 通过、3 跳过。[rc.7+61](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.7) 已核对包名、版本、网络权限、三 ABI、签名和回下载字节，SHA-256 e355e233b83c3321f27a6867e05aaed9a0a7928ad71c2df5ea24aeb9338fc83d。无 ADB 设备，下一步验证登录、原 4K 片源续播、出画与联播。


- rc.6 待真机验收，负责人 Codex。修复异步 MPV 定位和切片源后的旧同步回调，缓冲期间停止本地观看记录和播放时长上报，MPV 网络超时由 5 秒调为 30 秒。静态检查通过，完整回归 113 通过、3 跳过。[rc.6+60](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261227-v1.0.47-rc.6) 已核对包名、版本、网络权限、三 ABI、签名和回下载字节，SHA-256 3a7a22252875f91daee956b2af80ec6b4dc796d0d799b30a351e7a70f314a54e。无 ADB 设备，下一步验证登录、原 4K 片源续播、出画与联播。

- rc.5 待真机验收，负责人 Codex。修复 client 网盘续播从 27:31 回到片头及缓冲误超时，保留非网盘与联播行为，不改服务端。交付 APK，模拟验证回退纠正、慢缓冲和重试上限，原片需真机验证。
- 3852e3a 让 MPV 打开时使用续播位置，持续回退纠正一次并保护记录。网盘每 24 秒检查增长，连续缓冲上限 90 秒。静态检查通过，播放专项 13 通过，完整 113 通过、3 跳过。[rc.5+59](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.47-rc.5) 已核对包名、版本、网络权限、三 ABI、签名和回下载字节，SHA-256 127b8e26ab3c994bf9a6e198712a6802e1a537e5388b82d9ea36efa48a49ee48。无 ADB 设备，下一步验证登录、原 4K 片源 27:31 续播、出画与联播。
- rc.4 待真机验收，负责人 Codex。目标为先删除旧播放页再接入 Kazumi 组件。范围为 client 播放界面及手势，保留星辰联播和内核，不改服务端。交付验收 APK，检查旋转、选集、手势、权限和原 4K 片源。89d659d 已删除旧界面，63d91c7 接入 Kazumi 布局、控制栏、侧栏、手势和进度条。静态检查通过，完整回归 112 通过、3 跳过。已核对 top.syncwe.xingchen、构建号 58、INTERNET、三 ABI 和签名。[rc.4 验收包](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.47-rc.4) 回下载 cmp 一致，SHA-256 acfe672b8c6df2b45d12a565d61d6e1f0d01aad0347df32e9da6e0b31fcc6284。无 ADB 设备，模拟平台无法证明真机出画，下一步验证网络登录、原 4K 片源画面、起点、倍速和多人联播。

- rc.3 待真机验收。负责人 Codex。用户反馈 4K 黑屏、加载后跳到 12 秒及疑似倍速。5010b26 仅调整 client 播放器与测试，服务端不变。Android 网盘默认系统原生显示，初始化失败或停滞切换一次，保留手动切换。MPV Android 回调只表示输出尺寸已设置。单人可控网盘点播保留加载前位置，单人手动选片按 1×，记录房间及内核速度，多人仍同步。
- 静态检查通过，111 项通过、3 项跳过，覆盖加载期间时钟前进 12 秒、单人和多人、拖动、倍速和回退。[rc.3+57](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261226-v1.0.47-rc.3) 已核对 Manifest、三 ABI、签名和回下载字节，SHA-256 为 0634f6fd67ad41f381f3f6e43fa3bd246a519e52490edf87ece5f3e322b1c83c。无 ADB 设备，下一步真机登录并在原 4K 片源复核画面、起点、倍速和多人联播。

- 主会话沿用本卡。da142af 修复点播持续增加缓存却不播放时无限延后恢复，以及无时长直播误判结束。前台连续缓冲上限每次 36 秒，无增长时沿用 12 秒检测。自动重试一次后仍卡住则提供手动重试，暂停时隐藏缓冲提示。范围仅 client 播放器与测试。
- 静态检查通过，播放专项 7 通过，全量 94 通过、2 跳过。已随 v1.0.36 发布。ADB 无设备，尚不能确定原片源无法起播的原因。用户已确认所有网盘视频均持续缓冲。
- 主会话沿用本卡，参考 v3.6.9 和 v3.8.22 的 lib/screens/room.dart。1d8f0ae 在 client/ 对网盘直链使用 media_kit/libmpv 和 64 MiB 缓冲，初始化失败或持续停滞时改用系统内核，顶栏支持手动切换。直播与非网盘片源沿用原播放器。未改服务端或旧版，未向网盘传房间凭据。
- 在 Linux 无界面模式通过本地生成的 H.264/AAC 片和临时 HTTPS 服务验证 206、起播、进度、暂停与跳转。全量 97 通过、2 跳过。收紧授权直链识别后静态检查、9 项专项与调试 APK 构建通过，APK 含三种 ABI 的 libmpv.so。[v1.0.36+44](../releases/v1.0.36-20261226.md) 已发布，通用包 101.1 MB，签名及回下载校验通过。ADB 无设备，下一步用真实网盘验证 Android 首帧、声音、切集以及回退。

## 缓冲同步修复记录


- 主会话继续沿用本卡。对照 [SyncWatch 时钟同步](https://github.com/xuange6610/SyncWatch/blob/fc6409ab47994581b9051a79d13101de2b9edd20/public/js/app.js#L8925-L8937) 和 [停滞判断](https://github.com/xuange6610/SyncWatch/blob/fc6409ab47994581b9051a79d13101de2b9edd20/public/js/media-network-recovery.js)，在 client/ 保留原生播放器与现有服务端协议。33b820f 修复缓冲中两次时钟广播引发两次定位的问题，测试实测降为零。本机进度前进后恢复同步，主动拖动和暂停仍生效。缓冲增长时延后重试，区分解析、加载、数据读取和解码错误，隐藏临时地址。
- 静态检查通过，播放专项 6 通过，全量 93 通过、2 跳过。[v1.0.35+43](../releases/v1.0.35-20261226.md) 已发布并校验下载。后续发布脚本默认只构建通用 APK，SPLIT_PER_ABI=1 可追加分架构构建。ADB 无设备，模拟测试无法确认原片源根因。下一步用原片源核对提示、首帧、声音、进度和房间同步。

## 前两轮修复

- v1.0.33 用户反馈播放黑屏。主会话沿用本卡，提交 475730b。模拟测试复现横竖屏切换销毁显示组件，修复后保留同一组件。统一识别 playing 和 isPlaying，切换前等待释放旧播放器，增加缓冲及无视频尺寸提示。Android 顶栏电视按钮可切换原生显示和默认纹理，点播在房间版本未变化时恢复原进度。
- flutter analyze --no-pub 通过，flutter test --no-pub 90 通过、2 跳过。模拟平台无法确认第一帧实际渲染，插件对 Android 原生视图有已知兼容性提醒，仅作手动备选。ADB 无设备。待真机验证原片源首帧、声音、进度、旋转和切换显示。

- 用户补充无声且进度不动。c99f1fc 跳过起播时相同位置的定位。播放器已初始化且房间播放中，前台连续 12 秒进度不动时重新解析一次，再次停滞显示手动重试。暂停、后台、无时长直播不进行停滞恢复。模拟平台复现停滞时旧代码无恢复，修复后覆盖自动、手动重试及正常推进。静态检查通过，91 通过、2 跳过。两轮修复已随 [v1.0.34+42](../releases/v1.0.34-20261226.md) 发布并通过回下载校验，待真机使用原片源验证声音和进度，尚未确认实际停滞原因。

## v1.0.33 基线

- 负责人为主会话，沿用 feature/source-picker。目标是让手机竖屏方便选集，让横屏优先展示视频。范围为 client 播放页、房间同步界面和 Android 系统栏，不改服务端、首页和片源协议。
- 交付提交 14309ee。竖屏显示视频与选集、房间成员，横屏使用可隐藏的控制层和右侧选集面板。支持按季按段浏览、网格与列表切换、定位当前集、同集切版本和下一集。直播显示频道，成员沿用跟随播放和投票权限。Android 11 及以上通过窗口接口隐藏和恢复系统栏。
- 验收覆盖旋转保留同一播放器、返回关闭横屏面板、续播、暂停、拖动、换集、直播和成员投票。flutter analyze --no-pub 无问题。flutter test --no-pub 默认 89 通过、2 跳过，带 --dart-define=XINGCHEN_SOURCE_PREVIEW=true 时 90 通过、1 跳过。
- flutter build apk --debug --no-pub 成功，产物为 client/build/app/outputs/flutter-apk/app-debug.apk。包名 top.syncwe.xingchen，版本 1.0.32+40，含 INTERNET 权限和三种 ABI，173572877 字节。SHA-256 为 5e43f40c3737cc1059e614269077b2780b30cec6195f8416903c592495005a37。构建提示现有 package_info_plus 依赖需迁移 Kotlin 插件，未影响本次构建。
- ADB 无设备。下一步验证实体机进出横屏、系统栏恢复和登录后实际点播及直播。正式包已发布并通过回下载校验，见 [v1.0.33+41](../releases/v1.0.33-20261226.md)。

# 重连成功后图片消失（待验收）

- 主会话沿用 feature/source-picker，修复重新连接同一房间时海报与继续观看从正常图片退回占位图。范围为 client 图片组件与请求缓存，不改服务端或账号权限。验收包括连续重连、切房隔离和旧请求迟到。修复前同一房间切换连接代次时两张图片均回退到占位图。提交 55f92c1 在新连接授权相同图片后保留已有内容，并按连接代次隔离正在读取的房间图片。
- 静态检查通过，图片专项 19 项通过，默认配置 86 通过、2 跳过，预览配置 87 通过、1 跳过。连续模拟三次重连未出现占位或额外读取。ADB 无设备，下一步真机反复切后台并等待重连成功后验收。已随 v1.0.32 发布。

- 2026-12-26 按用户要求从 client/ 的 caa8eb6 发布 [v1.0.32+40 正式版](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261226-v1.0.32/xingchen-v1.0.32.apk)，含本机收藏和重连保图。包名 top.syncwe.xingchen、INTERNET、三种 ABI、与 v1.0.31 同签名均核实。GitHub Latest 已确认，回下载与 ~/Downloads/xingchen-v1.0.32.apk 逐字节一致，58175048 字节，SHA-256 90d6afa6359f36d7ca191eb1aafb28eef46d7c95f8e43c4db414083586023086。真机登录、后台重连及重启后收藏待验。

# 本机收藏（待验收）

- 主会话沿用 feature/source-picker。目标是片库、详情和个人页统一读取本机收藏，不调用服务器收藏接口。保留原有本机键和账号房间隔离，不修改服务器记录。交付客户端与测试，验收覆盖重开、取消、切房和离线使用。实现 c5c1eac。沿用 library.local 存储，不迁移或删除服务端收藏，只显示当前房间可见片目。搜索收藏时不请求网络片源。资料和观看历史沿用原接口。
- 静态分析通过，收藏相关测试 22 项通过，默认配置 82 通过、2 跳过，预览配置 83 通过、1 跳过。当前 ADB 无设备，下一步真机核验重新启动、离线与切房。已随 v1.0.32 发布。

# 后台恢复图片（待验收）

- 主会话在 feature/source-picker 修复 1c37a13，App 回到前台时通知图片缓存立即重试，保留已显示海报和背景图。静态检查通过，默认 80 通过、2 跳过，专项 15 项通过。ADB 无设备，真机后台恢复和登录仍待验。
- 已从 client/ 的 2056985 发布 [v1.0.31+39 正式版](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261226-v1.0.31/xingchen-v1.0.31.apk)，包名 top.syncwe.xingchen，签名与上一版一致，三 ABI、INTERNET、GitHub Latest 和回下载逐字节一致已核实，58175044 字节，SHA-256 73b1e36f33946de0ffd5c7810b6740a003197b6690698710098fcac5e037ec55。

# 文件夹导入与自动匹配（待验收）

- 主会话沿用 feature/source-picker。目标是从片源浏览页按文件夹导入，复用已有授权、目录分页、作品匹配与单文件导入接口。不改服务器、定时扫描或授权。交付客户端及测试。
- 验收包含子目录、分页、同集多版本、重复跳过、确认前无写入、失败和切房中止。实现 15e46d9。按目录递归读取授权引用，绑定网盘按 group、季、集归并同目录版本，复用 workSearch、房主 TMDB lookup 和 driveAdd，按作品补充资料。普通 OpenList 挂载筛选视频和 SxxExx，未生成虚构作品 ID。保留单文件导入。
- 静态分析通过，模拟目录及网盘测试 16 项通过，默认配置 78 通过、2 跳过，预览配置 79 通过、1 跳过。ADB 无设备，真机登录未验。待在授权网盘验证服务端命名过滤、TMDB 权限、长目录引用有效期和片库同步。

- 2026-12-26 按用户要求从 client/ 的 b1d1b79 构建并上传 [v1.0.30+38 正式版](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261226-v1.0.30/xingchen-v1.0.30.apk)。含下列标题栏、取图恢复与副标题修复。包名 top.syncwe.xingchen，INTERNET、三种 ABI、与上版同签名均已核实。GitHub Latest 已确认，回下载与 ~/Downloads/xingchen-v1.0.30.apk 逐字节一致，58175044 字节，SHA-256 911eebb5a9ab02e7f27c4f9f320408841614466fce0b90ee700bbdf254a8bba9。

# 片库和片源标题栏（待验收）

- 主会话在 feature/source-picker 移除两页右上角房间标识，保留收藏、添加和管理操作。不改房间首页或导入确认信息。交付客户端与回归测试，验收覆盖窄屏、成员和管理视角。原房间菜单改为片源管理按钮，预览切房使用独立图标。
- 静态检查通过，相关用例默认 17 通过、2 跳过，预览 15 通过、1 跳过。尚未打包，待真机确认间距。

# 片库图片恢复（待验收）

- 主会话沿用 feature/source-picker。用户截图显示资料已到，继续观看和海报仍显示占位。修复 client/ 取图失败恢复及备用图选择，不改服务端。验收覆盖请求合并、切换与重连、成功后不换图。实现 a06dfca，首次失败尝试其他图源，全失败后 2 秒补试一次，重连和收到新增图片信息时再取缺图。
- 静态检查通过，图片和播放卡专项 13 项通过，默认 71 通过、2 跳过，预览 72 通过、1 跳过。未打包。ADB 无设备，下一步核对截图中作品实际返回的图片和真机显示。

# 片库副标题跳变（待验收）

- 主会话在 feature/source-picker 修复切页返回先显示剧集再变为年份与分类的问题。交付 client/ 片库展示逻辑和切页测试，不改服务端、图片缓存或播放。
- 验收检查首帧、刷新失败和跨房间隔离。基线 1eba6e5，修复 cd51574。主页面保留当前房间的作品资料和本机纠正，刷新期间继续使用。新作品等待首次查询时预留副标题行，查询无结果时按文件分类。
- 静态检查和 3 项切页专项测试通过，默认配置 67 通过、2 跳过，预览配置 68 通过、1 跳过。当前 ADB 无设备，下一步真机弱网切页复测。未打包。

# 统一图片缓存（待验收）

- 主会话沿用 feature/source-picker。v1.0.28 详情页可能先闪占位图，服务端图片在播放卡和详情页使用不同缓存键。目标是统一 client/ 首页、片库、详情的图片读写，交付实现及测试，不改服务端和播放控制。
- 验收包括同作品跨集复用、顺序回退、并发合并、账号与房间隔离、错误恢复。实现 fff5209。公开图片沿用 URL 缓存，服务端图片使用含账号、服务、房间、房主、作品、图片类型的新键，不读取缺少隔离信息的旧键。升级后部分图会重新获取一次。
- 内存中保留最多 128 项、16 MiB 的压缩图片，Flutter 解码缓存另计。主图与备用图串行加载，已显示的播放卡封面按文件保留。坏图清理后重试一次。
- 静态检查通过，缓存和播放卡专项 9 项通过，默认配置 64 通过、2 跳过，预览配置 65 通过、1 跳过。ADB 无设备，下一步真机验证弱网、冷启动与详情页往返。实体机登录未验，按用户要求直接上传。
- 2026-12-26 已从 client/ 的 b4fceb9 构建 [v1.0.29+37 正式版](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261226-v1.0.29/xingchen-v1.0.29.apk)，未开启预览。包名 top.syncwe.xingchen，INTERNET 和三种 ABI 已核对，与 v1.0.28 同签名。GitHub Latest 已确认，回下载与 ~/Downloads/xingchen-v1.0.29.apk 逐字节相同，57994748 字节，SHA-256 a37fa394dbe43c29510b4d1a941b20ac042cc09fb07baf8e61fb782fd545086b。

# 片库详情页迁移（待验收）

- 负责人为主会话，沿用 feature/source-picker。目标是把 main 根目录旧版房间详情页迁入 client/，修复电影缺标题和重复版本列表。交付页面、资料与设置组件及交互测试，不改旧工程、服务端或夸克授权。
- 验收覆盖电影、剧集、切季分页、换源、资料和房间权限。从 main 的 ae52449 读取旧版 library_room_detail、library_work_info、library_settings 和 source_discovery，在 68c04d2 上提交 bfb4273。
- 电影和剧集共用头部，支持分享、收藏、演员和简介、每页 24 集、缺集与特别篇、房间及个人进度、换源和版本设置。保留新客户端待播与本机纠正。网络候选沿用旧版查看模式，实际播放使用现有片库搜索。切换版本仅在当前详情页记忆。
- 静态检查通过，playback_test 的 7 项测试通过，默认配置 56 通过、2 跳过，预览配置 57 通过、1 跳过。Android 的 :app:compileReleaseKotlin 离线编译通过。
- 风险与下一步为 ADB 无设备，需真机对照旧版、验证登录、图片权限、分享面板、多人投票和管理操作。用户要求直接打包上传，真机和联网登录未验。
- 2026-12-26 从 client/ 的 2f94b6a 构建 [v1.0.28+36 正式版](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261226-v1.0.28/xingchen-v1.0.28.apk)，未开启预览。包名 top.syncwe.xingchen，INTERNET 与三种 ABI 已核对，与 v1.0.27 同签名。GitHub Latest 已确认，回下载与 ~/Downloads/xingchen-v1.0.28.apk 逐字节相同，57994744 字节，SHA-256 431322b714ce7539ae80f9e4f14629e7c2de7b09bd5b43bd9ab3f7f27d4bfa92。

## 2026-12-26 RC7 播放海报测试包

- client/ 3dd1eed 接续 RC5 标签与 RC6 图片缓存。首页匹配当前播放，继续看保留同作品已加载的图片。静态检查通过，默认 51 通过 2 跳过，预览 52 通过 1 跳过。
- [APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-rc-20261226-v1.0.23-rc.7/xingchen-v1.0.23-rc.7.apk) 1.0.23-rc.7+30，包名、网络权限、三种 ABI 及 RC6 同签名已核实。回下载逐字节一致，57109056 字节，SHA-256 354a905e1ada02aee61ce6c14223fd41edf8701fb25ae19e2e2466ad243cb9e3。Latest 保持 v1.0.22。
- ADB 无设备，待手机覆盖安装、联网登录、切片与往返片库验证海报。

## 2026-12-25 RC4 测试包交付

- 工作流结束后按用户要求继续打包，沿用用户自行真机验收的候选包流程。仅从 client/ 提交 7e0fa8c 构建，未开启预览。静态分析通过，默认 50 通过 2 跳过，预览 51 通过 1 跳过。package_info_plus 提示未来 Kotlin 兼容性警告。
- [GitHub 预发布 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-rc-20261225-v1.0.23-rc.4/xingchen-v1.0.23-rc.4.apk) 与 ~/Downloads/xingchen-v1.0.23-rc.4.apk 逐字节一致，56,321,968 字节，SHA-256 e2f32007a8312bd69a125546aa55ff1566851e555caf94c52d830c71b5718be2。正式 Latest 保持 v1.0.22。
- aapt 核实 top.syncwe.xingchen、1.0.23-rc.4+27、INTERNET、三种 ABI。apksigner 核实与 RC3 同证书。ADB 无设备，覆盖安装、网络登录、真实解码、双机同步与授权片源仍待实测。夸克设备超限继续暂缓。

## 前期工作流记录

唯一负责人为本任务 Kettu 主 Agent。目标是在 client/ 交付可实际观看的房间和独立个人页。当前按 A–F 实施。

### 执行证据（本工作树）

- A 411b166 已接入我的、当前房间历史与收藏、设置、连接状态与重试、按账号续播偏好、安装版本和定向清缓存。flutter pub add --offline，默认测试 41 通过 2 跳过，新增 profile_test.dart 320×568 往返及偏好重载与账号隔离 2 项通过。真机重启待测。

- B–D 详情、投票与播放器接线后，修复首选标识缺失与强类型集合归并错误，flutter test --no-pub test/playback_test.dart test/room_drive_test.dart test/room_test.dart 13 项通过。隔离附件 test/library-http.test.js 定向 13 项通过（模拟上游）。将 client/tool/rc3-sync.cjs 拼到隔离副本 test/integration.test.js 后运行 node --test --test-name-pattern=RC3，双 WebSocket 使用合成账号、自动同意投票与占位媒体，权限、队列、暂停、拖动、1.5 倍、换集、切房通过，9 对服务端同时间戳偏差 0 秒，重连单次 48.7 ms。未测真实解码或设备间偏差。

- B–D 客户端提交 b6b5cb3。E–F 复用已配置 OpenList 挂载与规则，不请求额外扫码。房主导入后自动 enrich，海报按槽读取，按名称和年份纠正仅覆盖本机显示。Kazumi Plus 分集触发授权规则检索，Kazumi/TVBox 候选经 rulePlay 后投票，IPTV 通过 providers/catalog。默认 45 通过 2 跳过，新增 providers_test.dart 2 项通过。隔离副本 node --test test/{library-links,provider-b2,kazumi-plus,source-http-v2}.test.js 17 项通过，均为本地协议测试。未证实迅雷、UC 独立官方 Android 授权，未实测挂载、直播及外部上游。房间级重绑错误作品 ID 超出现有 metadata 接口能力。

### 当前复测

- client/flutter analyze --no-pub 通过，No issues found。
- client/flutter test --no-pub -r expanded 50 通过、2 跳过。
- client/flutter test --no-pub -r expanded --dart-define=XINGCHEN_SOURCE_PREVIEW=true 51 通过、1 跳过。
- 2026-12-25 复核 PATH 中 Flutter 和 adb 均可执行。`adb devices -l` 只有表头，没有连接设备，因此 Android 实机验收当前因无设备而阻塞。未以模拟结果代替。
- 伪播放器测试覆盖续播开关、暂停、seek、屏幕尺寸切换、切集与资源释放。双连接本地合成素材验证 9 对同步快照服务端位置差 0 秒，重连样本 48.7 ms。这些没有验证 Android 解码和两设备画面偏差。
- 附件隔离协议测试 17 项通过，providers_test.dart 2 项通过。真实外部上游、挂载、直播待验。
- 工作流软件阶段 adb 未发现设备。当时没有 APK、生产服务、推送或 Release 操作。
- 本步提交 411b166、ab65388、b6b5cb3、64d17aa、5d5b411。模块证据和风险见下。

## 模块完成度与复审点

- A 我的和设置已实现。账户隔离、窄屏和缓存键边界已有模拟测试。真实强停恢复、切换用户端到端待验。
- B 详情含季集版本选择、导入元数据、收藏和匹配纠正。纠正只改变本机显示。真实挂载和房间同步待验。
- C 播放功能已接线并用伪播放器测试。实际媒体解码、Android 容器兼容性、真机首帧和横竖屏仍待设备。
- D 同步以隔离服务端双连接合成媒体验证过权限、投票、seek、倍速、换集、断线恢复和切房。未做真实网络双设备。
- E 复用 TMDB enrich/artwork API。当前没有房间匹配纠正写入接口。迅雷、UC 走已有 OpenList 挂载，未证实独立 OAuth 或真实授权。
- F Kazumi Plus 自身不提供播放地址。Kazumi/TVBox 需要已启用规则且授权搜索。IPTV 需要可发现的公开许可 provider。没有上游时不会出现伪播放源。
- 审查请重点核验播放器自动播时的客户端本地播放命令、后端推进方式、长时间同步以及实际 Android 网络响应与格式。
- 后续真机验收安排为取得 Android 设备后安装候选包，验证登录/切账号/强停重启、已授权片库导入、实际首帧、暂停、seek、横竖屏、切集和断网恢复。工作流软件阶段无设备，尚未执行。
- 外部 provider 验收安排在隔离非生产服务与有授权的挂载上逐项核验 OpenList browse/import/resolve，再以真实已启用规则验证 Kazumi/TVBox 搜索、分集和解析，并核验后端可发现的许可 IPTV provider。缺 capability、许可或授权时记录 provider 和具体响应，不绕过授权、不计通过。
- 双设备验收安排使用两台已登录 Android 客户端和隔离房间，分别验证房主/成员权限、进度、倍速、换集、断网恢复和切房无串播，记录同时间戳位置差和恢复耗时。当前只有合成账号的双 Socket 协议证据。
- 以上真机、provider 上游和双设备事项等待测试设备、隔离服务端点及外部授权，均保持待验，不接触生产房间。
- `client/scripts/rc3_final_gate.sh --software-only` 可复现完成软件门禁并以 0 退出，输出 `SOFTWARE-ONLY PASS`。不带参数仍在无设备时以 2 阻塞，保留实体机门禁。
- 软件门禁执行证据，本轮默认模式 50 通过、2 跳过，预览模式 51 通过、1 跳过，Flutter analyze 无问题。设备门禁执行证据，`adb devices -l` 只有表头。
- 本轮再次执行 `bash -n client/scripts/rc3_final_gate.sh && client/scripts/rc3_final_gate.sh --software-only`，软件门禁通过，默认 50 通过/2 跳过，预览 51 通过/1 跳过。环境核对显示 SDK 只有 build-tools/platform-tools/platforms，没有 emulator 或 system-images，`/dev/kvm` 也不存在，无法在本机补造 Android 模拟器证据。

## 基线与边界

- git worktree list 和 git status 核实 kettu/rc3-p0-p1-p2 与 feature/source-picker 起点均为 75a82ca。主树 PROJECT.md 与本卡有未提交交接，仅只读核对，集成时保留 RC2、RC3 历史。主树记载 RC3 版本码 26、默认测试通过 41 项，属于历史记录。
- 仅排除夸克设备数超限诊断和修复，旧卡重复扫码安排失效。保留正常绑定，复用已有授权。不操作 syncwatch-server，不改生产、不推送、不发布、不跑自动上传脚本。日志与截图排除凭据和签名地址。测试素材仅用于验证。
- 保留 preview.3 手机房间首页与房间、片库、片源、我的顺序。source_list.dart 和 room_drive.dart 保持统一列表、右上角加号分网盘/网络/直播、本地缓存、手动静默刷新。验收切页和返回零自动请求、无加载条。

## 执行与通过条件（客户端文件相对 client/lib）

1. **A 独立 P0**。main.dart 第四项登录后只有退出。新增 profile_page.dart、settings_page.dart，复用 auth_service.dart 登录、changeRoom、logout 和 room_dialog.dart。抽取 sources.dart 的个人 history、favorites 和 favorite 请求。展示账号、我的房间、历史、收藏并支持跳转和退出。用 shared_preferences 按服务器和账号保存续播等偏好并接入 C，复用连接状态与手动重试做诊断，读取安装包版本。drive_cache.dart 只清当前范围可重建缓存。测未登录、设置返回、切账号、换房、重启和清缓存，检查登录及房间保留、无串号、偏好实际影响续播。
2. **B 片库 P0**。复用 room_drive.dart 的 canBrowse、driveBrowse 分页和 driveAdd，核对 drivePairing 和房主 TMDB 权限。library_entry.dart 按作品、季集与文件标识归并。将 sources.dart 的 openEntry 拆成电影、剧集独立页。用已授权目录验证选片、导入、匹配、重复导入、多版本刷新、失效版本重选、元数据、收藏、选季选集和成员可见性。授权不可用时用受控数据继续，单列真实网盘欠测。
3. **C 播放 P0，依赖 B**。client/pubspec.yaml 尚无视频引擎，接入 video_player 或兼容实现。新增房间播放控制器和视图，接 main.dart 大卡。核对 resolve-version、openlist-playback、queue-action 和 select-file，按需取临时播放地址。按账号、房间、作品和集记进度，房间已有播放时遵从房间状态。用受控电影和两集验证待播不抢播、立即播放首帧与进度前进、暂停、拖动、横竖屏、切集、续播、失败重试及退出释放。
4. **D 同步 P1，依赖 C**。auth_service.dart 和 room.dart 已收 playback-state。对照本地附件 src/server.js 补 playback-command、playback-progress、playback-ended 和 playback-sync 收发及 ACK。按控制权限和 generation、revision、operationId 防越权、回声和迟到响应。隔离房主与成员两连接测控制及拒绝、进度差、倍速、换集、断线重入取快照和切房无串播，记录恢复耗时。
5. **E 元数据与网盘 P1，依赖 B**。对照 source-v2/library-metadata.js、providers.js 和 room-drive.js 补海报回退、自动刮削和手动纠错。测同名异年与重扫保留。先核迅雷再核 UC 官方授权、目录、播放与房间协议，按能力接入。缺许可仍交付可测适配和契约测试，列官方依据与外部阻塞。
6. **F 网络与直播 P2**。auth_service.dart 已有 kazumi-plus 查询，sources.dart 和 media_preview.dart 有示例。按实际权限接 Kazumi、TVBox 搜索、选集和解析，房间直播入口接 IPTV 频道、换台并复用 C。测无权隐藏、空结果、失效链接、首帧及换台。正式模式不回退示例。

## 验证与风险

- 本步静态核对 client/lib、依赖、测试目录及主树 .t3-runs/server-source-20261223/src 附件。附件不能证明部署版本。协议差异先在临时副本、临时数据、本地 Socket.IO 与模拟上游验证，必要补丁与测试放 server-patches 独立目录，不部署。
- 在 client/ 把 ~/flutter/bin 和 ~/android-sdk/platform-tools 加入 PATH，执行 flutter pub get、flutter analyze、flutter test -r expanded 和 flutter test -r expanded --dart-define=XINGCHEN_SOURCE_PREVIEW=true。扩展 test 下 mobile_room_test、session_restore_test、room_drive_test、source_picker_test，新增播放器及双连接测试。检查 320/360 宽点击、键盘、滚动、返回和旋转。用 adb devices 核实设备条件，区分模拟、实际解码、真机网络和双设备证据。
- 每批审查差异和隔离边界、修复复测，同卡回填模块完成度、命令、结果、提交、阻塞与下一步，完成时同步 PROJECT.md。当前仅分析，无新 APK 或功能实测。

## 历史候选包记录（RC2、RC3）

## 2026-12-25 RC3 测试包交付
- 主会话在 feature/source-picker 的 75a82ca 构建，目标为片库布局和片源本地缓存验收。仅构建 client/，不更改服务器和夸克授权。flutter analyze --no-pub 通过，flutter test --no-pub -r expanded 通过 41 项，2 项预览专属跳过。flutter build apk --release --no-pub --build-name=1.0.23-rc.3 --build-number=26。
- aapt 核实 top.syncwe.xingchen、版本码 26、INTERNET 和三种 ABI，apksigner 核验签名证书与 RC2 一致。[GitHub 预发布 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-rc-20261225-v1.0.23-rc.3/xingchen-v1.0.23-rc.3.apk) 回下载与 ~/Downloads/xingchen-v1.0.23-rc.3.apk 逐字节相同，共 54,085,096 字节。SHA-256 b3353a84893ea3e583ea82d1b0d20099daa7dc950aca565e1fe05c2ba5c8ec44。正式 Latest 保持 v1.0.22。
- ADB 无设备，待真机覆盖安装、网络登录、片库与重启缓存验收。已有绑定首次可从房号菜单刷新。下一版正式包版本码需高于 26。

## 2026-12-25 片库布局与片源缓存（RC2 后，待真机验收）
- 目标与背景：用户反馈真实房间片库只有文件列表，片源反复刷新。主会话沿用 feature/source-picker 同卡，限 client/ 及测试，不改服务器扫描、夸克授权或播放。
- 交付及验收：75a82ca 共用 preview.3 分类、收藏、排序、继续观看和网格。真实作品使用房间快照与可用的 library 接口，缺图使用内置底图。片源列表本机持久缓存按服务器、账号、房间和角色区分。进入不请求，房号菜单手动刷新，失败保留缓存，返回上级用内存目录，取消加载条。
- 证据：client/ 下 flutter analyze --no-pub 无问题，flutter test --no-pub -r expanded 通过 41 项，追加 --dart-define=XINGCHEN_SOURCE_PREVIEW=true 通过 42 项。Flutter 360 宽测试数据渲染已核对。ADB 无设备，未打包；下一步真机核对海报、历史、收藏和重启后缓存。外部新增绑定需手动刷新。夸克额度问题仍在。

## 2026-12-25 RC2 候选包交付
- 主会话沿用 feature/source-picker 的 6d11d99，按用户要求交付片源布局测试包。仅构建 client/，不改线上服务及授权逻辑。flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，39 项通过，2 项预览专属跳过。flutter build apk --release --no-pub --build-name=1.0.23-rc.2 --build-number=25。
- aapt 核实 top.syncwe.xingchen、版本码 25、INTERNET 及三种 ABI，apksigner 验签与 RC1 相同。[GitHub 预发布 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-rc-20261225-v1.0.23-rc.2/xingchen-v1.0.23-rc.2.apk) 回下载与 ~/Downloads/xingchen-v1.0.23-rc.2.apk 逐字节一致，共 53,708,096 字节。SHA-256 a601b50cb5400cb4e8a82441275c584d82f4a893538a9e1ab63d9c0844548c7e。正式 Latest 仍为 v1.0.22。
- ADB 无设备，待真机覆盖安装、网络登录、片源列表及菜单验收。下一版正式包使用高于 25 的版本码。

## 2026-12-25 片源页按 1.0.23-preview.3 整理（待真机验收）
- 目标与背景：正式房间的两层工具栏、配置项和列表与用户选定的预览不一致。主会话沿用 feature/source-picker 和本卡。仅调整 client/ 片源界面及测试，不改授权协议、不接迅雷、不发布。
- 交付及验收：6d11d99 共用预览的列表、图标、状态及房号按钮。加号进入网盘、网络、直播，网盘选择夸克后绑定。房号菜单管理刷新、扫描及房主 TMDB 设置。网盘详情可调整扫描。网络与直播按已有能力跳转，未开放时禁用。
- 证据：client/ 下 flutter analyze --no-pub 通过，flutter test --no-pub -r expanded 正式模式 39 项通过，追加 --dart-define=XINGCHEN_SOURCE_PREVIEW=true 后 40 项通过。检查 320 宽窄屏和 360 宽 Flutter 测试数据截图。风险及下一步：无 ADB 设备，待后续候选包真机验收，夸克设备限制仍存在。

# 房间独立片源与片库（v1.0.23-rc.1 待真机验收）
- 本轮目标：主会话沿用 feature/source-picker，接入 room-drive 的夸克扫码、合规目录浏览、选片导入和版本确认。验收覆盖权限、失效引用和重连隔离。仅改 client/，不操作线上服务。
- 背景与交付：通用 OpenList 浏览受限，专用 room-drive 支持 driveBrowse 和 driveAdd。d5d1b2f 接入夸克扫码、星辰影库目录校验、分页、单文件确认、同片同集合并和首选版本。列表通过 canBrowse 判断选片支持，scanEveryHours 控制定时扫描，首个新作品由配置 TMDB 的房主导入。普通成员从 room-state 接收更新。
- 客户端证据：client 下 flutter analyze --no-pub 无问题，flutter test --no-pub -r expanded 通过 38 项，追加 --dart-define=XINGCHEN_SOURCE_PREVIEW=true 后通过 39 项。新增 6 项测试使用模拟请求，覆盖设备授权流程、定时扫描开关、导入重试、权限、过期及迟到响应、配置输入清除、版本合并。
- 服务端证据：在临时目录复制 20261223 附件并从本机另一份服务端源码补齐缺失的 credentials.js，使用模拟上游运行 library-http.test.js 和 room-drive.test.js 共 8 项专项测试通过。未改线上服务，未验证当前部署版本。
- 候选包交付：主会话在 feature/source-picker 的 31c65fa 下执行 client/ 的 flutter analyze --no-pub 和 flutter test --no-pub -r expanded，静态检查通过，38 项通过、2 项预览专属跳过。flutter build apk --release --no-pub --build-name=1.0.23-rc.1 --build-number=24，未开启预览参数。aapt 核实 top.syncwe.xingchen、版本码 24、INTERNET，apksigner 验签与 v1.0.22 一致。
- [GitHub 预发布 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-rc-20261225-v1.0.23-rc.1/xingchen-v1.0.23-rc.1.apk) 回下载与 ~/Downloads/xingchen-v1.0.23-rc.1.apk 逐字节相同，53,642,472 字节，SHA-256 c7426d18c904853d12d9c3fac3ec416c0743d5422c17c2409ec1a522f6281bcb。Latest 保持 v1.0.22。后续正式包建议版本码至少 25。
- 风险及下一步：ADB 无设备。待真机登录有 drivePairing 能力的房间，核对扫码、TMDB 匹配、导入及另一成员片库同步。绑定后服务端默认每六小时扫描，需手动选片时可关闭。未接入任意目录、其他网盘或播放。

## 前一阶段的正式版隔离
- 正式版目标及范围：沿用本卡，默认关闭体验数据，统一包名与示例开关。验收覆盖未入房引导、房间搜索、直播分流及切房隔离。
- 正式版交付与证据：7516003 在 client/ 运行 flutter analyze --no-pub 通过。flutter test --no-pub 默认 32 项通过、2 项预览专属跳过，追加 --dart-define=XINGCHEN_SOURCE_PREVIEW=true 后 33 项通过、1 项正式专属跳过。测试使用房间数据夹具和本地 Socket.IO。
- 构建：Gradle release 变体 applicationId 分别核对为 top.syncwe.xingchen 和 top.syncwe.xingchen.preview。今后预览构建使用 --dart-define=XINGCHEN_SOURCE_PREVIEW=true，历史记录中的单独环境变量已停用。本轮未生成或发布 APK。
- 风险及下一步：ADB 无设备。待构建候选包、检查 Manifest、真机登录并验证有权限房间的 Kazumi 搜索及直播列表。此阶段尚未接入网盘配对、选片和播放。

## 已发布的隔离预览版
- 目标：把交互稿落到 client/，交付可安装的隔离预览 APK，覆盖多房间片源和片库、身份视角、导入核对及搜索。
- 背景：交互稿 [房间独立片源与片库](kettu://artifact/art_01MANW5YWACGYKT3240PR64ZZZ) 已完成。
- 范围：仅改 Flutter 客户端、对应测试和预览包。示例数据按房间及房主/成员身份隔离。
- 不在范围：不改 NAS、不接真实网盘、不把示例导入真实房间、不做视频播放。真实网盘文件选择仍需服务端能力支持。
- 负责人：主会话，分支 feature/source-picker。
- 交付物：房间独立预览界面、测试、~/Downloads/xingchen-source-preview-1.0.23-preview.3.apk。
- 验收标准：切房保留各自状态；房主和成员入口有区别；同片多版本合并；跨目录选择、确认匹配、导入去重；片库搜索和直播空态可用；未知文件名不崩溃。
- 证据：flutter analyze --no-pub 通过，flutter test --no-pub -r expanded 通过 32 项。APK 为 top.syncwe.xingchen.preview，版本 1.0.23-preview.3 / 26，包含 INTERNET 权限并使用正式签名证书。SHA-256 8d26086ab30a52955d7afcf70ca36d18e91dd0ddae4ebe7dc5ea3a5aef9fbb67。
- 风险：当前没有 ADB 设备，安装、真实登录和实体机交互尚未验证。
- 发布：GitHub [preview.3](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-preview-20261225-v1.0.23-preview.3) 已上传为预发布，正式 Latest 保持 v1.0.22。回下载与本地 APK 逐字节一致，SHA-256 相同。ADB 当前无设备，安装与真机交互待验收。
- 下一步：真机安装独立预览包，验证切房、导入、真实登录与网络交互。真实网盘选片仍需服务端能力支持。

# 片源选取与片库搜索（待验收）
- 统一片源列表沿用本卡，右上角添加网盘、网络或直播。验收覆盖返回列表、启停和跨页联动，保持示例与房间隔离。
- 7eddc50 在 client 下执行 flutter analyze --no-pub 和 flutter test --no-pub -r expanded，通过全部 30 项。Flutter 截图验证列表、添加菜单和直播示例；本机示例不改变真实房间权限。已发布 [preview.2](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-preview-20261225-v1.0.23-preview.2)，正式 Latest 保持 v1.0.22。
- 本地 f89398c 与公开 feature/source-picker-preview 的 6850e30 客户端源码一致，排除私有联调测试。client 下 XINGCHEN_SOURCE_PREVIEW=1 flutter build apk --release --no-pub --build-name=1.0.23-preview.2 --build-number=25，另存 ~/Downloads/xingchen-v1.0.23-preview.2.apk。aapt 核验 top.syncwe.xingchen.preview、版本及网络权限，apksigner 验签与 preview.1 一致。回下载 cmp 相同，SHA-256 b5de54292fcdbc8423392345e1cc0911fc3799bff5259c0474bb36467f717a38。无 ADB 设备，待真机覆盖安装、网络登录及片源菜单验收。
- 主会话负责 feature/source-picker。目标是按新版设计提供可安装预览，网盘按需选择，网络搜索进入片库，直播替换原快捷入口。
- 交付客户端、测试与独立预览包。验收覆盖跨目录选择、匹配、导入去重、片库搜索及直播空态。不改 NAS，不把本机示例写入房间。
- 证据与风险：附件 source-v2/index.js 对托管网盘仅返回符合规则的目录，不能用普通文件任选流程。真实选片导入待服务端扩展。

- b6a85f4 在 client 下 flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，共 29 项。另用 Flutter 测试渲染核对选片、核对、示例片库、番剧搜索、房间入口。真实房间使用推送文件列表，具备权限时请求 Kazumi Plus，直播只列频道。示例使用固定匹配，进程结束后清空。
- XINGCHEN_SOURCE_PREVIEW=1 flutter build apk --release --no-pub --build-name=1.0.23-preview.1 --build-number=24，输出另存 ~/Downloads/xingchen-source-preview.apk。aapt 核对独立包 top.syncwe.xingchen.preview、版本与网络权限，apksigner 签名与正式版一致。SHA-256 31a777ee63d1f7e46f07b9fb0a9d1ea24ed11e3df6eccff242ba12f3e502eab4。
- 已上传 [GitHub 预发布版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-preview-20261225-v1.0.23-preview.1)，公开分支 feature/source-picker-preview 的 750d870 排除了私有联调测试。回下载 APK 逐字节一致，Latest 保持 v1.0.22。ADB 无设备，下一步真机验证独立安装、网络登录和有权房间的 Kazumi 查询。未改服务器。

# 5G 域名解析失败后重连（待验收）
- 负责人为主会话，分支 fix/client-dns-recovery。截图中 watch 域名解析失败，延迟重试，房间仍在。
- v1.0.22+23 已上传并回下载校验，见[发布记录](../releases/v1.0.22-20261225.md)。
- 目标与交付为 client 已登录会话的双入口恢复、前台唤醒及回归测试。不改服务器、不转发密码、不切换自定义域名。
- 验收为 DNS 错误去重、已知入口切换一次、双失败退避、退出后停止。两入口本地 HTTP 及 Socket.IO 均可用，手机网络原因待核对。

- 本地提交 f0efa66 在 client 下通过 flutter analyze --no-pub 和 flutter test --no-pub -r expanded。新增 5 项模拟测试，覆盖重复错误、切换后保存、双失败退避、前台调用去重、普通错误、自定义地址、退出和账号请求。已有本地 Socket.IO 断线测试通过。
- 风险与下一步：ADB 未连接设备，手机 DNS 原因及后台延迟未实测。待真机在 Wi-Fi 和 5G 间切换、断网后回前台，核对有效登录和房间恢复。备用入口须持续与主入口共享认证环境。

# 删房后保留登录（NAS 已部署，v1.0.21 已发布，待真机验收）
- [发布记录](../releases/v1.0.21-20261225.md) 已核实 GitHub Latest，子会话回下载逐字节一致。
- 负责人为主会话，沿用 fix/room-rejection-details。用户确认删除旧房并要求两端修复。目标是撤销房间访问时保留有效账号会话。
- 交付为 client 修改及小测服 20261223 快照的可部署补丁和测试。范围不含旧服、恢复已撤销的会话或绕过账号校验。
- 验收覆盖删房、批准退房、移出、重连后无房与重新建房，失效及退出保持原逻辑。风险为线上版本未知，先在独立副本和临时库联调，上线前备份并核对差异。
- 证据为截图和本地服务端快照。用户确认弹窗“每账号最多拥有一间房间”。服务端确认已有自建房后隐藏创建入口，已知原房号时支持填入。
- eb77fed 在 client 下 flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，22 项。覆盖恢复后建房被拒仍保留登录、隐藏房号和登出清理。未打包。NAS 反馈该时间段缺少业务日志，事后查询仅有大厅、会话数为零，无法还原拒绝瞬间。
- 20261223 快照的原版与修复版在 Node 26.13.1 全量测试失败项相同（77 项，主要缺少 source-v2/credentials），修复版通过 209 项。Flutter 分析和 22 项回归通过，另用补丁副本与 Flutter 连续 5 轮联调通过。专项测试 node --test test/room-isolation.test.js test/access.test.js test/integration.test.js test/quickwin.test.js test/sqlite-local-chat.test.js 共 41 项通过。子会话核查旧连接和媒体访问。Flutter 执行 flutter analyze --no-pub、flutter test --no-pub -r expanded，联调另指定 test/room_detach_integration.dart。
- 构建提交 a8aafac，client 下 flutter build apk --release --no-pub，aapt 和 apksigner 核验 top.syncwe.xingchen 1.0.21+22，正式签名、网络权限通过。~/Downloads/xingchen-v1.0.21-release.apk SHA-256 fbea37dd9dfbcbe7d6de29e4c06b72118e9a2a8ce422974a4179ececf1c71014。
- ~/Downloads/xingchen-room-detach-1.0.21.zip 来自 server-patches/room-detach，补丁已应用至干净副本，校验通过。已分离公开客户端提交 fa1d055，保留服务端补丁在本地。

- 2026-12-25 02:00 UTC 经 Kettu SSH 部署至 NAS 的 xingchen-smoke-1218-signal-1。项目目录 /vol1/1000/docker/xingchen-smoke-1218，仅重建 signal，保留原镜像、网络和数据挂载，compose.scan-1220-3843.json 改用 room-detach-1021/runtime 下五个只读文件。保留该目录。线上 server.js 比本地快照多 32 行，原文件 b9912875，补丁应用后 e63c8c43，保留线上定制。其余四个文件与补丁校验一致。
- 备份在 room-detach-1021/backup，含在线一致性备份 state.sqlite（完整性通过）、原 compose.json 及镜像标识。如需回退，先比对配置，恢复原 Compose 配置并仅重建 signal，不覆盖后续数据。未操作旧服。
- NAS 原镜像隔离副本 Node 26.13.1 运行 node --test --test-concurrency=2 test/*.test.js test/sources/*.test.js，原版 213 项、修复版 215 项全通过。公网 xc-smoke 和 watch 管理页均 HTTP 200，xc-smoke Socket.IO 握手成功。部署前后均为 3 个账号、1 个房间、0 条会话。未使用真实凭据。下一步 v1.0.21 真机登录后建测试房并删除，确认保留登录、回到红点无房及再次建房。

# 自动登录（已发布，待用户真机验收）
- 负责人：本会话，feature/secure-session-restore。背景与目标：进程结束和覆盖安装后恢复有效会话。
- 范围与交付：client 登录、Android Keystore、房间恢复、测试和签名包。仅勾选记住账号时启用，不保存密码，不改服务端，不支持卸载后恢复。
- 验收：启动先验证会话，再显示登录状态，区分无房和有房，网络中断可重试，失效和退出清理。
- 证据与风险：服务端快照 session-resume，默认会话最长七天，实际以服务器为准。旧版没有持久会话，需重新登录一次。adb 无设备，待真机验证覆盖安装。
- 验证：client 下 flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，22 项。模拟存储与 Socket.IO 覆盖重建实例、会话更新、断网重试、无房、有房、失效、退出、迟到的读取和取消记忆。Android Keystore 和覆盖升级仍待真机验收。
- 子会话核对服务端快照，退出需带房号和连接代次。已补齐并检查回执，登录提交时防误关，启动连点会等待本机读取且只打开一个弹窗。功能 b376f6d，版本 1e4e287，构建提交 6bbd6ea。
- 子会话执行 client 下 flutter build apk --release --no-pub，主会话复核 aapt、apksigner 和 sha256sum。top.syncwe.xingchen 1.0.20+21，网络权限正常，与 v1.0.19 同签名。~/Downloads/xingchen-v1.0.20-release.apk，SHA-256 ec9401b72cf4b339402eb9659145557b797fc1dc0512e4d07bb829471a7c98f2。按用户要求已直接发布 [v1.0.20](../releases/v1.0.20-20261225.md)，子会话回下载逐字节一致。下一步由用户真机验证覆盖安装、真实登录、重启恢复及登出。

# 房间弹窗键盘布局（已发布，待真机验收）
- 负责人：本会话，fix/room-keyboard-layout。背景与目标：截图显示输入法弹出时首页卡片挤压，保持背景位置与尺寸稳定。
- 范围与交付：client 首页布局、键盘回归测试、签名包。不改首页内容、顺序及房间服务。
- 验收：键盘升降前后首页几何位置一致，入房和建房可滚动操作，无溢出。
- 证据与风险：主 Scaffold 默认随键盘缩小，剩余高度按比例分配到卡片。adb 无设备，待 vivo 实测。
- 验证：360×780、键盘高 290，修复前四卡各溢出 19 像素。关闭主 Scaffold 自动缩放后，入房与建房弹窗滚动可用，标题、四卡文字与底栏坐标不变。client 下 flutter analyze --no-pub、flutter test --no-pub -r expanded 共 19 项通过。
- 发布：修复 4b2119d，scripts/release_android.sh 构建 68ac4f3，top.syncwe.xingchen 1.0.19+20，签名和 Manifest 校验通过。[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261225-v1.0.19) 回下载一致，~/Downloads/xingchen-v1.0.19-release.apk，SHA-256 05ea8dce0aeb016cb33d5943097a59304792e7ee8d3121e4e573f61d11774860。

# 建房和删除房间（已发布，待真机验收）
- 负责人：本会话，feature/room-management。背景与目标：原建房缺少建房码，需按现有权限提供删除路径。
- 范围与交付：client 建房、删房入口、测试、签名包。不改服务端或真实房间。
- 验收：建房码与入房口令分离，自定义房号校验，删房明确权限和后果，取消无副作用。
- 证据：本地服务端快照 PORTAL.md、src/room.js、src/access.js。风险与下一步：核对小测服与快照差异，模拟测试后待手机实测。
- 实现：建房码、自定义房号和情侣类型。删除前提示房号永久停用、会话失效，跳转当前 HTTPS 服务器的 /admin，由管理员核对房号后操作。小测服公开管理页可访问，未登录或删除真实房间。client 下 flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，共 18 项。
- 发布：功能 786a416，scripts/release_android.sh 构建 dee21ef，top.syncwe.xingchen 1.0.18+19，签名和 Manifest 校验通过。[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261225-v1.0.18) 回下载一致，~/Downloads/xingchen-v1.0.18-release.apk，SHA-256 c9c640386e07ef95bb7b292f1a1ea763bf63d6a227915036b0374e92bdc62c10。待真机验证浏览器跳转与真实账号操作。

# 房间入房与分享（已发布，待真机验收）
- 负责人：本会话，feature/room-share-entry。背景与目标：减少手输房号和口令，切换失败时说明原因和房间状态。
- 范围与交付：client 房间菜单、入房弹窗、错误提示、测试和签名 APK。不改服务端、首页布局及底栏顺序。
- 验收：只复制房号，用户点击才读取口令，空剪贴板保留输入，切房失败可修改重试，不误报登录失败。
- 证据：基于 88ee77f，现有房间菜单仅支持切房和登出。风险与下一步：adb 暂无设备，下一步验证真机剪贴板与跨设备切房。
- 测试：client 下 flutter analyze --no-pub 和 flutter test --no-pub -r expanded 通过，18 项覆盖长房号复制、口令粘贴、空剪贴板、错误提示及服务端漏传房号。
- 发布：功能 7380c4e，scripts/release_android.sh 构建 543132f，top.syncwe.xingchen 1.0.17+18，签名和 Manifest 校验通过。[正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261225-v1.0.17) 回下载比对一致，~/Downloads/xingchen-v1.0.17-release.apk，SHA-256 681837fea5731fa02bb5f053169a4a416e0545e497f20bec021eb8358256b545。

# 断线恢复（已发布，待真机验收）
- 负责人：主会话，fix/transport-resume。目标：修复 transport close 被当成退出登录。
- 范围与交付：client 连接生命周期、灰点提示、恢复测试、签名包。不改服务端和冷启动凭据存储。
- 验收：断线保留账号与房间、自动恢复、临时失败可重试、失效或主动退出清理。子会话核查 session-resume 协议。风险：真实服务端与手机切网待实测。
- 证据：b916dc9 修复断线无条件清空状态。flutter analyze --no-pub 和 flutter test --no-pub 全部 17 项通过。模拟 WebSocket 断线、临时拒绝、恢复、过期、无房重连和退出停止重试均通过。
- 子会话执行 scripts/release_android.sh，构建 88575c1，[正式版 v1.0.16+17](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261225-v1.0.16) 已上传。主会话回下载比对一致，SHA-256 33b3ab809191932398c7aa768663ecdcb9d41ce527f43df446fc3b740c5d40c1。
- 下一步：adb 无设备，待真机切换 Wi-Fi 与移动网络验证小测服会话恢复。

# 房间系统接入（已发布，待真机验收）
- 负责人：主会话，feature/client-rooms。目标：登录无房改为红点，接通房间交互。
- 范围与交付：client 房间服务、首页、成员列表、测试及签名包。不改服务端，不实现视频解码。
- 验收：登录无房红点，入房绿点，切换失败保持原房间，成员与播放状态随推送更新，断线清理。
- 证据与风险：子会话核对 room-switch 和 room-create 协议，未确认独立退房接口。退出播放页保留房间，退出登录断开会话。
- 实现 5999af2，签名构建 e2f33f7。flutter analyze --no-pub 通过，15 项测试通过，另在独立副本加入 2 项窄屏回归，合计 17 项通过。模拟服务覆盖密码错误、口令切换、建房、成员推送和断线清理。
- 子会话执行 scripts/release_android.sh，[v1.0.15+16](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261224-v1.0.15) 已设 Latest，主会话从 GitHub 下载与通用 APK 逐字节核对，SHA-256 1d294bf252b084fe1c4ffa5a82962515b45746ba531a191e013158b8138c06e1。
- 下一步：adb 未发现设备，待 vivo 真机覆盖安装并验证小测服真实账号、房间权限及双端同步。

# 首页登录状态与账号记忆任务卡

## 上一版本（已发布）
- 负责人：主会话，分支 fix/home-login-state。
- 背景与目标：v1.0.13 登录已恢复。区分登录和入房，修复账号回填。
- 范围与交付：client 首页、登录偏好和测试。保留布局，子会话构建 1.0.14+15 签名候选包，不改服务端。
- 验收：空房号登录显示加入房间、绿点，点击提示无效操作。勾选后重开回填账号，取消后清除。
- 证据：只读子会话核对了 Android 插件已注册、勾选状态未持久化、异步回填可能覆盖输入。代码提交 f2b533a。client 下 flutter analyze --no-pub 无问题，flutter test --no-pub -r expanded 全部 13 项通过，含模拟偏好重载、无房号忽略旧房间和取消记忆。
- 构建证据：子会话在 184a40b 复跑分析和 13 项测试通过，flutter build apk --release --no-pub 成功。aapt 检查 top.syncwe.xingchen、1.0.14+15 和 INTERNET，apksigner 验签通过，与 v1.0.13 证书相同。
- 本地候选包：~/Downloads/xingchen-v1.0.14-release.apk，cmp 比对通过，SHA-256 为 2b0ad9329cda11db74f33d6f342f7727ea492a94ccc4a000933a47bef4322a62。
- 风险和下一步：adb devices 未发现设备。按用户要求直接沿用上一版发布方式，真机覆盖安装、网络登录和强停重启仍待验证。
- 子会话已上传 [正式版](https://github.com/Xinzhikab/xingchen-app/releases/tag/client-release-20261224-v1.0.14)，Latest 指向 184a40b 对应版本。主会话和子会话分别回下载比对通过。
- 自动上传提交 6e8bdf7。脚本语法、工作流 YAML 解析、已有正式附件重试下载通过。新版本首次自动创建 Release 尚待下次打包实测。

# 既有发布整改记录

## 目标
把星辰客户端从“能构建和上传”整理到“可复核、可交接、可持续发布”的状态。

## 背景资料
- 项目总览：`PROJECT.md`
- 协作工作架构：`docs/WORKING_ARCHITECTURE.md`
- 协作规则：`AGENTS.md`
- 上次发布代码：`7483e88 fix: use websocket transport for auth`
- 最新 Release：`client-release-20261224-v1.0.13`

## 当前产品边界
本任务卡服务于 `client/` 新应用。仓库根目录应用属于旧项目归档，不参与当前开发、构建和发布。

## 范围
- 整理项目入口、任务卡、决策和发布记录
- 配置正式签名的安全注入方式
- 增加实体机回归入口和发布校验
- 将网络日志悬浮窗置于应用根层并避开底栏点击区
- 修复网络日志把业务警告误报为网络断开的状态判断
- 明确生产服务入口和健康检查
- 补充 CI 构建、测试和 APK 校验

## 不在范围
- 不操作旧服 `syncwatch-server`
- 不开放全量片库
- 不改 NAS 服务配置，除非单独授权
- 不在仓库保存密码、私钥、Token 或 SMTP 密钥

## 负责人
主 Agent 负责统筹、实现、验收和发布记录。涉及 NAS 的服务变更由用户授权后执行。

## 交付物
- 更新后的项目入口和协作规则
- 当前任务卡与历史任务索引
- 决策记录和 Release 记录模板
- 正式签名配置说明
- CI 和实体机回归脚本
- 通过门禁的新版 APK 和 CI Artifact

## 验收标准
- 新 Agent 只读 `PROJECT.md` 和本任务卡即可知道当前状态
- 所有发布版本都有独立记录、提交号、下载地址和 SHA-256
- Debug signing 不再作为默认正式发布方案
- CI 能运行 `flutter analyze`、Widget tests，并在签名 Secrets 完整时构建 Release APK
- 连接日志在生产版可关闭，诊断版可开启
- 有实体机测试记录，包含安装、登录、注册、断网恢复和升级
- 生产入口通过健康检查后才可写入默认配置

## 已完成与证据
- 已建立项目入口、协作规则和任务卡索引
- 最新 APK 已在 GitHub Release 发布
- 认证和网络连接已有 Flutter 测试及静态分析记录

## 未完成
- 正式签名配置已改为 keystore.properties 或环境变量注入，JKS keystore 已生成并完成本地签名验证
- GitHub Actions 已完成分析、测试、签名构建、包名校验和 Artifact 上传验证
- 网络日志悬浮窗已移到根 Stack 顶层，底部保留 80dp 安全距离
- 网络日志状态已改为由 Socket.IO 生命周期控制，未发起连接时显示“待连接”
- 已定位 Flutter polling 超时原因，改用 WebSocket 并拆分连接超时与登录响应超时日志
- 尚未完成实体 Android 设备回归
- 尚未确认生产服务入口
- GitHub Secrets 已配置，正式 keystore 仍需离线备份

## 风险
包名已改为 `top.syncwe.xingchen`，旧包无法直接覆盖升级。正式签名配置完成前，Release APK 不适合作为长期分发版本。

## 下一步
1. 备份正式 keystore 和恢复信息
2. 增加 `adb` 实体机回归脚本并记录结果
3. 确认生产入口后再更新默认服务器策略

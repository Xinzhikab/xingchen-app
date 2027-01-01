# 星辰主题制作指南 · 协议 v1

![潮汐示例封面](preview.png)

从这个目录复制一份，改名、换图、改色，就能在手机上试用。示例图只有几十像素，用于检查位置与打包流程。正式主题请换成自己的高清素材。

## 1　准备目录

在仓库根目录执行以下命令。打包需要 Python 3.9+ 和 Pillow。缺少 Pillow 时可在自己的 Python 环境中运行 `python3 -m pip install Pillow`。

```bash
cp -R themes/TEMPLATE themes/moon_bay
```

| 文件 | 用途 |
| --- | --- |
| `moon_bay/theme.json` | 必须位于压缩包根目录，保存元信息、颜色、材质和图片映射 |
| `moon_bay/preview.png` | 建议 720 × 720，放主题代表画面，四周留出裁切空间 |
| `moon_bay/assets/wave.png` | 通用图，示例中多个槽位复用同一文件，可以逐项换成不同图片 |
| `moon_bay/assets/light/wave.png` | 浅色同名替换图 |
| `moon_bay/assets/dark/wave.png` | 深色同名替换图 |
| `moon_bay/assets/on.svg`、`off.svg`、`frame.svg`、`tile.png` | 图标、头像框和小型平铺纹理 |

先编辑 [theme.json](theme.json)。使用 UTF-8 标准 JSON，可以在顶层保留 `_comment` 文本，不能写行注释或尾逗号。`schemaVersion` 固定为整数 1。`id` 用 2–48 个小写英文字母、数字、下划线或连字符，例如 `moon_bay`。同 ID 安装会覆盖旧版。`name`、`author`、`version` 都是必填非空字符串，版本建议用 `1.0.0`。每次上架更新都要改版本。`description` 填一句简介，`preview` 填封面相对路径。可选项不需要时直接删除。

`mode` 必填，`adaptive` 跟随应用的浅深选择，`light` 和 `dark` 分别建议固定浅色和深色。

## 2　按槽位换图

| 位置 | assets 键名 | 建议像素与设计说明 |
| --- | --- | --- |
| 底栏整条 | `nav_bg` | 1080 × 204，中心留白 |
| 选中胶囊 | `nav_indicator` | 192 × 96，透明圆角 |
| 房间图标 | `nav_room_on`、`nav_room_off` | 96 × 96，选中与未选中各一张 |
| 片库图标 | `nav_library_on`、`nav_library_off` | 96 × 96，保持一致的视觉重心 |
| 片源图标 | `nav_source_on`、`nav_source_off` | 96 × 96，优先透明 PNG 或 SVG |
| 我的图标 | `nav_mine_on`、`nav_mine_off` | 96 × 96，外侧留约 8% 空白 |
| 首页整屏 | `home_bg` | 1080 × 2400，主体居中，兼顾横屏裁切 |
| 首页顶部 | `home_header_bg` | 1080 × 360，避开状态栏和标题 |
| 首页分页条 | `home_tab_bg` | 1080 × 144，避免高对比细节 |
| 房间卡片 | `room_card_bg` | 960 × 480，注意左侧文字可读性 |
| 我的个人卡面 | `profile_card_bg` | 1080 × 540，避开头像与昵称 |
| 头像挂件 | `avatar_frame` | 360 × 360，中心透明，外框约为头像直径的 120% |
| 通用内页 | `other_bg` | 1080 × 2400，平铺纹理可用 96 × 96 |
| 片库、片源 | `library_bg`、`source_bg` | 每张 1080 × 2400 |
| 我的、设置 | `mine_bg`、`settings_bg` | 每张 1080 × 2400 |
| 播放页（第 22 槽位，可选） | `player_bg` | 1080 × 2400，建议低对比、偏暗，避免干扰播放控件 |
| 视频加载动画 | `player_loading` | 360 × 360，支持 GIF、动态 WebP、APNG；配置后隐藏原加载动画 |
| 聊天室背景 | `chat_bg` | 1080 × 2400，低对比静态图，自动叠加柔和遮罩 |
| 空状态插图 | `empty_state` | 480 × 480，静态图，等比完整展示 |
| 启动页 | `splash_bg` | 1080 × 2400，静态图；冷启动约 900ms 后淡出，可点击跳过 |
| 首页四卡共用底图 | `home_tile_bg` | 640 × 480，主体靠右，左下方留给文字 |
| 房间成员 | `home_tile_members_bg`、`home_tile_members_icon` | 底图 640 × 480，图标 96 × 96 |
| 观影相册 | `home_tile_album_bg`、`home_tile_album_icon` | 底图 640 × 480，图标 96 × 96 |
| 直播 | `home_tile_live_bg`、`home_tile_live_icon` | 底图 640 × 480，图标 96 × 96 |
| 观影日历 | `home_tile_calendar_bg`、`home_tile_calendar_icon` | 底图 640 × 480，图标 96 × 96 |

全部 35 个槽位均可省略。未配置单页背景时，片库、片源、我的、设置和播放页（`player_bg`）会共用 `other_bg`。还想保留系统默认样式时，删除相应键和不需要的共用图。文件名可以自定，槽位键名需保持一致。

四个新槽位均不回退 `other_bg`：未配置时保留默认 UI。减动效模式启动页立即淡出。

首页四卡优先使用各自的底图。要共用一张图，保留 `home_tile_bg` 并删除模板里的四个专属底图键。两者都缺省时沿用原有卡片底色与描边。卡面居中裁切铺满，沿用主题卡片透明度、圆角和描边，左下方叠加随明暗模式切换的文字保护渐变。图标只支持 PNG、WebP、SVG，居中等比完整显示，建议使用透明背景。省略图标即可保留对应的 Material 图标。

只使用相对路径和正斜杠，每段用英文字母、数字、下划线、连字符和扩展名，区分大小写。禁止绝对路径、`..`、符号链接、特殊文件和大小写冲突。支持 PNG、JPEG、WebP、SVG 与 JSON。除 `player_loading` 外，位图（含封面）仅支持静态图片，拒绝 GIF、APNG 和动态 WebP。动图文件及其明暗变体必须只供 `player_loading` 使用，不可与其他槽位或封面复用；未引用的动图也会拒绝。动图最多 300 帧，须通过 Pillow 完整校验加载。每张位图的宽、高各不超过 4096 像素，总像素不超过 16,777,216。SVG 使用自包含矢量路径，避免脚本、外链和嵌入位图。单图最多 12 MiB，单个 JSON 最多 1 MiB，解压共计最多 60 MiB、200 个文件。根目录的 README.md 自动排除。请把源设计文件放在主题目录外。

## 3　浅深模式与颜色

| 浅色同名图 | 深色同名图 | 头像框 | 选中 | 未选中 |
| --- | --- | --- | --- | --- |
| ![浅](assets/light/wave.png) | ![深](assets/dark/wave.png) | <img src="assets/frame.svg" width="64" alt="头像框"> | <img src="assets/on.svg" width="32" alt="选中"> | <img src="assets/off.svg" width="32" alt="未选中"> |

`colors`、`surfaces`、`assets` 分别先写共用值，在各自的 `light`、`dark` 中只写差异。以下片段可以替换完整示例中的对应部分。

```json
{
  "colors": {
    "seed": "#256C74",
    "light": {"surface": "#F3FAFA", "onSurface": "#132729"},
    "dark": {"surface": "#0D1A20", "onSurface": "#E2F4F6"}
  },
  "surfaces": {
    "homeBgFit": "cover", "cardOpacity": 0.92,
    "dark": {"scrimColor": "#0D1A20", "scrimOpacity": 0.6}
  },
  "assets": {
    "home_bg": "assets/wave.png", "other_bg": "assets/tile.png",
    "dark": {"home_bg": "assets/dark/wave.png"}
  }
}
```

例如深色模式先找显式 `assets.dark.home_bg`，再找通用路径对应的 `assets/dark/wave.png`、`dark/assets/wave.png`，最后找 `assets/wave.png`。只放同名明暗图也能覆盖通用图。客户端遇到缺图会回落，打包脚本会提前指出明确引用却不存在的文件。

颜色用 `#RRGGBB` 或 `#AARRGGBB`，后者前两位为透明度。`80` 约为半透明。请同时检查浅色、深色和高亮选中状态的对比度。

| 配置组 | 字段 |
| --- | --- |
| Material 色板 | `seed` 生成色板，`primary`、`secondary` 指定主辅色 |
| 底色与文字 | `surface`、`card`、`onSurface`、`onSurfaceMuted`、`divider` |
| 底栏 | `navTextActive`、`navTextInactive`、`navIndicator` |
| 首页分页 | `homeTabActive`、`homeTabInactive`、`homeTabIndicator` |
| 个人卡面 | `profileCardText`、`profileCardMuted` |
| 标签、搜索、面板 | `chipBg`、`chipText`、`searchBg`、`sheetBg` |

`surfaces` 中半径和线宽均用逻辑像素。`cardOpacity` 范围 0.45–1，`cardRadius` 0–32，`cardBorderColor` 和 `cardBorderWidth` 控制边框，线宽 0 关闭。`scrimColor` 和 `scrimOpacity` 控制背景渐变遮罩，透明度 0–0.85。`navBgOpacity` 控制底栏不透明度，范围 0–1。`navRadius`、`navBorderColor`、`profileCardRadius`、`profileCardBorderColor` 分别设置底栏与个人卡面。`homeBgFit` 和 `otherBgFit` 可选 `cover` 铺满裁切、`contain` 完整显示、`repeat` 纹理平铺。

## 4　打包、试用与上架

```bash
python3 -B scripts/pack_theme.py themes/moon_bay -o /tmp/moon_bay.zip
```

将 ZIP 发到手机，在「主题装扮」选择「本地导入 .zip」即可启用。也可把扩展名改为 `.xctheme`。在「已安装」查看槽位覆盖，切换浅深色检查文字、图标与头像留白。需要回退时点「恢复默认」。

确认效果后，使用默认输出位置生成正式条目。

```bash
python3 -B scripts/pack_theme.py themes/moon_bay --update-index
```

脚本生成 `themes/packages/<id>-<摘要前12位>.zip`，有封面时另存为 `<ZIP 主文件名>-preview-<封面 SHA-256 前 8 位>.<扩展名>`，向标准输出打印条目。写入前会统一检查所有输出路径。ZIP 或封面内容相同可重复执行，内容不同会中止且不改动已有文件。确认可以覆盖时加 `--force`。

`--update-index` 按 ID 写入或覆盖 `themes/index.json` 的 `themes` 数组，省略该参数只生成产物和片段。`--index 路径` 可以指定测试清单。`url`、`preview` 相对于清单，`size` 是压缩包字节数，`sha256` 必须匹配最终 ZIP。不要再手工重压。

发布时将清单、对应 ZIP 和独立封面一同放入 GitHub 的 `feature/source-picker` 分支，正式合并时同步到 `main`。商店优先读取开发分支，访问失败时再读 `main`。脚本只生成本地文件，不上传。不要直接上架 TEMPLATE 占位图。

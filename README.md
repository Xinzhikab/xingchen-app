<div align="center">

<img src="docs/assets/logo.png" width="112" height="112" alt="星辰 Logo" style="border-radius: 24px;" />

# ✨ 星辰 (XingChen)

**情侣与好友异地同步观影客户端 · Android & iOS**

[![Latest Release](https://img.shields.io/github/v/release/Xinzhikab/xingchen-app?style=flat-square&color=6366f1&label=Latest%20Release)](https://github.com/Xinzhikab/xingchen-app/releases/latest)
[![iOS Build](https://img.shields.io/github/actions/workflow/status/Xinzhikab/xingchen-app/ios-release.yml?style=flat-square&label=iOS%20Unsigned%20IPA)](https://github.com/Xinzhikab/xingchen-app/actions/workflows/ios-release.yml)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-ARM64-3DDC84?style=flat-square&logo=android&logoColor=white)](https://github.com/Xinzhikab/xingchen-app/releases/latest)
[![iOS](https://img.shields.io/badge/iOS-15.0%2B%20IPA-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/Xinzhikab/xingchen-app/releases/latest)

[核心特性](#-核心特性) · [界面预览](#-界面预览) · [下载安装](#-下载与安装) · [片源规则制作](#-网络片源规则制作与导入) · [本地构建](#-本地开发与构建) · [仓库结构](#-仓库结构)

</div>

---

## ✨ 核心特性

| 模块 | 说明 |
| --- | --- |
| 🎬 **多人同步放映室** | 播放、暂停、进度拖动、倍速与选集实时同步；支持横屏切集保持全屏、房主一键生成邀请口令与全房同步「片尾自动下一集」 |
| 🎥 **双核原生播放器** | Android 默认采用原生 **Media3 (ExoPlayer)** 硬件解码播放，遇到 VC-1 等不支持编码自动无缝回退 **MPV** 软解；支持画中画（PiP）、手势调亮度/音量/进度、多比例与实时播放详情诊断 |
| 📚 **智能片库与多片源** | 支持**夸克网盘直链播放**、**B 站视频一起看**（支持多 P / 合集与个人扫码登录）、**主流平台直播**及**房间制网络片源分组（兼容 Kazumi 规则）**；自动归类季/集并集成豆瓣多季元数据与本地海报缓存 |
| 💬 **实时弹幕与聊天室** | 视频弹幕与房间聊天弹幕独立双轨渲染；支持 B 站原生弹幕、直播实时弹幕、手动弹幕源切换、屏蔽词、时间校准与外观自定义 |
| 🎨 **深浅色自适应界面** | 现代 Material 3 Expressive 底部抽屉与玻璃浮动导航设计，全面适配深色/浅色主题；支持自定义头像云端同步、观影历史、观影相册与应用内跨版本直达更新 |

---

## 📱 界面预览

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="docs/screenshots/01-library-dark.jpg" width="180" alt="片库 · 深色模式" /></td>
      <td align="center"><img src="docs/screenshots/02-detail.jpg" width="180" alt="影片详情与豆瓣评分" /></td>
      <td align="center"><img src="docs/screenshots/03-player-danmaku.jpg" width="180" alt="播放页与实时弹幕" /></td>
      <td align="center"><img src="docs/screenshots/04-danmaku-settings.jpg" width="180" alt="竖屏弹幕设置抽屉" /></td>
      <td align="center"><img src="docs/screenshots/05-library-light.jpg" width="180" alt="片库 · 浅色模式" /></td>
    </tr>
    <tr>
      <td align="center"><b>片库 · 深色模式</b></td>
      <td align="center"><b>详情 · 豆瓣元数据</b></td>
      <td align="center"><b>播放 · 弹幕与选集</b></td>
      <td align="center"><b>竖屏 · M3E 底部抽屉</b></td>
      <td align="center"><b>片库 · 浅色模式</b></td>
    </tr>
  </table>
</div>

---

## 📥 下载与安装

前往 [**GitHub Releases（Latest）**](https://github.com/Xinzhikab/xingchen-app/releases/latest) 下载对应平台安装包：

- **Android（`xingchen-vX.Y.Z-arm64-v8a.apk`）**：
  - 面向主流 `arm64-v8a` 安卓设备，正式签名发行，后续版本可**直接覆盖安装**（支持应用内一键检查与跨版本直达更新）。
- **iOS（`xingchen-vX.Y.Z-ios-unsigned.ipa`）**：
  - 支持 **iOS 15.0 及以上**，由 GitHub Actions `macos-latest` 自动构建并随正式版同步挂载。
  - 为**无签 IPA**，下载后需使用自签工具（如 AltStore / SideStore / TrollStore / 爱思等）签名或安装。

> 每个正式版均附带完整分类更新日志与 `SHA-256` 校验和，便于安装前核验文件完整性。

---

## 🧩 网络片源规则制作与导入

### 入口与权限

在「片源」页右上角点击「＋」，新建「网络片源分组」，再进入分组导入规则。分组按房间共享，权限套用网盘：**房主与房管可建组、导源、启停，成员只读查看**。

支持四种导入方式：

| 方式 | 输入内容 |
| --- | --- |
| 粘贴 | 单条 JSON 对象或 JSON 数组；也可粘贴其 UTF-8 内容的 Base64，兼容 `kazumi://` 前缀 |
| 本地文件 | UTF-8 编码的 `.json` 规则文件 |
| Kazumi 规则仓库 | 规则目录，如 `https://example.com/rules/`，读取 `index.json` 后选择规则 |
| 单规则直链 | 如 `https://example.com/rules/示例网页源.json`，下载后导入 |

粘贴与文件导入也兼容 `{"plugins": [...]}`、`{"rules": [...]}` 包装，以及整组导出中每条记录的 `plugin` 对象。下文均为**结构模板**：请替换占位 URL、页面选择器和接口响应路径，再导入使用；`example.com` 不提供实际片源服务。

### 核心字段速查

字段名区分大小写。下表默认值指 JSON 导入时省略字段的取值。

| 字段 | 默认值 | 用法 |
| --- | --- | --- |
| `api` | `"1"` | 规则 API 级别，须为正整数；当前 `apiLevel = 10`，新规则可填 `"10"`，高于 `10` 会提示升级并跳过 |
| `type` | `"anime"` | 片库分类，见下表；显式填 `""` 表示不指定分类 |
| `name` | `""` | 规则名称，导入时不能为空 |
| `version` | `""` | 规则自身版本，例如 `"1.0.0"` |
| `baseURL` | `""` | 公网站点基址，导入时必填，也用于补全相对播放链接；注意大写 `URL` |
| `searchMode` | `"xpath"` | `"xpath"` 网页解析或 `"api"` JSON API 搜索 |
| `chapterMode` | `"xpath"` | `"xpath"` 网页选集或 `"api"` JSON API 选集，可与搜索模式混用 |
| `useLegacyParser` | `false` | 播放页是否使用旧版 iframe 监听解析器，通常保留 `false` |
| `referer` | `""` | 最终媒体请求的 Referer；为空时不额外设置该头 |
| `userAgent` | `""` | 最终媒体请求的 User-Agent；为空时使用客户端随机 UA |

`searchMode` / `chapterMode` 只有精确写为 `"api"` 才切换到 API 模式，其他值按 `"xpath"` 处理。API 搜索、选集请求的自定义请求头应分别写在各自的 `request.headers` 中。

### `type` 与片库筛选

| `type` 值 | 显示分类 |
| --- | --- |
| `movie` / `film` | 电影 |
| `tv` / `drama` / `series` | 剧集 |
| `anime` / `animation` | 动漫 |
| `documentary` / `doc` | 纪录片 |
| 其他值或空字符串 `""` | 仅在「全部」显示 |

注意：**留空与省略不同**；省略 `type` 会使用默认值 `"anime"`。

### 模板一：XPath 网页解析规则

下面假设搜索结果为 `<div class="search-item"><a href="/detail/1">影片名</a></div>`，详情页中每个 `<div class="playlist">` 包含一条线路的剧集 `<a href="/play/1">第1集</a>`。

```json
{
  "api": "10",
  "type": "movie",
  "name": "示例网页源",
  "version": "1.0.0",
  "baseURL": "https://example.com",
  "searchMode": "xpath",
  "chapterMode": "xpath",
  "usePost": false,
  "useLegacyParser": false,
  "referer": "https://example.com/",
  "userAgent": "",
  "searchURL": "https://example.com/search?wd=@keyword",
  "searchList": "//div[@class='search-item']",
  "searchName": ".//a",
  "searchResult": ".//a",
  "chapterRoads": "//div[@class='playlist']",
  "chapterResult": ".//a"
}
```

- `searchURL` 必须是完整公网 URL；`@keyword` 会被替换为 URL 编码后的搜索词。`usePost` 默认 `false`；设为 `true` 时，将 URL 查询参数作为表单 POST 提交。
- `searchList` 从搜索页选出每条结果容器；`searchName` 相对此容器选择名称元素，客户端读取其文本；`searchResult` 选择带 `href` 的链接元素，客户端读取其 `href`。**不要在链接选择器末尾加 `/@href`**，名称也不必加 `/text()`。
- `chapterRoads` 从详情页选出各线路容器；`chapterResult` 在每个容器内选择剧集 `<a>` 元素，读取文本作为集名、`href` 作为播放入口；相对链接按 `baseURL` 补全。
- `class` 精确匹配仅适用于上面的示例 HTML；实际网页有多个 class 时需调整 XPath。应检查原始响应 HTML，搜索页或选集完全由 JavaScript 渲染时，这组静态选择器不会自动执行网页脚本。

### 模板二：JSON API 规则

以下假设搜索响应的 `list` 数组含 `vod_name`、`vod_id`；详情接口用 `ids` 接收该 ID，响应中 `list[0]` 含 `vod_play_from`、`vod_play_url`。这些是**示例接口响应字段**，应按自己的接口修改 JSONPath。

```json
{
  "api": "10",
  "type": "movie",
  "name": "示例 API 源",
  "version": "1.0.0",
  "baseURL": "https://example.com",
  "searchMode": "api",
  "chapterMode": "api",
  "useLegacyParser": false,
  "referer": "https://example.com/",
  "userAgent": "",
  "searchApiConfig": {
    "request": {
      "method": "GET",
      "url": "https://example.com/api.php/provide/vod/",
      "headers": {},
      "query": { "ac": "detail", "wd": "@keyword" },
      "bodyType": "none"
    },
    "listPath": "$.list[*]",
    "namePath": "$.vod_name",
    "sourcePath": "$.vod_id"
  },
  "chapterApiConfig": {
    "request": {
      "method": "GET",
      "url": "https://example.com/api.php/provide/vod/",
      "headers": {},
      "query": { "ac": "detail", "ids": "@source" },
      "bodyType": "none"
    },
    "format": "delimited",
    "roadNamesPath": "$.list[0].vod_play_from",
    "roadEpisodesPath": "$.list[0].vod_play_url",
    "roadSeparator": "$$$",
    "episodeSeparator": "#",
    "fieldSeparator": "$"
  }
}
```

`searchApiConfig` 的 `listPath` 从整份响应取结果列表，`namePath` / `sourcePath` 相对每条结果取名称、来源值；来源值通过 `@source` 传给选集请求。默认路径分别为 `$.data[*]`、`$.name`、`$.url`。可选 `sourceTemplate` 默认为空；设置后会将其中的 `@source` 替换为编码后的来源值，适合把 ID 转为详情页 URL。

两种请求的 `request` 均支持 `GET` / `POST`（默认 `GET`），`headers` / `query` 默认 `{}`；POST 可设 `bodyType: "json"` 或 `"form"` 并提供 `body`，默认 `"none"`。URL、查询参数和请求体可使用相应的 `@keyword` / `@source`，查询参数交给 `query` 编码即可。JSONPath 支持属性、数组索引、`[*]` 和带引号的键，不支持过滤表达式或递归下降。

**选集格式：**

- **`delimited`**：上例用 `roadNamesPath` / `roadEpisodesPath` 读取线路名与剧集串。默认 `$$$` 分线路、`#` 分集、`$` 分集名与 URL，例如 `第1集$https://example.com/1.m3u8#第2集$https://example.com/2.mp4`；线路名与剧集串按顺序对应，三个分隔符均不可为空。
- **单部纯直链**：剧集串也可直接为 `https://example.com/movie.m3u8` 或 `.mp4`，无需 `$` 分隔符，单条自动命名「正片」。最终播放入口为媒体直链时绕过 WebView，支持 **0ms 解析直通起播**（指省去网页解析等待，实际首帧仍取决于网络与播放器缓冲）。
- **`nested`**（默认）：接口直接返回线路和剧集数组时，将上例的 `chapterApiConfig` 替换为下面的配置。此处假设响应为 `data.roads[]`，每条线路有 `name` 和 `episodes[]`，每集有 `name`、`url`；下列映射路径均为默认值。`roadsPath` 设为 `""` 可将整份响应作为单线路根节点。

```json
{
  "request": {
    "method": "GET",
    "url": "https://example.com/api/detail",
    "query": { "id": "@source" }
  },
  "format": "nested",
  "roadsPath": "$.data.roads[*]",
  "roadNamePath": "$.name",
  "episodesPath": "$.episodes[*]",
  "episodeNamePath": "$.name",
  "episodeUrlPath": "$.url"
}
```

**可选播放页模板：**需要拼接播放页时，在 `chapterApiConfig` 内加入 `episodePage`，例如 `"episodePage": {"url": "https://example.com/play", "query": {"id": "@source", "line": "@roadNumber", "episode": "@episodeNumber"}}`。它会替代原始剧集 URL；还可用 `@episodeUrl`（提取的原始 URL）、从 `0` 起算的 `@roadIndex` / `@episodeIndex`，或从 `1` 起算的 `@roadNumber` / `@episodeNumber`。`variables` 可按 JSONPath 从整份选集响应提取额外变量，例如 `"variables": {"videoId": "$.data.id"}`，在模板中用 `@videoId`。`nested` 模式若完全由模板生成播放页，可将 `episodeUrlPath` 设为 `""`。

### 可选验证页检测

在规则顶层加入 `antiCrawlerConfig`，例如按页面文字检测验证页：

```json
{
  "antiCrawlerConfig": {
    "enabled": true,
    "captchaType": 1,
    "captchaDetectType": 2,
    "captchaDetectValue": "请完成验证",
    "captchaImage": "//img[@id='captcha']",
    "captchaInput": "//input[@name='captcha']",
    "captchaButton": "//button[@type='submit']",
    "captchaScript": ""
  }
}
```

默认 `enabled = false`；`captchaDetectType` 为 `1` XPath（默认）、`2` 文本、`3` 正则；`captchaType` 为 `1` 图片验证码（默认）、`2` 自动点击按钮、`3` 自定义 JavaScript（使用 `captchaScript`）。各选择器、检测内容和脚本默认均为空，需按实际页面填写。

开启并命中验证页检测后，搜片卡片会出现「手动验证」入口，在网页中完成验证后可重试。**验证 Cookie 仅保存在本机当前会话内存，不上传服务器**，重启后需重新验证。

### 自建规则仓库

仓库目录示例：`https://example.com/rules/`。在该目录放置 `index.json` 和各规则文件；索引最小示例：

```json
[
  {
    "name": "示例网页源",
    "version": "1.0.0",
    "useNativePlayer": true,
    "author": "示例作者"
  }
]
```

客户端按索引的 `name` 下载同目录的 `<name>.json`，因此上例必须对应 `示例网页源.json`，内容可使用模板一；索引本身不包含完整规则。可选 `lastUpdate` 默认 `0`、`antiCrawlerEnabled` 默认 `false`。导入仓库时填目录或其 `index.json` 地址，使用可直接返回文件内容的 raw 地址；不支持 GitHub 仓库网页地址，也不要附带查询参数或片段。

### 安全与限额

- 仅允许公网 **`http` / `https`** 地址；拒绝 `localhost`、内网主机名、私网及其他非公共 IP，也不接受 URL 中的用户名或密码。`baseURL` 与搜索地址必须有效，下载规则还会校验 DNS 结果和每次重定向目标。
- 单次导入上限 **`5 MiB` / `200` 条规则**；文本、文件和单个下载响应受大小限制，Base64 解码后的内容也会检查大小。仓库批量导入最多选择 `200` 条，单个规则下载上限为 `5 MiB`。
- 规则应只指向你有权使用的站点或接口，勿在规则或公开仓库中放入账号凭据、Cookie 或密钥。

---

## 🛠️ 本地开发与构建

当前活跃的新客户端位于仓库的 [`client/`](client/) 目录：

```bash
# 1. 进入新客户端目录安装依赖
cd client
flutter pub get

# 2. 快速静态分析与单元测试（仓库根目录）
cd ..
scripts/fast_check.sh

# 3. 构建 Android ARM64 Release APK
cd client
flutter build apk --release --split-per-abi --target-platform android-arm64
```

iOS 无签 IPA 构建由 [`.github/workflows/ios-release.yml`](.github/workflows/ios-release.yml) 在每次正式发布标签推送时自动触发并挂载到对应的 GitHub Release。

---

## 📂 仓库结构

- [`client/`](client/)：星辰客户端唯一活跃开发、测试与发布主线（Flutter + Android Media3 Kotlin 原生桥接 + iOS SwiftPM 工程）
- [`scripts/`](scripts/)：一键检查（`fast_check.sh`）、正式/RC 打包验签上传（`release_android.sh`）与更新清单生成脚本
- [`updates/`](updates/)：应用内更新检查清单（`latest.json`）
- [`docs/`](docs/)：架构说明、发版记录（`docs/releases/`）与截图资源

---

## 📄 开源许可与致谢

- 播放器部分 UI 组件与弹幕设置面板参考并遵循 [Kazumi](client/lib/kazumi/LICENSE) 开源许可协议。
- 仅用于个人与亲友间的同步观影学习与技术交流，请遵守相关平台服务条款与版权法规。

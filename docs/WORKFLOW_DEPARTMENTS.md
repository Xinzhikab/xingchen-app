# 星辰（sw_app）多部门协作与发版工作流规范

> 复刻自「轻数（OpenNutriTracker）」成熟工作流，结合星辰实际模块边界定型。
> 唯一活跃工程目录：`D:\MrLin\Documents\yiqikan\sw_app`（切勿修改上层 `app/`、`ui_shell/`、`android/`、`syncwatch-app/`、`SyncWatch-main/` 等历史目录）。

---

## 一、总控与双引擎省额度规则

1. **单一入口**：老板只与 1 个 **总控秘书**窗口（Antigravity / Gemini 4 Neon）沟通，下达需求、截图反馈、拍板选项、真机验收、指令发版。
2. **按需单开，绝不齐开**：各业务部门窗口平时休眠（零消耗），每次仅按需唤醒 **1～2 个**相关部门，严禁全员并发读仓烧额度。
3. **双引擎分工**：
   - **Antigravity（Gemini 4 Neon）**：默认主力（0 GPT 额度）—— 读工程、方案规划、UI 视觉优化、常规业务开发、总控验收、合包编译装机与 Git 发版。
   - **Codex（默认 `gpt-6.2-astra` / low，重难攻坚按需提档）**：仅用于单点硬核逻辑施工、复杂协议/并发排查与测试补齐。
4. **标准闭环**：`只读排查出方案` → `老板拍板` → `对应部门按边界施工 + 定向测试` → `总控验收` → `7 号部合包装机` → `老板真机确认` → `老板指令后 Git 发版`。

---

## 二、7 个部门职责与严格文件边界（零重叠）

> **跨界红线**：1～6 号部门**严禁**修改 `pubspec.yaml` 版本号、**严禁**并发运行 Gradle 编译、**严禁**擅自装机或推送 Git；统一由 **7 号视觉底盘、更新与发版总控部** 收口。

| 编号 | 部门 | 负责范围（严格文件边界） | 对应测试 |
|---|---|---|---|
| **1 号** | 🎬 同步播放与房间核心部 | `lib/screens/room.dart`、`lib/screens/player/player_page.dart`、`lib/player/`（`duration_format.dart`、`player_adjustment_hud.dart`、`player_gesture_detector.dart`、`player_settings_panel.dart`、`player_subtitle_sheets.dart`、`player_tuning.dart`、`video_scale_mode.dart`）、`lib/subtitle_service.dart`、`lib/pip_service.dart`、`android/.../MediaPlaybackService.kt` | `test/subtitle_search_test.dart`、`test/control_permissions_test.dart` |
| **2 号** | 💬 直播与弹幕互动部 | `lib/live_service.dart`、`lib/screens/live.dart`、`lib/player/live_danmaku_client.dart`、`lib/player/live_shield_sheet.dart`、`lib/player/danmaku_sticker_store.dart`、`android/.../DouyinSignBridge.kt`、`android/.../DanmakuOverlayManager.kt`、`android/app/src/main/assets/douyin_sign.js` | `test/live_service_test.dart`、`test/danmaku_features_test.dart` |
| **3 号** | 📺 屏幕共享与音视频通话部 | `lib/screens/screen_share.dart`、`lib/voice.dart`、`lib/voice_note_service.dart`、`lib/player/video_call_overlay.dart`、`android/.../ScreenShareService.kt`、`android/.../SystemAudioBridge.kt`、`android/.../RemoteInputService.kt` | `test/screen_share_sdp_test.dart` |
| **4 号** | 🗂️ 片库、夸克与红果短剧部 | `lib/library_meta.dart`、`lib/quark_cache.dart`、`lib/quark_scanner.dart`、`lib/scraper.dart`、`lib/hongguo_api.dart`、`lib/hongguo_prefetch.dart`、`lib/screens/library.dart`、`lib/screens/quark.dart`、`lib/screens/hongguo.dart`、`lib/screens/source.dart`、`lib/screens/scan_preview.dart`、`lib/screens/media_archive.dart`、`android/app/src/main/java/com/hongguo/**`、`android/app/src/main/assets/upstream.json` | `test/quark_path_test.dart`、`test/season_parse_test.dart`、`test/hongguo_bookmark_test.dart` |
| **5 号** | 🏠 首页、伴侣社交与设置部 | `lib/home_tab.dart`、`lib/screens/home.dart`、`lib/screens/watch_history.dart`、`lib/screens/couple_stats.dart`、`lib/screens/profile.dart`、`lib/screens/settings.dart`、`lib/screens/login.dart`、`lib/screens/connect.dart`、`lib/screens/admin.dart` | 按改动补测 |
| **6 号** | 🔌 会话通信与服务端适配部 | `lib/session.dart`、`lib/log.dart`、上层 `../deploy/` 服务端脚本（NAS 服务端仅做本地修改与语法检查，由老板部署生效） | `test/properties/all_bugs_pbt_test.dart`（联调项） |
| **7 号** | 🎨 视觉底盘、更新与发版总控部 | `lib/main.dart`、`lib/theme.dart`、`lib/app_theme_color.dart`、`lib/ui_tuning.dart`、`lib/widgets.dart`、`lib/update_service.dart`、`lib/screens/update.dart`、`android/.../MainActivity.kt`、`pubspec.yaml`、`.github/workflows/release.yml`、`docs/release-notes/`、`t3.json` | `test/update_service_test.dart`、`test/perf_benchmark_test.dart`、`test/properties/all_bugs_pbt_test.dart` |

---

## 三、开发、装机与发版红线

### 1. 协作与代码质量
- **精准动刀**：只改点到的那一处，不顺手改无关字号/样式；场景行为取舍（如自动隐藏时长、暂停表现、续播行为等）逐个问清老板，一次问一个。
- **验证门禁**：每次改动必须跑定向 `flutter analyze <files>` + 针对性 `flutter test --no-pub <tests>`；典型 Bug 尽量补进 `test/properties/all_bugs_pbt_test.dart`。
- **高频日志去重**：播放/轮询路径加日志必须带指纹去重，避免刷屏拖慢播放。

### 2. 真机覆盖安装红线
- **严禁 `adb uninstall`**，一律同签名 `adb install -r` 覆盖安装，保留全部本地数据。
- **不擅自 `am force-stop`** 打断用户当前界面（装完或按用户指示再启动）。
- **设备约束**：仅允许安装到主力测试机 **`V2527A`（`10AFC7219J002EC`）**，**严禁安装到黑名单设备 `LX04`（`21065/B0RQ41177`）**；每次装机前先跑 `adb devices` 核对序列号。

### 3. 纯净 Git 与云端固定签名发版
仅在老板明确指令「git更新 / 发版」时，由 **7 号部** 执行：
1. 递增 `pubspec.yaml` 版本号（名 +0.0.1，build +1），并创建 `docs/release-notes/vX.Y.Z.md`（正文用 `{{APK_MB}}` 占位，CI 自动填充包体大小）。
2. **显式按文件路径 `git add`**（严禁 `git add .`），严格排除 `*.apk`、`build/`、`android/build/`、`.env`、`*.jks`、`*.keystore`、`key.properties`、`local.properties` 及根目录散落截图/临时脚本。
3. `git fetch origin` 对齐远程 → 提交 `main` → 推送并打标 `git tag vX.Y.Z && git push origin vX.Y.Z`，触发 GitHub Actions 云端固定签名编译并发布 Release。

# 星辰 iOS 构建与验收

在仓库的 `client/` 目录使用 Flutter 3.50.3、Xcode 和 CocoaPods。先运行 `flutter pub get`，再运行 `flutter build ios --release --no-codesign`。Flutter 会先迁移工程，再执行 CocoaPods 安装。调试和运行 RunnerTests 时打开 `ios/Runner.xcworkspace`。

**系统下限**　源码的 Podfile、Debug、Profile 和 Release 均写入 13.0。Flutter 3.50.3 的 `ios_deployment_target_migration.dart` 会将 Podfile 和 Xcode 工程升到 15.0。SDK 的 `podhelper.rb` 和当前 `video_player_avfoundation` 也要求 15.0。直接在未经迁移的工程中运行 `pod install` 会遇到版本冲突。当前构建仅面向 iOS 15 及以上，实际下限见 Actions 摘要中的 MinimumOSVersion。构建后的自动迁移不需要提交。

## 依赖核查

项目在 pubspec.yaml 启用 Swift Package Manager。Flutter 3.50.3 只对缺少 Package.swift 的插件回退到 CocoaPods，当前包括 flutter_foreground_task、flutter_inappwebview_ios、open_filex 和 saver_gallery。保留 Podfile，post_install 将各 Pod 的下限提升到 Runner 的平台版本，保留更高要求。

| podspec 下限 | 插件 |
| --- | --- |
| 8.0–11.0 | flutter_foreground_task、open_filex、flutter_volume_controller、saver_gallery |
| 12.0 | audio_session、audio_service、connectivity_plus、file_picker、flutter_inappwebview_ios、package_info_plus、sqflite_darwin、wakelock_plus |
| 13.0 | media_kit_video、shared_preferences_foundation、url_launcher_ios |
| 15.0 | video_player_avfoundation |

- 上述 16 个插件的注册类名互不重复。file_picker 通过 SwiftPM 引入 DKImagePickerController，flutter_inappwebview_ios 引入 OrderedSet。path_provider_foundation 走 FFI。仅声明 Android、Linux、macOS 或 Windows 的插件不参与 iOS 注册。ech_http 通过构建钩子下载 iOS SDK 并编译 C++ 桥，需要 CMake 和 Xcode。
- Predidit/media-kit 的 `733f5d6b87fdec8773bd13b89225cbd54df2ccc3` 没有 libs 目录和 media_kit_libs_ios_video 包。media_kit/hook/build.dart 使用 native_bundles.json 中的 ios_arm64 清单下载并校验 0.7.0 视频版 XCFramework，选择设备切片并交给 Flutter 嵌入。media_kit_video 提供纹理输出，动态绑定同一份 Mpv。重复引入另一套 libmpv 存在同名框架和 ABI 冲突风险。
- media_kit_video 通过 SwiftPM 的 Mpv 产品编译 common/mpv 下的 C 绑定。运行时仍需加载构建钩子提供的动态库，CI 因此保留 Runner、App.framework 和 Frameworks/Mpv.framework/Mpv 检查。

## 无签 IPA

推送 `client-release-*` 标签或从 `feature/source-picker` 推送正式版构建提交时自动构建。手动运行时请选定待构建的分支或标签，`release_tag` 仅接受客户端正式版或 RC 标签，且必须指向本次构建的提交。留空时仅保留 14 天的 Artifact。校验通过后才会替换已有 Release 的同名 IPA 和校验文件。构建不提供签名身份或描述文件，安装端需自行处理签名和系统兼容性。

## 设备回归

1. 运行 RunnerTests 的 Keychain 读写、覆盖、清理与隔离测试。分别登录星辰与 B 站，冷启动恢复后退出，确认重新进入时会话已清理。
2. 确认邀请口令只在本机粘贴。验证后台返回时房间重连，检查设置中没有 APK 安装、电池优化和 Android 通知授权入口。
3. 播放网盘直链、B 站分离音视频及直播。验证声音、首帧、横竖屏、亮度恢复和后台音频。
4. 选择头像，记录观影画面并重启。检查相册编辑、删除、拒绝照片权限和授权时退出账号。Photos 仅在授权后再次确认账号有效才提交写入，系统已接受的仅添加写入无法撤回。

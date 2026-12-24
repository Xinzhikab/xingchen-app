# Release 记录

每个正式版本建立一份记录，至少包含版本号、提交号、分支、APK 路径、GitHub 地址、SHA-256、构建命令和验收结果。

## 最新版本
- [v1.0.14+15（已发布）](v1.0.14-20261224.md)
- [v1.0.13+14（已发布）](v1.0.13-20261224.md)
- [v1.0.12+13（已发布）](v1.0.12-20261224.md)
- [v1.0.11+12（已发布）](v1.0.11-20261224.md)
- [v1.0.10+11](v1.0.10-20261224.md)

## 发布门禁
1. `flutter analyze`
2. `flutter test`
3. `flutter build apk --release`
4. `aapt dump badging` 检查包名、版本和应用名称
5. `aapt dump permissions` 检查网络权限
6. 实体机安装、登录、注册和断网恢复
7. GitHub Release 上传
8. 下载后 SHA-256 复核

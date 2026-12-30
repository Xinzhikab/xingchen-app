# v1.1.24 (+140) 正式发布与实机验收

- 已发布为 [GitHub Latest](https://github.com/Xinzhikab/xingchen-app/releases/latest)。[ARM64 APK](https://github.com/Xinzhikab/xingchen-app/releases/download/client-release-20261230-v1.1.24/xingchen-v1.1.24-arm64-v8a.apk) · [发版记录](../releases/v1.1.24-20261230.md) · [上一版交接](archive/2026-12-30-v1.1.23.md)。
- 构建提交 `622b6ec`。Flutter 分析 0 错误、0 警告，测试 403 通过、3 项条件跳过。Manifest、ARM64 ABI、正式证书 v2、GitHub 回下载 `cmp` 与[更新清单](../../updates/latest.json)校验通过。
- APK 56,171,318 字节，SHA-256 `bdf660c311ec7f370a987dd38d1bba86979c357bf536cfc30286a5232051aa01`。

## 外部验收

1. 在 vivo 手机从 v1.1.23 检测更新，覆盖安装并确认设置与历史记录保留。
2. 检查添加片源四行图标对齐，连续浏览片库后确认本地影视资料命中日志不刷屏。
3. 分别复现无权限与网络超时的选片场景，确认提示和诊断记录可区分，成功路径仍可进入播放器。
4. 主动上传诊断，核对环境摘要与选片、直播、B站、弹幕及更新失败记录。继续回归多人直播、B站视频联播与切源弹幕。

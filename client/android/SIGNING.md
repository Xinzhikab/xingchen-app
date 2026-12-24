# Android 正式签名

Release 构建不再默认使用 Debug signing。构建机必须提供以下四项环境变量，或在本地创建未提交的 `keystore.properties`。

```text
XINGCHEN_KEYSTORE_PATH
XINGCHEN_KEYSTORE_PASSWORD
XINGCHEN_KEY_ALIAS
XINGCHEN_KEY_PASSWORD
```

本地也可以复制 `keystore.properties.example` 为 `keystore.properties`，然后填入真实值。不要把 keystore、密码或私钥提交到仓库。

GitHub Actions 使用同名的 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS` 和 `ANDROID_KEY_PASSWORD` secrets。没有这些 secrets 时，CI 仍会运行分析和测试，但会跳过签名 Release 构建并发出警告。

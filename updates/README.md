# 星辰应用内更新

客户端读取 jsDelivr 的 `feature/source-picker` 分支清单。正式 ARM64 版通过签名、Manifest、ABI 和回下载逐字节校验后，上传脚本生成本地 `updates/latest.json`。发布者确认后将清单提交并推送到该分支。RC 和通用 APK 发布不会改动清单。

镜像地址可通过发版环境变量 `UPDATE_MIRRORS_JSON` 提供，也可单独更新清单的 `mirrors`。支持项目自有的 `*.xzkb0703.xyz` 子域名、GitHub 资产域名和客户端内置镜像域名。R2 或 OSS 可绑定项目子域名，使用 HTTPS 提供同一份已验签的 APK，保留其字节数和 SHA-256。`downloadUrl` 必须保留为本仓库对应版本的 GitHub Release 资产。换版时应为新 APK 配置对应镜像地址。不要把长期访问凭据放进公开清单。

清单在同目录临时文件中生成，校验 JSON 后原子替换。若写入失败，发布输出会给出单独补生成的命令，已发布的 GitHub Release 和旧清单保持可用。请在下一次运行发版脚本前，将新清单随正式发版文档一起提交。

客户端在 CDN 清单不可用或没有适用更新时尝试其他元信息来源，最终查询 GitHub Latest。GitHub 兜底要求正式说明保留 `星辰客户端 版本+构建号` 行，或同时提供独立的 `Build-Number: 构建号` 行和正式版本标签。资产须为 `xingchen-v版本-arm64-v8a.apk`，并带 GitHub 提供的 SHA-256 摘要。浏览器下载由用户在系统外处理。应用内安装只使用已校验的文件，并由 Android 验证更新签名。

# 星辰小测服房间与登录解绑补丁

仅用于 xingchen-smoke 信令服务，基于 20261223 快照。不要操作旧服。服务端文件为 src 下的 access.js、community.js、quickwin.js、room.js、server.js。客户端配套版本为 1.0.21+22。

## 影响与顺序

部署前记录镜像摘要、挂载路径、服务版本和影响时间，做好代码备份及 SQLite 一致性备份。使用 SQLite 在线备份或停写后备份完整数据目录，验证备份可读。重启信令服务会短暂中断所有在线连接。无需改表或清空会话。已被旧版删除的会话无法恢复，用户需再登录一次。

在 NAS 对应源码的隔离副本根目录操作。设置 PATCH_DIR 为补丁解压目录的绝对路径，使用 Node 26.13.1 或该服务支持的更新版本。先核对版本，任一步失败均停止部署并核对差异。不要覆盖本地定制代码。

	auto_apply_room_patch() {
	  sha256sum -c "$PATCH_DIR/before.sha256" &&
	  git apply --check "$PATCH_DIR/server.patch" "$PATCH_DIR/tests.patch" &&
	  git apply "$PATCH_DIR/server.patch" "$PATCH_DIR/tests.patch" &&
	  sha256sum -c "$PATCH_DIR/after.sha256" &&
	  npm ci --ignore-scripts --no-audit --no-fund &&
	  node --test test/room-isolation.test.js test/access.test.js test/integration.test.js test/quickwin.test.js test/sqlite-local-chat.test.js
	}
	auto_apply_room_patch

在完整源码上再执行 npm test，核对任何失败。此次脱敏快照缺少 source-v2/credentials 等依赖，原版与修复版均有 77 项失败，不能替代完整环境验证。若部署目录缺少测试文件，请先在匹配版本的完整源码中验证，通过后仅将 5 个变更源码文件带入原镜像构建流程。保留原挂载、配置、网络和数据目录，只更新小测服信令服务。

## 验收与回滚

1. 使用测试账号与新建测试房，确认房主、在线成员、离线成员在删房后仍能恢复有效登录，页面回到未入房、红点，播放停止。其他房间不受影响。另测批准退房和踢人。
2. 原房号不得复用，旧房间媒体请求和旧连接不能继续访问。原房主可使用新建房码创建新房。主动登出、封禁、过期仍使会话无效。不要记录口令或凭据。
3. 若出现异常，切回备份镜像和原配置。回滚代码不会复原已删除房间。恢复数据库前先确认影响范围，避免覆盖上线后的有效写入。

## 客户端联调

fixture.cjs 只用于本地测试，勿放进生产镜像。在星辰客户端仓库的 client 目录执行以下命令，其中 XC_SERVER_DIR 指向已应用补丁并安装测试依赖的完整服务端目录。

	XC_SERVER_DIR=/absolute/path/to/server flutter test --no-pub -r expanded test/room_detach_integration.dart

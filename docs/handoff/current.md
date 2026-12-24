# 发布整改任务卡

## 目标
把星辰客户端从“能构建和上传”整理到“可复核、可交接、可持续发布”的状态。

## 背景资料
- 项目总览：`PROJECT.md`
- 协作规则：`AGENTS.md`
- 最新提交：`ec39a7c chore: harden release signing and CI`
- 最新 Release：`client-release-20261224-v1.0.10`

## 范围
- 整理项目入口、任务卡、决策和发布记录
- 配置正式签名的安全注入方式
- 增加实体机回归入口和发布校验
- 将网络日志悬浮窗置于应用根层并避开底栏点击区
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
- 通过门禁的新版 APK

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
- 正式签名配置已改为 keystore.properties 或环境变量注入，临时 keystore 验证通过，正式 keystore 尚未提供
- GitHub Actions 已加入分析、测试和条件签名构建，缺少 Secrets 时会跳过发布构建并告警
- 网络日志悬浮窗已移到根 Stack 顶层，底部保留 80dp 安全距离
- 尚未完成实体 Android 设备回归
- 尚未确认生产服务入口
- CI 已建立，但签名 Release 需要配置 GitHub Secrets

## 风险
包名已改为 `top.syncwe.xingchen`，旧包无法直接覆盖升级。正式签名配置完成前，Release APK 不适合作为长期分发版本。

## 下一步
1. 在 GitHub Actions 配置四个签名 Secrets
2. 增加 `adb` 实体机回归脚本并记录结果
3. 确认生产入口后再更新默认服务器策略

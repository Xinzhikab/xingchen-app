# 星辰项目总览

## 当前阶段
Flutter Android 客户端认证流程完善。

## 当前任务
[认证流程完善](docs/handoff/auth-20261224.md)

## 当前依据
- `client/lib/auth_service.dart` 的 Socket.IO 认证事件
- `client/lib/main.dart` 的登录弹窗
- `.t3-runs/server-source-20261223/ACCESS.md` 的服务端账号协议

## 里程碑
- 首页布局和底栏完成
- 登录弹窗完成
- 注册、找回密码真实接口已接入，正在完善客户端校验、反馈和测试

## 待决事项
- 注册成功后服务端默认状态可能为 `pending`，是否需要管理员审批由服务端策略决定

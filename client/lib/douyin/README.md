# 抖音片源接线

本目录独立提供视频解析、搜索、本机加密登录、收藏和页面；没有改动片源入口、房间接口、Provider 或直播目录。

- 星辰账号变更时 `await auth.bind(scope)`；临时断线 `auth.detach()`；星辰退出时 `await auth.logout(detach: true)`。`scope` 与 B 站一致使用服务端来源和账号的唯一标识。
- 同步调用 `DouyinFavoriteStore.instance.load(scope)`，退出时传 `null`；收藏保留在各星辰账号独立的 SharedPreferences 键下。
- 每个账号代次创建 `auth.service()`，销毁旧服务时调用 `close()`。`auth.apiHeaders` 可供直播复用；旧 provider 在 A→B→A 或退出时永久失效。本机抖音退出也会更新代次，应重建服务/页面。
- 入口使用 `DouyinWatchPage(auth: auth, service: service, onSelectVideo: ...)`。选择后用 `service.toPartySource(result.detail, result.source)` 得到 `PartySource.network`，仅分发经过校验的播放 URL、公开 Referer 和标题。
- 直播页直接复用 `DouyinAccount(auth)`；不得复制 Cookie 到自己的持久化层、NAS、房间消息、日志或通用 HTTP 默认 headers。

网页登录与网页内解析均需用户明确点击，不运行验证码绕过脚本。插件的 Android 无痕模式会删除所有 WebView 的 Cookie，而 iOS 无痕 Cookie 无法由现有 CookieManager 读取，因此页面使用普通 WebView，但进入前与退出后仅清理抖音域名的网页 Cookie；不会把加密槽 Cookie 回灌网页。退出清理与下一次进入串行。应用被系统强杀后，残余网页 Cookie 会在下次进入前清理。

`flutter test --no-pub test/douyin/` 全部采用离线合成数据与模拟 WebView；真实抖音网页扫码/验证码及风控行为仍需 Android/iOS 实机验收。

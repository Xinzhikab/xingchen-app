# Kazumi 详情与播放运行模块

片库经 SourceTab.openEntry 打开 InfoPage。移动端保留 Kazumi 的折叠头部、BangumiInfoCardV、InfoTabView 和观看入口，使用星辰的 Artwork、LibraryEntry、本机收藏及 PlaybackSheet。未接入 Kazumi 桌面窗口、插件或 Bangumi 账号服务。短评和关联依赖传入的资料。

Predidit/Kazumi 的未改动源码、声明和 GPLv3 许可保存在 client/third_party/kazumi/。此处仅维护运行中的适配代码。

RoomVideo 通过 VideoPage 使用 Kazumi 的 VideoPageLayout、VideoSidePanel、PlayerContentTabs、播放控制栏、进度条、手势和提示组件。上游提交 7f32341d3e9638f89f954c08556024049a981943，GPLv3。移动端适配层使用星辰房间权限、选集、投票和同步命令，视频输出沿用系统播放器与 MPV。来源和改动见 third_party/kazumi/NOTICE.md。

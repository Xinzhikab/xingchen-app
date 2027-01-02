# 星辰液态玻璃视觉适配

来源为 [ghn-ui](https://github.com/drgtdrgtgsd/ghn-ui/tree/125e667f338467acd5277e0d4fad3dc39b39530e)，提交 125e667f338467acd5277e0d4fad3dc39b39530e。完整 MITNC-1.0-GHN 通知保留在 client/third_party/ghn_ui/LICENSE，随 Flutter 资源分发。上游路径以 lib/widgets/ 为基准，目标组件在 client/lib/ui/liquid_glass/，同名 GLSL 在 client/shaders/。

|功能|上游|本地接线|状态与操作|降级及验证|
|---|---|---|---|---|
|四页签按压、滑动|origin_liquid_dock.dart 239–357、842–995，kyant_capsule_lens.frag|dock.dart，main.dart|主页面 index 与 _selectTab，取消还原，保留登录拦截|静态胶囊，双主题点击与拖动测试|
|渐进模糊|fast_top_edge_blur.dart 90–168，top_edge_blur.frag|shaders.dart，player_item.dart|沿用面板显隐、锁定与画中画状态，弹幕前绘制|原生 SurfaceView 不采样，使用渐变，真机核验边缘和弹幕|
|融球菜单与胶囊|glass_blur_popup_menu.dart 373–386、459–525，mochi_metaball_glass.dart，mochi_metaball_glass.frag|surfaces.dart，source_list.dart，player_panel_hold.dart，player_item_panel.dart|保留房间权限、片源选择、倍速回调与菜单持有和释放|以路径绘制，验证开关、选择和关闭|
|确认弹窗|ios26_glass_dialog.dart 149–153、340–363|surfaces.dart，main.dart|路由返回布尔值，确认后复核房间和账号|低动效跳过弹簧，测试返回和取消|
|开关及音量亮度|kyant_liquid_controls.dart 210–361、643–728|controls.dart，settings_page.dart，player_adjustment_hud.dart|设置原有存储回调，HUD 仅读取手势数值|半透明水珠，验证设置、数值、触摸穿透|

只适配外观和上述动效。使用 material_ui 与 Flutter 内置物理动画替代 liquid_glass_widgets、soft_edge_blur 及上游触感服务。保留星辰菜单焦点、键盘、播放器控制器与时间轴，不移入上游全局指针追踪、整页截图或音效。真机另核验横竖屏切换、首帧、切集释放、后台恢复和多人联播。

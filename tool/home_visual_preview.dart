import 'package:flutter/material.dart';

import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/screens/home_quick_actions.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart';

void main() => runApp(const HomeVisualPreview());

class HomeVisualPreview extends StatefulWidget {
  const HomeVisualPreview({super.key});

  @override
  State<HomeVisualPreview> createState() => _HomeVisualPreviewState();
}

class _HomeVisualPreviewState extends State<HomeVisualPreview> {
  static const _darkDefault = bool.fromEnvironment('PREVIEW_DARK');
  static const _loadingDefault = bool.fromEnvironment('PREVIEW_LOADING');
  static const _errorDefault = bool.fromEnvironment('PREVIEW_ERROR');
  static const _emptyDefault = bool.fromEnvironment('PREVIEW_EMPTY');

  bool _dark = _darkDefault;
  bool _loading = _loadingDefault;
  bool _error = _errorDefault;
  bool _empty = _emptyDefault;

  @override
  void initState() {
    super.initState();
    if (_dark) AppThemeColor.setNightMode(true);
  }

  void _toggleDark() {
    setState(() => _dark = !_dark);
    AppThemeColor.setNightMode(_dark);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      home: AppStarfieldBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(17, 18, 17, 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '房间 203',
                        style: TextStyle(
                          color: P.ink,
                          fontSize: 27,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '切换浅色/深色',
                      onPressed: _toggleDark,
                      icon: Icon(_dark ? Icons.light_mode : Icons.dark_mode),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                AppSquircleCard(
                  padding: const EdgeInsets.all(16),
                  color: P.surface,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('当前播放', style: T2.caption),
                      const SizedBox(height: 6),
                      Text('星际穿越 · 预览状态', style: T2.titleSmall),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(value: _empty ? null : .42),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loading ? null : () {},
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(_loading ? '恢复连接中…' : '进入房间'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text('房间快捷入口', style: T2.titleSmall),
                    const Spacer(),
                    if (_error)
                      Text(
                        '连接失败',
                        style: TextStyle(color: P.danger, fontSize: 12),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                HomeQuickActions(
                  actions: [
                    HomeQuickAction(
                      title: '房间成员',
                      subtitle: _empty ? '等待成员加入' : '2 人在线',
                      icon: Icons.people_alt_outlined,
                      preview: HomeAvatarPreview(count: _empty ? 0 : 2),
                      onTap: _empty ? null : () {},
                    ),
                    HomeQuickAction(
                      title: '片库预览',
                      subtitle: _empty ? '暂无片源' : '12 部可选',
                      icon: Icons.movie_outlined,
                      preview: const HomePosterPreview(),
                      onTap: () {},
                    ),
                    HomeQuickAction(
                      title: '房间聊天',
                      subtitle: _error ? '暂时无法连接' : '进入共享空间',
                      icon: Icons.forum_outlined,
                      preview: const HomeWavePreview(),
                      onTap: _error ? null : () {},
                    ),
                    HomeQuickAction(
                      title: '观看记录',
                      subtitle: '继续上次进度',
                      icon: Icons.event_note_outlined,
                      preview: const HomeDatePreview(),
                      onTap: () {},
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                AppSquircleCard(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilterChip(
                        label: const Text('加载中'),
                        selected: _loading,
                        onSelected: (value) => setState(() => _loading = value),
                      ),
                      FilterChip(
                        label: const Text('错误'),
                        selected: _error,
                        onSelected: (value) => setState(() => _error = value),
                      ),
                      FilterChip(
                        label: const Text('空房间'),
                        selected: _empty,
                        onSelected: (value) => setState(() => _empty = value),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'settings_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    required this.room,
    required this.join,
    required this.activity,
  });
  final Room? room;
  final VoidCallback join;
  final ValueChanged<String> activity;

  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    final colors = Theme.of(context).colorScheme;
    Widget item(
      IconData icon,
      String title,
      VoidCallback onTap, [
      String? detail,
    ]) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: Icon(icon, color: colors.onSurfaceVariant),
        title: Text(title),
        subtitle: detail == null ? null : Text(detail),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      );
    }

    final bottom = MediaQuery.paddingOf(context).bottom;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 18, 16, 28 + bottom),
        children: [
          Text('我的', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 16),
          Card(
            elevation: 0,
            color: colors.primaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              leading: CircleAvatar(
                radius: 28,
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
                child: const Icon(Icons.person_outline_rounded, size: 30),
              ),
              title: Text(
                auth.username ?? '已登录',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(auth.adminPage?.host ?? '星辰账号'),
            ),
          ),
          const SizedBox(height: 14),
          _sectionLabel(context, '我的内容'),
          Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                item(
                  Icons.meeting_room_outlined,
                  '我的房间',
                  join,
                  room == null
                      ? '加入房间'
                      : '当前 · ${room!.id}${auth.ownedRoomId == null ? '' : '  ·  自建 ${auth.ownedRoomId}'}',
                ),
                const Divider(height: 1, indent: 56),
                item(
                  Icons.history_rounded,
                  '观看历史',
                  room == null ? join : () => activity('观看历史'),
                ),
                const Divider(height: 1, indent: 56),
                item(
                  Icons.favorite_border_rounded,
                  '我的收藏',
                  room == null ? join : () => activity('我的收藏'),
                  '仅保存在本机，按房间分别显示',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _sectionLabel(context, '应用'),
          Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            child: item(
              Icons.settings_outlined,
              '设置',
              () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      SettingsPage(scope: auth.accountScope, room: room),
                ),
              ),
              '播放、弹幕、连接和资料设置',
            ),
          ),
          const SizedBox(height: 14),
          _sectionLabel(context, '帮助与关于'),
          Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                item(
                  Icons.help_outline_rounded,
                  '使用帮助',
                  () => ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('帮助中心即将支持'))),
                ),
                const Divider(height: 1, indent: 56),
                item(
                  Icons.info_outline_rounded,
                  '关于星辰',
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          SettingsPage(scope: auth.accountScope, room: room),
                    ),
                  ),
                  '版本信息与隐私说明',
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: auth.logout,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('退出登录'),
          ),
        ],
      ),
    );
  }

  static Widget _sectionLabel(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

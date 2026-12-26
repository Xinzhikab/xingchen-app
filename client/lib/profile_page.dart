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
    Widget link(
      IconData icon,
      String title,
      VoidCallback tap, [
      String? detail,
    ]) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: detail == null ? null : Text(detail),
      trailing: const Icon(Icons.chevron_right),
      onTap: tap,
    );
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('我的', style: Theme.of(context).textTheme.headlineSmall),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text(auth.username ?? '已登录'),
            subtitle: Text(auth.adminPage?.host ?? '星辰账号'),
          ),
          Card(
            color: Colors.white,
            elevation: 0,
            child: Column(
              children: [
                link(
                  Icons.meeting_room_outlined,
                  '我的房间',
                  join,
                  [
                    room == null ? '加入房间' : '当前 · ${room!.id}',
                    if (auth.ownedRoomId != null) '自建 · ${auth.ownedRoomId}',
                  ].join('  '),
                ),
                for (final (icon, title) in [
                  (Icons.history, '观看历史'),
                  (Icons.favorite_border, '我的收藏'),
                ])
                  link(
                    icon,
                    title,
                    room == null ? join : () => activity(title),
                    title == '我的收藏' ? '仅保存在本机，按房间分别显示' : null,
                  ),
                link(
                  Icons.settings_outlined,
                  '设置',
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          SettingsPage(scope: auth.accountScope, room: room),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextButton.icon(
            onPressed: auth.logout,
            icon: const Icon(Icons.logout),
            label: const Text('退出登录'),
          ),
        ],
      ),
    );
  }
}

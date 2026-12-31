import 'package:material_ui/material_ui.dart';

import '../auth_service.dart';
import '../profile_store.dart';
import '../room.dart';
import 'profile_components.dart';

const _tabularFigures = [FontFeature.tabularFigures()];

final _linkLikeRoomTitle = RegExp(
  r'://|\bhttps?\s*:|\b[a-z][a-z0-9+.-]*\s*:[/\\]|(?:^|\s)[/\\]'
  r'|%(?:25)*(?:2f|3a|3f|23|40|5c|3d|26)'
  r'|(?:[\w-]+\.)+[\w-]+(?::\d+)?[/\\]'
  r'|(?:[\w-]+\.)+[\w-]+(?::\d+)?[?#]\S'
  r'|\?[^\s?#&=]+='
  r'|[^\s@]+@[^\s@]+(?:[.:/\\]|$)'
  r'|\b(?:bearer\s+|(?:(?:(?:access|refresh|id)[_-]?)?token'
  r'|password|passwd|secret|auth[_-]?key|signature)\s*[:=])',
  caseSensitive: false,
);

String safeProfileRoomTitle(Room room) {
  final title = room.title.trim();
  // For a raw link, even the last path segment can contain a signed token.
  return title.isEmpty || _linkLikeRoomTitle.hasMatch(title)
      ? '房间 ${room.id}'
      : title;
}

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key, required this.onSettings});

  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            '我的',
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ),
      IconButton(
        tooltip: '设置',
        onPressed: onSettings,
        icon: const Icon(Icons.settings_outlined),
      ),
    ],
  );
}

class ProfileHero extends StatelessWidget {
  const ProfileHero({
    super.key,
    required this.auth,
    required this.profile,
    required this.saved,
    required this.role,
    required this.onEdit,
  });

  final AuthService auth;
  final UserProfile profile;
  final bool saved;
  final String role;
  final VoidCallback? onEdit;

  static const _secondary = Color(0xFFDBE4FA);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final username = auth.username;
    final name = profile.nameFor(username);
    final host = auth.adminPage?.host;
    const radius = BorderRadius.all(Radius.circular(24));
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF172D68), Color(0xFF0B1029)],
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x1A041133),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            const Positioned(
              top: -94,
              right: -68,
              child: SizedBox.square(
                dimension: 290,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Color(0x736B8BDB), Color(0x006B8BDB)],
                    ),
                  ),
                ),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: _ConnectionStatus(auth: auth)),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: '编辑资料',
                          child: TextButton.icon(
                            onPressed: onEdit,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white54,
                              backgroundColor: const Color(0x24FFFFFF),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('编辑', semanticsLabel: '编辑资料'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Tooltip(
                          message: '编辑头像',
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: onEdit,
                            child: ExcludeSemantics(
                              child: UserAvatar(
                                displayName: name,
                                serverOrigin: auth.adminPage,
                                avatarUrl: profile.avatarUrl,
                                palette: profile.avatarPalette,
                                glyph: profile.avatarGlyph,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: text.headlineSmall?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (username != null)
                                    Text(
                                      '@$username',
                                      style: text.bodyMedium?.copyWith(
                                        color: _secondary,
                                      ),
                                    ),
                                  _HeroTag(label: role),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      profile.bio.isEmpty ? '尚未设置签名' : profile.bio,
                      style: text.bodyMedium?.copyWith(
                        color: profile.bio.isEmpty ? _secondary : Colors.white,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _HeroTag(
                          label: profile.statusTag.label,
                          icon: Icons.movie_outlined,
                        ),
                        if (host != null)
                          Text(
                            host,
                            semanticsLabel: '服务器节点 $host',
                            style: text.bodySmall?.copyWith(color: _secondary),
                          ),
                      ],
                    ),
                    if (saved) ...[
                      const SizedBox(height: 8),
                      Text(
                        profile.synced
                            ? '已云端同步'
                            : auth.sessionToken == null
                            ? '本机已保存 · 待云端同步'
                            : '本机已保存 · 稍后同步',
                        style: text.bodySmall?.copyWith(color: _secondary),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroTag extends StatelessWidget {
  const _HeroTag({required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Color(0x24FFFFFF),
      borderRadius: BorderRadius.all(Radius.circular(20)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final glyph?) ...[
            Icon(glyph, size: 14, color: Colors.white),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ConnectionStatus extends StatelessWidget {
  const _ConnectionStatus({required this.auth});

  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    final log = NetworkLogController.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([log, auth.recovering]),
      builder: (context, _) {
        final recovering = auth.recovering.value;
        final connected = log.connected && !recovering;
        final status = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              key: const ValueKey('profile.connection.dot'),
              size: 9,
              color: connected
                  ? const Color(0xFF70F6CA)
                  : const Color(0xFFBAC4D8),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                recovering ? '恢复中' : (connected ? '已连接' : '未连接'),
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: Colors.white),
              ),
            ),
            if (recovering) ...[
              const SizedBox(width: 4),
              const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
            ],
          ],
        );
        if (!recovering) return status;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: '立即重连',
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: auth.retryNow,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: status,
              ),
            ),
          ),
        );
      },
    );
  }
}

class ProfileShortcuts extends StatelessWidget {
  const ProfileShortcuts({
    super.key,
    required this.historyCount,
    required this.albumCount,
    required this.favorites,
    required this.albumAvailable,
    required this.room,
    required this.onHistory,
    required this.onAlbum,
    required this.onFavorites,
    required this.onJoin,
    required this.onManage,
    required this.onCopy,
  });

  final int? historyCount;
  final int? albumCount;
  final int? favorites;
  final bool albumAvailable;
  final Room? room;
  final VoidCallback onHistory;
  final VoidCallback onAlbum;
  final VoidCallback onFavorites;
  final VoidCallback onJoin;
  final VoidCallback onManage;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final current = room;
    return Column(
      children: [
        _ShortcutRow(
          first: _Shortcut(
            id: 'history',
            title: '观影历史',
            detail: historyCount == null ? '查看记录' : '$historyCount 条记录',
            icon: Icons.history_rounded,
            tint: const Color(0xFFD7E5FF),
            ink: const Color(0xFF103D82),
            onTap: onHistory,
          ),
          second: _Shortcut(
            id: 'album',
            title: '观影相册',
            detail: albumCount != null
                ? '$albumCount 张照片'
                : albumAvailable
                ? '查看照片'
                : '暂未开放',
            icon: Icons.photo_library_outlined,
            tint: const Color(0xFFCFEFE8),
            ink: const Color(0xFF075E55),
            onTap: onAlbum,
          ),
        ),
        const SizedBox(height: 12),
        _ShortcutRow(
          first: _Shortcut(
            id: 'favorites',
            title: '我的收藏',
            detail: favorites != null
                ? '$favorites 部收藏'
                : current == null
                ? '入房后查看'
                : '本机收藏',
            icon: Icons.favorite_border_rounded,
            tint: const Color(0xFFFFE8EF),
            ink: const Color(0xFFA52D56),
            onTap: onFavorites,
          ),
          second: _Shortcut(
            id: 'room',
            title: '我的放映室',
            detail: current == null
                ? '加入房间'
                : '${current.id} · ${current.members.length} 人在线',
            icon: Icons.meeting_room_outlined,
            tint: const Color(0xFFE6E2FF),
            ink: const Color(0xFF49399C),
            onTap: current == null ? onJoin : onManage,
            accessory: current == null
                ? IconButton(
                    tooltip: '我的房间管理',
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    onPressed: onManage,
                  )
                : IconButton(
                    tooltip: '复制房号',
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    onPressed: onCopy,
                  ),
          ),
        ),
      ],
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: first),
        const SizedBox(width: 12),
        Expanded(child: second),
      ],
    ),
  );
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.id,
    required this.title,
    required this.detail,
    required this.icon,
    required this.tint,
    required this.ink,
    required this.onTap,
    this.accessory,
  });

  final String id;
  final String title;
  final String detail;
  final IconData icon;
  final Color tint;
  final Color ink;
  final VoidCallback onTap;
  final Widget? accessory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final radius = BorderRadius.circular(20);
    return Material(
      key: ValueKey('profile.shortcut.$id'),
      color: profileCardColor(colors),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 38,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: dark
                            ? Color.alphaBlend(
                                tint.withValues(alpha: .15),
                                colors.surface,
                              )
                            : tint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SizedBox.square(
                        dimension: 38,
                        child: Icon(icon, color: dark ? tint : ink, size: 21),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    key: ValueKey('profile.shortcut.$id.detail'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (accessory != null)
            PositionedDirectional(top: 5, end: 3, child: accessory!),
        ],
      ),
    );
  }
}

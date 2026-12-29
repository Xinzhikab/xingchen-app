import 'package:material_ui/material_ui.dart';

import '../auth_service.dart';
import '../profile_store.dart';
import '../room.dart';
import 'profile_components.dart';

const profileNumbers = [FontFeature.tabularFigures()];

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

String _safeRoomTitle(Room room) {
  final title = room.title.trim();
  // For a raw link, even the last path segment can contain a signed token.
  return title.isEmpty || _linkLikeRoomTitle.hasMatch(title)
      ? '房间 ${room.id}'
      : title;
}

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key, required this.auth, required this.onEdit});

  final AuthService auth;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final log = NetworkLogController.instance;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              '我的',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: ListenableBuilder(
              listenable: Listenable.merge([log, auth.recovering]),
              builder: (context, _) {
                final recovering = auth.recovering.value;
                final connected = log.connected && !recovering;
                final badge = ProfileBadge(
                  label: recovering
                      ? '恢复中'
                      : connected
                      ? '已连接'
                      : '未连接',
                  color: connected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  dot: true,
                );
                return recovering
                    ? Tooltip(
                        message: '立即重连',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: auth.retryNow,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Center(widthFactor: 1, child: badge),
                          ),
                        ),
                      )
                    : badge;
              },
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: '编辑资料',
          onPressed: onEdit,
          icon: const Icon(Icons.edit_outlined),
        ),
      ],
    );
  }
}

class ProfileHero extends StatelessWidget {
  const ProfileHero({
    super.key,
    required this.profile,
    required this.saved,
    required this.username,
    required this.host,
    required this.role,
    required this.onEdit,
  });

  final UserProfile profile;
  final bool saved;
  final String? username;
  final String? host;
  final String? role;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final canvas = dark ? colors.surfaceContainer : colors.surface;
    final name = profile.nameFor(username);
    return ProfileCard(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            colors.primary.withValues(alpha: dark ? .11 : .08),
            canvas,
          ),
          dark ? colors.surfaceContainerHigh : colors.surfaceBright,
          canvas,
        ],
        stops: const [0, .55, 1],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Tooltip(
                  message: '编辑头像',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onEdit,
                    child: ExcludeSemantics(
                      child: ProfileAvatar(
                        name: name,
                        palette: profile.avatarPalette,
                        glyph: profile.avatarGlyph,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (username != null)
                            Text(
                              '@$username',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          if (role != null) ProfileBadge(label: role!),
                        ],
                      ),
                      if (host != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          host!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontFeatures: profileNumbers,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const ProfileDivider(),
            const SizedBox(height: 12),
            Text(
              profile.bio.isEmpty ? '尚未设置签名' : profile.bio,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: profile.bio.isEmpty
                    ? colors.onSurfaceVariant
                    : colors.onSurface,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ProfileBadge(
                  label: profile.statusTag.label,
                  icon: Icons.movie_outlined,
                  color: colors.primary,
                ),
                if (saved && !profile.synced)
                  Text(
                    '本机已保存 · 待云端同步',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ProfileMetrics extends StatelessWidget {
  const ProfileMetrics({
    super.key,
    required this.stats,
    required this.onMembers,
    required this.onFavorites,
    required this.onHistory,
  });

  final ProfileStats stats;
  final VoidCallback onMembers;
  final VoidCallback? onFavorites;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) => ProfileCard(
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _Metric(
              id: 'members',
              title: '在线成员',
              value: stats.members,
              hint: stats.members == null ? '加入房间' : '切换房间',
              onTap: onMembers,
            ),
          ),
          const _MetricDivider(),
          Expanded(
            child: _Metric(
              id: 'favorites',
              title: '我的收藏',
              value: stats.favorites,
              hint: '当前房间',
              onTap: onFavorites,
            ),
          ),
          const _MetricDivider(),
          Expanded(
            child: _Metric(
              id: 'sources',
              title: '房间片库',
              value: stats.sources,
              hint: onHistory == null ? '片源数' : '查看历史',
              onTap: onHistory,
            ),
          ),
        ],
      ),
    ),
  );
}

class _MetricDivider extends StatelessWidget {
  const _MetricDivider();

  @override
  Widget build(BuildContext context) => VerticalDivider(
    indent: 14,
    endIndent: 14,
    width: .5,
    thickness: .5,
    color: Theme.of(context).colorScheme.outlineVariant
        .withValues(alpha: MediaQuery.highContrastOf(context) ? 1 : .65),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.id,
    required this.title,
    required this.value,
    required this.hint,
    required this.onTap,
  });

  final String id;
  final String title;
  final int? value;
  final String hint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              value?.toString() ?? '—',
              key: ValueKey('profile.stat.$id'),
              style: theme.textTheme.titleLarge?.copyWith(
                fontFeatures: profileNumbers,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 2),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 2),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProfileRoomCard extends StatelessWidget {
  const ProfileRoomCard({
    super.key,
    required this.room,
    required this.owned,
    required this.onJoin,
    required this.onEnter,
    required this.onCopy,
  });

  final Room? room;
  final bool owned;
  final VoidCallback onJoin;
  final VoidCallback onEnter;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = room;
    return ProfileCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前放映室',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (current == null) ...[
              const SizedBox(height: 8),
              Text('尚未加入放映室', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                '加入同一个房间，与好友同步观影。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onJoin,
                icon: const Icon(Icons.meeting_room_outlined, size: 18),
                label: const Text('加入或创建房间'),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          current.id,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontFeatures: profileNumbers,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (owned) const ProfileBadge(label: '自建房'),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '复制房号',
                    onPressed: () => onCopy(current.id),
                    icon: const Icon(Icons.copy_outlined, size: 19),
                  ),
                ],
              ),
              const ProfileDivider(),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ProfileBadge(
                    label: current.status,
                    icon: current.isPlaying
                        ? Icons.play_arrow_rounded
                        : Icons.meeting_room_outlined,
                    color: current.isPlaying ? colors.primary : null,
                  ),
                  Text(
                    _safeRoomTitle(current),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                      fontFeatures: profileNumbers,
                    ),
                  ),
                ],
              ),
              if (current.members.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Members(members: current.members),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.icon(
                    onPressed: onEnter,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('进入放映室'),
                  ),
                  OutlinedButton(onPressed: onJoin, child: const Text('切换房间')),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Members extends StatelessWidget {
  const _Members({required this.members});
  final List<Map> members;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shown = members.take(4).toList();
    final extra = members.length - shown.length;
    String memberName(Map member) =>
        (member['displayName'] ?? member['username'] ?? member['name'] ?? '')
            .toString();
    return Semantics(
      label: '在线成员 ${members.length} 人',
      child: ExcludeSemantics(
        child: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 30 + (shown.length - 1) * 22,
              height: 30,
              child: Stack(
                children: [
                  for (final (index, member) in shown.indexed)
                    PositionedDirectional(
                      start: index * 22,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surface,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(1),
                          child: ProfileAvatar(
                            name: memberName(member),
                            palette: index,
                            glyph: 0,
                            size: 28,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (extra > 0)
              Text(
                '+$extra',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(fontFeatures: profileNumbers),
              ),
          ],
        ),
      ),
    );
  }
}

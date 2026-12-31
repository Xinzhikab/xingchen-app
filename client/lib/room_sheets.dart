import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import 'auth_service.dart';
import 'kazumi/bean/widget/loading_indicator.dart';
import 'profile/profile_components.dart';
import 'room.dart';
import 'room_notifications.dart';

const _green = Color(0xff16aa78);

class _Header extends StatelessWidget {
  const _Header(
    this.title,
    this.count, {
    this.online = false,
    this.actions = const [],
  });
  final String title;
  final String count;
  final bool online;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: online
                        ? _green.withValues(alpha: .14)
                        : colors.primaryContainer,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (online) ...[
                          const Icon(Icons.circle, color: _green, size: 8),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            count,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: online
                                  ? colors.onSurface
                                  : colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          ...actions,
          IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

class RoomNotificationsSheet extends StatelessWidget {
  const RoomNotificationsSheet(this.center, {super.key});
  final RoomNotificationCenter center;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      final items = center.items;
      final unread = center.unreadCount;
      final colors = Theme.of(context).colorScheme;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(
            '房间通知',
            '$unread 条未读',
            actions: [
              IconButton(
                tooltip: '全部已读',
                onPressed: unread > 0 ? center.markAllRead : null,
                icon: const Icon(Icons.done_all_rounded),
              ),
              IconButton(
                tooltip: '清空',
                onPressed: items.isEmpty ? null : center.clear,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              itemCount: 1 + (items.isEmpty ? 1 : items.length),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return center.supported
                      ? _AlertsCard(center)
                      : const SizedBox.shrink();
                }
                if (items.isEmpty) {
                  return Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(24),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Column(
                        children: [
                          Icon(
                            Icons.notifications_none_rounded,
                            size: 40,
                            color: colors.primary,
                          ),
                          const SizedBox(height: 12),
                          const Text('暂无房间通知'),
                        ],
                      ),
                    ),
                  );
                }
                return _NotificationTile(
                  items[index - 1],
                  unread: index <= unread,
                );
              },
            ),
          ),
        ],
      );
    },
  );
}

class _AlertsCard extends StatefulWidget {
  const _AlertsCard(this.center);
  final RoomNotificationCenter center;
  @override
  State<_AlertsCard> createState() => _AlertsCardState();
}

class _AlertsCardState extends State<_AlertsCard> {
  bool _requesting = false;

  Future<void> _requestPermission() async {
    setState(() => _requesting = true);
    try {
      await widget.center.requestPermission();
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final center = widget.center;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: Color.alphaBlend(
          colors.primary.withValues(alpha: .08),
          colors.surface,
        ),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SwitchListTile(
              secondary: Icon(
                Icons.notifications_active_outlined,
                color: colors.primary,
              ),
              title: const Text('后台系统提醒'),
              subtitle: const Text('离开应用后也能收到房间消息'),
              value: center.alertsEnabled,
              onChanged: center.setAlertsEnabled,
            ),
            if (center.alertsEnabled && !center.systemEnabled)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.tonalIcon(
                  onPressed: _requesting ? null : _requestPermission,
                  icon: _requesting
                      ? const LoadingIndicator(size: 20)
                      : const Icon(Icons.notifications_outlined),
                  label: const Text('开启系统提醒'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile(this.item, {required this.unread});
  final RoomNotification item;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final (icon, color) = switch (item.type) {
      RoomNotificationType.member => (Icons.people_outline, c.tertiary),
      RoomNotificationType.playback => (
        Icons.play_circle_outline_rounded,
        c.primary,
      ),
      RoomNotificationType.chat => (
        Icons.chat_bubble_outline_rounded,
        c.secondary,
      ),
      RoomNotificationType.vote => (Icons.how_to_vote_outlined, c.secondary),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: unread ? c.surfaceContainerHigh : c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 4,
          ),
          leading: Badge(
            isLabelVisible: unread,
            backgroundColor: c.primary,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: color.withValues(alpha: .13),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(icon, color: color, size: 22),
              ),
            ),
          ),
          title: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                item.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              Text(
                roomRelativeTime(item.time, DateTime.now()),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
          subtitle: Text(item.body),
          onTap: item.type == RoomNotificationType.member
              ? null
              : () => Navigator.pop(context, item),
        ),
      ),
    );
  }
}

class RoomMembersSheet extends StatefulWidget {
  const RoomMembersSheet({super.key, required this.auth});
  final AuthService auth;
  @override
  State<RoomMembersSheet> createState() => _RoomMembersSheetState();
}

class _RoomMembersSheetState extends State<RoomMembersSheet> {
  Timer? _timer;
  Timer? _resetCopy;
  String? _copyResult;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _resetCopy?.cancel();
    super.dispose();
  }

  Future<void> _copy(Room room) async {
    final auth = widget.auth;
    if (auth.room.value?.id != room.id) return;
    String result;
    try {
      await Clipboard.setData(ClipboardData(text: room.id));
      result = '房间码已复制';
    } catch (_) {
      result = '复制失败，请重试';
    }
    if (!mounted || auth.room.value?.id != room.id) return;
    setState(() => _copyResult = result);
    _resetCopy?.cancel();
    _resetCopy = Timer(
      const Duration(seconds: 2),
      () => setState(() => _copyResult = null),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Room?>(
    valueListenable: widget.auth.room,
    builder: (context, room, _) {
      final online = room?.members ?? const <Map>[];
      final offline = room?.offlineMembers ?? const <Map>[];
      final now = DateTime.now();
      Widget group(String label) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
        child: Text(label, style: Theme.of(context).textTheme.titleSmall),
      );
      Widget tile(Map member, bool active) => _MemberTile(
        room: room!,
        member: member,
        origin: widget.auth.adminPage,
        online: active,
        now: now,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header('房间成员', '${online.length} 人在线', online: true),
          Flexible(
            child: CustomScrollView(
              shrinkWrap: true,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: group('在线成员')),
                      SliverList.builder(
                        itemCount: online.length,
                        itemBuilder: (_, i) => tile(online[i], true),
                      ),
                      if (offline.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: group('离线成员 · ${offline.length} 人'),
                        ),
                        SliverList.builder(
                          itemCount: offline.length,
                          itemBuilder: (_, i) => tile(offline[i], false),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: FilledButton.tonalIcon(
              onPressed: room == null ? null : () => _copy(room),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              icon: const Icon(Icons.copy_rounded, size: 20),
              label: Text(_copyResult ?? '复制房间码邀请好友'),
            ),
          ),
        ],
      );
    },
  );
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.room,
    required this.member,
    required this.origin,
    required this.online,
    required this.now,
  });
  final Room room;
  final Map member;
  final Uri? origin;
  final bool online;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    String? field(String key) {
      final value = member[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    int option(String key) => member[key] is int ? member[key] as int : 0;
    final name =
        field('nickname') ??
        field('displayName') ??
        field('name') ??
        field('username') ??
        '成员';
    final state = online
        ? memberActivityLabel(member['activity'])
        : memberLastSeenLabel(member['lastSeenAt'], now: now);
    final icon = !online
        ? Icons.schedule_rounded
        : switch (member['activity']) {
            'home' => Icons.meeting_room_outlined,
            'library' => Icons.video_library_outlined,
            'source' => Icons.link_rounded,
            'mine' => Icons.person_outline,
            'settings' => Icons.tune_rounded,
            'watching' => Icons.play_circle_outline_rounded,
            _ => Icons.wifi_rounded,
          };
    final dot = online ? _green : c.outline;
    final background = online
        ? c.surfaceContainer
        : c.surfaceContainerLow.withValues(alpha: .7);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          Stack(
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: dot.withValues(alpha: .55)),
                ),
                child: UserAvatar(
                  displayName: name,
                  serverOrigin: origin,
                  avatarUrl: field('avatarUrl'),
                  palette: option('avatarPalette'),
                  glyph: option('avatarGlyph'),
                  size: 44,
                ),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dot,
                    border: Border.all(color: c.surface, width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ProfileBadge(room.memberRole(member)),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(icon, size: 15, color: online ? c.primary : c.outline),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        state,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

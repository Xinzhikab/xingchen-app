import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../auth_service.dart';
import '../decorations/decoration_controller.dart';
import '../decorations/decoration_widgets.dart';
import '../profile_store.dart';
import '../room.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../theme_pack/theme_pack_widgets.dart';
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
    this.coverImage,
    this.avatarFrame,
  });

  final AuthService auth;
  final UserProfile profile;
  final bool saved;
  final String role;
  final VoidCallback? onEdit;

  final ImageProvider? coverImage;
  final ImageProvider? avatarFrame;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final username = auth.username;
    final name = profile.nameFor(username);
    final pack = ThemePackScope.resolve(context);
    final equipped = DecorationScope.maybeOf(context)?.equipped;
    final cover = pack.asset(ThemeAssetSlot.profileCardBg);
    final border = pack.surfaces['profileCardBorderColor'] as Color?;
    final text = pack.colors['profileCardText'];
    final muted = pack.colors['profileCardMuted'] ?? colors.onSurfaceVariant;
    final surface = pack.data.cardFill(profileCardColor(colors));
    final radius = BorderRadius.circular(
      pack.surfaces['profileCardRadius'] as double? ?? 24,
    );
    return Material(
      color: surface,
      borderRadius: border == null ? radius : null,
      shape: border == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: border),
            ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: const ValueKey('profile.cover'),
                height: 108,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedProfileCardCanvas(
                      cardId: equipped?.profileCard,
                      height: 108,
                      borderRadius: BorderRadius.zero,
                      fallback: Stack(
                        fit: StackFit.expand,
                        children: [
                          _NebulaCover(
                            dark: theme.brightness == Brightness.dark,
                          ),
                          if (coverImage != null)
                            Image(
                              image: coverImage!,
                              fit: BoxFit.cover,
                              excludeFromSemantics: true,
                            ),
                          if (cover != null) ThemePackImage(file: cover),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 14,
                      right: 12,
                      child: Row(
                        children: [
                          Flexible(child: _ConnectionStatus(auth: auth)),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: '编辑资料',
                            child: _GlassPill(
                              child: TextButton.icon(
                                onPressed: onEdit,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  disabledForegroundColor: Colors.white70,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  minimumSize: const Size(48, 36),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: const Text('编辑', semanticsLabel: '编辑资料'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 18),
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
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: text,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ProfileBadge(role),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (username != null)
                          Text(
                            '@$username',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                        ProfileBadge(
                          profile.statusTag.label,
                          icon: Icons.movie_outlined,
                        ),
                      ],
                    ),
                    if (profile.bio.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        profile.bio.trim(),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: text,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            top: 69,
            left: 17,
            child: Tooltip(
              message: '编辑头像',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onEdit,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: surface,
                    boxShadow: [
                      BoxShadow(
                        color: colors.shadow.withValues(alpha: .14),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(3),
                        child: ExcludeSemantics(
                          child: DecoratedAvatarFrame(
                            radius: 36,
                            child: UserAvatar(
                              displayName: name,
                              serverOrigin: auth.adminPage,
                              avatarUrl: profile.avatarUrl,
                              palette: profile.avatarPalette,
                              glyph: profile.avatarGlyph,
                              size: 72,
                            ),
                          ),
                        ),
                      ),
                      if (avatarFrame != null &&
                          equipped?.avatarFrame == null &&
                          pack.asset(ThemeAssetSlot.avatarFrame) == null)
                        Positioned.fill(
                          child: Image(
                            image: avatarFrame!,
                            excludeFromSemantics: true,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (saved)
            Positioned(
              right: 20,
              top: 124,
              child: Tooltip(
                message: profile.synced
                    ? '已云端同步'
                    : auth.sessionToken == null
                    ? '本机已保存 · 待云端同步'
                    : '本机已保存 · 稍后同步',
                child: Icon(
                  profile.synced
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_upload_outlined,
                  size: 18,
                  color: muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NebulaCover extends StatelessWidget {
  const _NebulaCover({required this.dark});
  final bool dark;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? const [Color(0xff17214e), Color(0xff40336c), Color(0xff112e48)]
            : const [Color(0xff758dea), Color(0xffb4a2eb), Color(0xff648fd4)],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(.4, 1.3),
          radius: 1.6,
          colors: [
            dark ? const Color(0xaa328aad) : const Color(0xffa4f1ef),
            const Color(0x0060bcec),
          ],
        ),
      ),
      child: const CustomPaint(painter: _Starlight()),
    ),
  );
}

class _Starlight extends CustomPainter {
  const _Starlight();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final light = Paint()..color = Colors.white70;
    for (final (x, y, r) in const [
      (.06, .58, 1.0),
      (.2, .55, 1.4),
      (.38, .28, 1.0),
      (.44, .64, 1.6),
      (.6, .19, 1.2),
      (.74, .79, 1.4),
      (.92, .65, 1.0),
      (.51, .81, 1.0),
    ]) {
      canvas.drawCircle(Offset(w * x, h * y), r, light);
    }
    final arc = Path()
      ..moveTo(0, h * .74)
      ..cubicTo(w * .4, h * 1.5, w * .6, h * .18, w, h * .48);
    light.style = PaintingStyle.stroke;
    canvas.drawPath(arc, light..strokeWidth = .6);
    canvas.drawPath(
      arc,
      light
        ..strokeWidth = 14
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
  }

  @override
  bool shouldRepaint(_Starlight oldDelegate) => false;
}

class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(40),
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
      child: Material(
        color: const Color(0x99101a35),
        shape: const StadiumBorder(side: BorderSide(color: Colors.white30)),
        child: child,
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
        final pill = _GlassPill(
          child: InkWell(
            onTap: recovering ? auth.retryNow : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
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
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      connected ? auth.channelLabel : '未连接',
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(color: Colors.white),
                    ),
                  ),
                  if (recovering)
                    const Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                ],
              ),
            ),
          ),
        );
        return Align(
          alignment: Alignment.centerLeft,
          child: recovering ? Tooltip(message: '立即重连', child: pill) : pill,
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
    final data = ThemePackScope.resolve(context).data;
    final border = data.cardBorder;
    final radius = data.radiusForCard(20);
    return Material(
      key: ValueKey('profile.shortcut.$id'),
      color: data.cardFill(profileCardColor(colors)),
      borderRadius: border == null ? radius : null,
      shape: border == null
          ? null
          : RoundedRectangleBorder(borderRadius: radius, side: border),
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

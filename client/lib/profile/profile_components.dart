import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import '../profile_store.dart';
import '../theme_pack/theme_pack_scope.dart';
import 'avatar_cache.dart';

Color profileCardColor(ColorScheme colors) => Color.alphaBlend(
  colors.primary.withValues(alpha: .04),
  colors.brightness == Brightness.dark
      ? colors.surfaceContainer
      : colors.surface,
);

class ProfileBadge extends StatelessWidget {
  const ProfileBadge(this.label, {super.key, this.icon});
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final (background, foreground) = switch (label) {
      '房主' => (c.tertiaryContainer, c.onTertiaryContainer),
      '管理员' => (c.primaryContainer, c.onPrimaryContainer),
      _ => (c.secondaryContainer, c.onSecondaryContainer),
    };
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: background,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: foreground, size: 14),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProfileCard extends StatelessWidget {
  const ProfileCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final data = ThemePackScope.resolve(context).data;
    final border = data.cardBorder;
    final radius = data.radiusForCard(20);
    return Material(
      color: data.cardFill(profileCardColor(Theme.of(context).colorScheme)),
      borderRadius: border == null ? radius : null,
      shape: border == null
          ? null
          : RoundedRectangleBorder(borderRadius: radius, side: border),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class ProfileSection extends StatelessWidget {
  const ProfileSection({super.key, required this.title, required this.rows});
  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        ProfileCard(
          child: ListTileTheme(
            data: ListTileTheme.of(context).copyWith(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              minLeadingWidth: 24,
              horizontalTitleGap: 16,
              iconColor: colors.onSurfaceVariant,
              titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, row) in rows.indexed) ...[
                  if (index > 0) const ProfileDivider(indent: 56),
                  row,
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ProfileDivider extends StatelessWidget {
  const ProfileDivider({super.key, this.indent = 0});
  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      start: indent,
      end: indent == 0 ? 0 : 16,
    ),
    child: Divider(
      height: .5,
      thickness: .5,
      color: Theme.of(context).colorScheme.outlineVariant
          .withValues(alpha: MediaQuery.highContrastOf(context) ? 1 : .65),
    ),
  );
}

class ProfileLink extends StatelessWidget {
  const ProfileLink({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.detail,
    this.highlightDetail = false,
    this.trailing = Icons.chevron_right_rounded,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final bool highlightDetail;
  final VoidCallback? onTap;
  final IconData trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: switch (detail) {
      null => null,
      final label when highlightDetail => _ProfileLinkBadge(label: label),
      final label => Text(label),
    },
    trailing: onTap == null ? null : Icon(trailing, size: 20),
    enabled: onTap != null,
    onTap: onTap,
  );
}

class _ProfileLinkBadge extends StatelessWidget {
  const _ProfileLinkBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Text(
              label,
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Indices are saved in profile records. Keep their order stable.
const profilePalettes = [
  (name: '星海蓝', light: Color(0xFF3D65AD), dark: Color(0xFF243A72)),
  (name: '暮霭紫', light: Color(0xFF75549F), dark: Color(0xFF49346D)),
  (name: '极光绿', light: Color(0xFF287A66), dark: Color(0xFF1B4D46)),
  (name: '海王青', light: Color(0xFF23768B), dark: Color(0xFF194554)),
  (name: '落霞橙', light: Color(0xFF9C592E), dark: Color(0xFF663A2C)),
  (name: '晨星粉', light: Color(0xFFA54E74), dark: Color(0xFF662C52)),
  (name: '月岩灰', light: Color(0xFF606878), dark: Color(0xFF383E4F)),
  (name: '赤曜红', light: Color(0xFFA94F4E), dark: Color(0xFF652C3B)),
];

const profileGlyphs = [
  (name: '首字头像', icon: null as IconData?),
  (name: '星星头像', icon: Icons.star_outline_rounded),
  (name: '月亮头像', icon: Icons.nightlight_round),
  (name: '星球头像', icon: Icons.public_rounded),
  (name: '火箭头像', icon: Icons.rocket_launch_outlined),
  (name: '影片头像', icon: Icons.movie_outlined),
  (name: '山峰头像', icon: Icons.landscape_outlined),
  (name: '耳机头像', icon: Icons.headphones_rounded),
];

String profileInitial(String name) =>
    name.trim().characters.firstOrNull?.toUpperCase() ?? '星';

/// Keep the preset visible until a decoded frame is ready. ImageCache shares
/// a single request across repeated messages from the same sender.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.displayName,
    this.serverOrigin,
    this.avatarUrl,
    this.palette = 0,
    this.glyph = 0,
    this.size = 68,
  });

  final String displayName;
  final Uri? serverOrigin;
  final String? avatarUrl;
  final int palette;
  final int glyph;
  final double size;

  @override
  Widget build(BuildContext context) {
    final uri = resolveAvatarUrl(avatarUrl, serverOrigin);
    final fallback = ProfileAvatar(
      name: displayName,
      palette: palette,
      glyph: glyph,
      size: size,
    );
    if (uri == null) return fallback;
    return ClipOval(
      child: Image(
        key: ValueKey(uri),
        image: _AvatarImage(uri, serverOrigin!),
        width: size,
        height: size,
        fit: BoxFit.cover,
        frameBuilder: (context, child, frame, sync) {
          if (frame == null) return fallback;
          if (sync || MediaQuery.disableAnimationsOf(context)) return child;
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 150),
            child: child,
            builder: (_, opacity, picture) => opacity == 1
                ? picture!
                : Stack(
                    children: [
                      fallback,
                      Opacity(opacity: opacity, child: picture),
                    ],
                  ),
          );
        },
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _AvatarImage extends ImageProvider<Uri> {
  const _AvatarImage(this.uri, this.serverOrigin);
  final Uri serverOrigin;
  final Uri uri;

  @override
  Future<Uri> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(uri);

  @override
  ImageStreamCompleter loadImage(Uri key, ImageDecoderCallback decode) {
    Future<ui.Codec> load() async {
      try {
        // The shared load has already decoded a frame and repaired bad disk hits.
        final bytes = await AvatarCache.shared.load(key, serverOrigin);
        return await decode(
          await ui.ImmutableBuffer.fromUint8List(bytes),
          getTargetSize: (w, h) => w >= h
              ? ui.TargetImageSize(width: w.clamp(1, 256))
              : ui.TargetImageSize(height: h.clamp(1, 256)),
        );
      } catch (_) {
        // A failed completer otherwise remains pending for this same URI.
        scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
        rethrow;
      }
    }

    return MultiFrameImageStreamCompleter(codec: load(), scale: 1);
  }
}

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.name,
    required this.palette,
    required this.glyph,
    this.size = 68,
  });

  final String name;
  final int palette;
  final int glyph;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors =
        profilePalettes[palette >= 0 && palette < profilePalettes.length
            ? palette
            : 0];
    final icon = glyph < 0 ? null : profileGlyphs.elementAtOrNull(glyph)?.icon;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * .19),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.light, colors.dark],
        ),
        border: Border.all(color: Colors.white30, width: .5),
      ),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: icon == null
            ? Text(
                profileInitial(name),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * .46,
                  fontWeight: FontWeight.w600,
                ),
              )
            : Icon(icon, size: size * .48, color: Colors.white),
      ),
    );
  }
}

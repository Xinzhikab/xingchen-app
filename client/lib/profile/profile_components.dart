import 'package:material_ui/material_ui.dart';

class ProfileCard extends StatelessWidget {
  const ProfileCard({super.key, required this.child, this.gradient});
  final Widget child;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    return Material(
      color: colors.brightness == Brightness.dark
          ? colors.surfaceContainer
          : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(gradient != null ? 24 : 20),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: contrast ? 1 : .65),
          width: .5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: gradient != null && !contrast
          ? Ink(
              decoration: BoxDecoration(gradient: gradient),
              child: child,
            )
          : child,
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
    this.trailing = Icons.chevron_right_rounded,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final VoidCallback? onTap;
  final IconData trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: detail == null ? null : Text(detail!),
    trailing: onTap == null ? null : Icon(trailing, size: 20),
    enabled: onTap != null,
    onTap: onTap,
  );
}

class ProfileBadge extends StatelessWidget {
  const ProfileBadge({
    super.key,
    required this.label,
    this.color,
    this.icon,
    this.dot = false,
  });

  final String label;
  final Color? color;
  final IconData? icon;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = color ?? colors.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Color.alphaBlend(
          foreground.withValues(alpha: .09),
          colors.surfaceContainerLow,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot) ...[
              Icon(Icons.circle, size: 7, color: foreground),
              const SizedBox(width: 6),
            ],
            if (icon case final glyph?) ...[
              Icon(glyph, size: 14, color: foreground),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(color: foreground),
              ),
            ),
          ],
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
    final colors = profilePalettes[palette];
    final icon = profileGlyphs[glyph].icon;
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

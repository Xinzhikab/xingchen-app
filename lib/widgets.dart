import 'package:cached_network_image/cached_network_image.dart';
import 'package:characters/characters.dart';
import 'package:flutter/material.dart';

import 'app_theme_color.dart';
import 'theme.dart';

/// 按压缩放 —— MD3 按压反馈
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.96,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text('Zrx', style: T2.wordmark.copyWith(fontSize: size, color: P.ink)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.08),
          child: Text('with',
              style: T2.wordmark.copyWith(
                  fontSize: size * 0.46,
                  color: P.ink2,
                  fontWeight: FontWeight.w500)),
        ),
        Text('Yc', style: T2.wordmark.copyWith(fontSize: size, color: P.primary)),
      ],
    );
  }
}

enum PillKind { primary, soft, outline, ghost }

class PillButton extends StatefulWidget {
  const PillButton({
    super.key,
    required this.label,
    this.onTap,
    this.kind = PillKind.primary,
    this.height = 48,
    this.icon,
    this.fontSize = 14,
    this.expand = false,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onTap;
  final PillKind kind;
  final double height;
  final IconData? icon;
  final double fontSize;
  final bool expand;
  final bool loading;

  @override
  State<PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<PillButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;

    Color fill;
    Color fg;
    BorderSide side = BorderSide.none;
    switch (widget.kind) {
      case PillKind.primary:
        fill = scheme.primary;
        fg = scheme.onPrimary;
        break;
      case PillKind.soft:
        fill = scheme.secondaryContainer;
        fg = scheme.onSecondaryContainer;
        break;
      case PillKind.outline:
        fill = Colors.transparent;
        fg = scheme.onSurface;
        side = BorderSide(color: scheme.outlineVariant, width: 1);
        break;
      case PillKind.ghost:
        fill = Colors.transparent;
        fg = scheme.primary;
        break;
    }

    final enabled = widget.onTap != null && !widget.loading;
    return AnimatedScale(
      scale: _down ? 0.98 : 1,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      child: Material(
        color: fill,
        shape: StadiumBorder(side: side),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? widget.onTap : null,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapUp: enabled ? (_) => setState(() => _down = false) : null,
          onTapCancel: enabled ? () => setState(() => _down = false) : null,
          child: Container(
            height: widget.height,
            width: widget.expand ? double.infinity : null,
            padding: EdgeInsets.symmetric(horizontal: widget.expand ? 24 : 20),
            alignment: Alignment.center,
            child: widget.loading
                ? SizedBox(
                    width: widget.height * 0.38,
                    height: widget.height * 0.38,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: fg),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon != null) ...[
                        Icon(widget.icon, size: widget.fontSize + 4, color: fg),
                        const SizedBox(width: 8),
                      ],
                      Text(widget.label,
                          style: t(widget.fontSize,
                              w: FontWeight.w500, color: fg, ls: 0.1)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing, this.onTrailing});
  final String title;
  final String? trailing;
  final VoidCallback? onTrailing;

  @override
  Widget build(BuildContext context) {
    final hasTrailing = (trailing ?? '').isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(title, style: T2.titleMedium),
        const Spacer(),
        if (hasTrailing && onTrailing != null)
          InkWell(
            onTap: onTrailing,
            borderRadius: BorderRadius.circular(999),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(trailing!,
                  style: t(13.5, w: FontWeight.w600, color: P.primary, ls: 0.1)),
            ),
          )
        else if (hasTrailing)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: P.surfaceHigh,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(trailing!,
                style: T2.labelSmall.copyWith(color: P.ink2)),
          ),
      ],
    );
  }
}

class SourceChip extends StatelessWidget {
  const SourceChip({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(P.rChip),
      ),
      child: Text(label,
          style: t(11, w: FontWeight.w500, color: scheme.onSecondaryContainer, ls: 0.5)),
    );
  }
}

/// 无海报时的占位配色。
///
/// 原先写死 6 个绿色（0xFFD5E8CD 那一组），换主题色后占位还是绿的，
/// 跟整页氛围完全不搭。现在从当前主题色派生：
///   · 同一个色相，亮度按「亮-亮-暗-亮-暗-亮」交替（保留原来的节奏感）
///   · 饱和度压低，当背景不抢戏
///
/// 结果按主题色缓存，`AppThemeColor.revision` 变了才重算。
List<Color> _posterColorsFor(Color primary) {
  final hsl = HSLColor.fromColor(primary);
  // 亮度序列沿用原来的明暗交替：亮亮暗亮暗亮
  const lights = <double>[0.90, 0.86, 0.13, 0.84, 0.10, 0.92];
  // 饱和度序列：暗色需要更高饱和才看得出颜色
  const sats = <double>[0.26, 0.30, 0.22, 0.32, 0.20, 0.24];
  return List<Color>.generate(lights.length, (i) {
    final c = hsl
        .withLightness(lights[i].clamp(0.0, 1.0))
        .withSaturation(sats[i])
        .toColor();
    return c;
  });
}

class PosterBlock extends StatelessWidget {
  const PosterBlock({
    super.key,
    this.seed = 0,
    this.width = 96,
    this.height = 108,
    this.title,
    this.radius = 0,
  });

  final int seed;
  final double width;
  final double height;
  final String? title;
  final double radius;

  /// 占位色缓存（按主题色 revision 失效）
  static int _cachedRev = -1;
  static List<Color>? _cachedColors;

  @override
  Widget build(BuildContext context) {
    // 占位色跟随主题色；按 revision 缓存，避免每帧重算 HSL。
    if (_cachedRev != AppThemeColor.revision.value || _cachedColors == null) {
      _cachedRev = AppThemeColor.revision.value;
      _cachedColors = _posterColorsFor(AppThemeColor.primary);
    }
    final palette = _cachedColors!;
    final color = palette[seed % palette.length];
    final onColor = color.computeLuminance() < 0.4 ? Colors.white70 : P.primaryDeep;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color, Color.lerp(color, Colors.black, 0.12)!],
                ),
              ),
            ),
            Center(
              child: Icon(Icons.movie_creation_outlined,
                  size: width * 0.34, color: onColor.withValues(alpha: 0.26)),
            ),
            if (title != null)
              Positioned(
                left: 9,
                right: 9,
                bottom: 9,
                child: Text(
                  title!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t(12.5, w: FontWeight.w600, color: onColor, height: 1.2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// MD3 房间卡片：表面色 + 16 圆角 + 无阴影（用 outlineVariant 分隔）
class TicketCard extends StatelessWidget {
  const TicketCard({
    super.key,
    required this.title,
    required this.tag,
    this.meta,
    this.time,
    this.onTap,
    this.onContinue,
    this.onMenu,
    this.seed = 0,
    this.coverUrl,
    this.coverHeaders,
  });

  final String title;
  final String tag;
  final String? meta;
  final String? time;
  final VoidCallback? onTap;
  final VoidCallback? onContinue;
  final VoidCallback? onMenu;
  final int seed;
  final String? coverUrl;
  final Map<String, String>? coverHeaders;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    final cover = (coverUrl ?? '').trim();
    final hasCover = cover.isNotEmpty;

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(P.rCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 封面：去掉与正文之间的分割线，直接铺到卡片边缘
              SizedBox(
                width: 88,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasCover)
                      // 用 CachedNetworkImage 而不是 Image.network：
                      // 房间封面是图床直链，Image.network 只有内存缓存，
                      // App 一重启就没了，每次进首页都得重新下载一遍。
                      // 片库海报早就是 CachedNetworkImage，这里统一。
                      CachedNetworkImage(
                        imageUrl: cover,
                        httpHeaders: coverHeaders,
                        fit: BoxFit.cover,
                        // 显示宽度只有 88dp，限制解码尺寸省内存
                        memCacheWidth: 264,
                        maxHeightDiskCache: 400,
                        fadeInDuration: const Duration(milliseconds: 150),
                        errorWidget: (_, __, ___) => PosterBlock(
                            seed: seed, width: 88, height: 120, title: title),
                        placeholder: (_, __) => PosterBlock(
                            seed: seed, width: 88, height: 120, title: title),
                      )
                    else
                      PosterBlock(seed: seed, width: 88, height: 120, title: title),
                    if (hasCover)
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x00000000), Color(0x66000000)],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // 正文
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 第一行：标题 + 房间码小字（去掉重复的 SourceChip 和角标）
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T2.titleMedium,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tag,
                            style: T2.labelSmall.copyWith(
                              color: scheme.onSurfaceVariant,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      // 第二行：meta 信息（人数 + 房主/时间合并一行）
                      if (meta != null || (time ?? '').isNotEmpty)
                        Text(
                          [if (meta != null) meta!, if ((time ?? '').isNotEmpty) time!]
                              .join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: T2.bodySmall.copyWith(color: P.ink2),
                        ),
                      const Spacer(),
                      // 底部行：操作区右对齐，按钮缩小到 28px
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (onContinue != null)
                            PillButton(
                              label: '继续看',
                              height: 28,
                              fontSize: 11.5,
                              onTap: onContinue,
                            ),
                          if (onMenu != null) ...[
                            const SizedBox(width: 2),
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: IconButton(
                                onPressed: onMenu,
                                icon: Icon(Icons.more_horiz, size: 18, color: P.ink2),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MD3 NavigationBar 风格底部导航
class CapsuleTabBar extends StatelessWidget {
  const CapsuleTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.showProfileDot = false,
  });
  final int index;
  final ValueChanged<int> onChanged;
  final bool showProfileDot;

  static const items = <(IconData, String)>[
    (Icons.monitor_outlined, '一起看'),
    (Icons.video_library_outlined, '片库'),
    (Icons.explore_outlined, '片源'),
    (Icons.person_outline, '我的'),
  ];

  static const filledItems = <IconData>[
    Icons.monitor,
    Icons.video_library,
    Icons.explore,
    Icons.person,
  ];

  @override
  Widget build(BuildContext context) {
    return NavigationBar(
      selectedIndex: index,
      onDestinationSelected: onChanged,
      destinations: [
        for (var i = 0; i < items.length; i++)
          NavigationDestination(
            icon: i == 3 && showProfileDot
                ? Badge(
                    smallSize: 8,
                    backgroundColor: const Color(0xFFEF4444),
                    child: Icon(items[i].$1),
                  )
                : Icon(items[i].$1),
            selectedIcon: i == 3 && showProfileDot
                ? Badge(
                    smallSize: 8,
                    backgroundColor: const Color(0xFFEF4444),
                    child: Icon(filledItems[i]),
                  )
                : Icon(filledItems[i]),
            label: items[i].$2,
          ),
      ],
    );
  }
}

/// MD3 风格输入框
class TicketField extends StatelessWidget {
  const TicketField({
    super.key,
    required this.controller,
    required this.hint,
    this.label,
    this.obscure = false,
    this.keyboard,
    this.icon,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final String? label;
  final bool obscure;
  final TextInputType? keyboard;
  final IconData? icon;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(label!, style: T2.labelMedium.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ],
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboard,
          onSubmitted: onSubmitted,
          style: T2.bodyLarge,
          cursorColor: scheme.primary,
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: icon != null
                ? Icon(icon, size: 22, color: scheme.onSurfaceVariant)
                : null,
            filled: true,
            fillColor: scheme.surfaceContainerHighest,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(P.rField),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(P.rField),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(P.rField),
              borderSide: BorderSide(color: scheme.primary, width: 2),
            ),
            hintStyle: T2.bodyLarge.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 用户头像
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.displayName,
    this.avatarUrl,
    this.size = 40,
    this.fontScale = 0.42,
    this.background,
    this.foreground,
  });

  final String displayName;
  final String? avatarUrl;
  final double size;
  final double fontScale;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    final url = (avatarUrl ?? '').trim();
    final name = displayName.trim();
    final letter = name.isNotEmpty ? name.characters.first.toUpperCase() : '?';
    final bg = background ?? scheme.primary;
    final fg = foreground ?? scheme.onPrimary;

    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(letter,
          style: t(size * fontScale, w: FontWeight.w600, color: fg),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
    );

    if (url.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => fallback,
          loadingBuilder: (ctx, child, progress) => progress == null
              ? child
              : Container(
                  width: size,
                  height: size,
                  alignment: Alignment.center,
                  color: bg,
                  child: Text(letter,
                      style: t(size * fontScale,
                          w: FontWeight.w600, color: fg))),
        ),
      ),
    );
  }
}

/// 聊天气泡外观（纯视觉，不含业务逻辑）。
///
/// 只管「长什么样」：底色、圆角、内边距、最大宽度。
/// 消息内容、头像、发送者判断仍由调用方组装——聊天逻辑和
/// AppSession/图片查看/弹幕标记耦合很紧，硬抽成组件反而要传一堆参数。
///
/// 方向感来自**不对称圆角**：自己右下角收窄（4dp），对方左下角收窄，
/// 视觉上气泡「指向」发送者，比四面同圆角更像对话。
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.child,
    this.isMine = false,
    this.maxWidthFactor = 0.68,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
  });

  final Widget child;
  final bool isMine;
  final double maxWidthFactor;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    // 深色播放页语境：MD3 Dark Tonal 表面色区分敌我气泡
    final Color fill = isMine ? D.greenDim : D.card;
    const r = Radius.circular(18);
    const rTail = Radius.circular(6);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: padding,
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * maxWidthFactor,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.only(
          topLeft: r,
          topRight: r,
          bottomLeft: isMine ? r : rTail,
          bottomRight: isMine ? rTail : r,
        ),
      ),
      child: child,
    );
  }
}

/// 统一的加载圈。
///
/// 为什么需要：各处原来直接 new CircularProgressIndicator，
/// 颜色（white54 / 默认 primary）和粗细（2.4 / 2.6 / 默认 4）各写各的，
/// 同一个 App 里转圈的观感不统一。
///
/// 默认用主题色；深色播放页传 `D.text2`，全屏遮罩上传 `Colors.white70`。
class LoadingDot extends StatelessWidget {
  const LoadingDot({super.key, this.color, this.size = 28, this.stroke = 2.4});

  final Color? color;
  final double size;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: stroke,
        color: color ?? P.primary,
      ),
    );
  }
}

/// 加载圈 + 一行说明文字，用于整页/整块的首次加载。
class LoadingBlock extends StatelessWidget {
  const LoadingBlock({
    super.key,
    this.label = '加载中…',
    this.color,
    this.size = 28,
  });

  final String label;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingDot(color: color, size: size),
          if (label.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(label,
                style: T2.caption.copyWith(color: color ?? P.ink2)),
          ],
        ],
      ),
    );
  }
}

showToast(BuildContext context, String text) {
  final scheme = P.scheme;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
      content: Text(text, style: t(14, w: FontWeight.w500, color: scheme.onInverseSurface)),
      backgroundColor: scheme.inverseSurface,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(P.rTile),
      ),
      duration: const Duration(milliseconds: 1800),
    ));
}

// ------------------------------------------------------------
//  海报（全项目统一入口）
// ------------------------------------------------------------
//
// 为什么抽到公共文件：
//   豆瓣图床不带 Referer 一律返回 418，片库、首页、我们的记录页
//   三处各自写 CachedNetworkImage 时，漏掉 headers 的那几处海报全白。
//   更关键的是缓存键：CachedNetworkImage 默认用 URL 当 key，
//   只要 headers 和 key 一致就能命中片库已经下好的磁盘缓存，
//   不会重新请求网络。统一入口保证了这一点。

/// 图片请求 UA（兼容豆瓣、夸克图床、Bangumi 等防盗链）
const String kImageUserAgent =
    'Mozilla/5.0 (Linux; Android 13; V2527A) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 豆瓣图床防盗链请求头
const Map<String, String> kDoubanImgHeaders = {
  'Referer': 'https://www.douban.com/',
  'User-Agent': kImageUserAgent,
};

/// 海报是否来自豆瓣图床（需要带 Referer）
bool needsDoubanHeaders(String url) =>
    url.contains('doubanio.com') || url.contains('douban.com');

/// 按图床域名返回兼容的请求头（豆瓣 / 夸克 / Bangumi / 通用 http）
Map<String, String>? posterHeadersFor(String url) {
  final u = url.trim();
  if (needsDoubanHeaders(u)) return kDoubanImgHeaders;
  if (u.contains('quark.cn') || u.contains('uc.cn')) {
    return const {
      'Referer': 'https://pan.quark.cn/',
      'User-Agent': kImageUserAgent,
    };
  }
  if (u.contains('bgm.tv')) {
    return const {
      'Referer': 'https://bgm.tv/',
      'User-Agent': kImageUserAgent,
    };
  }
  if (u.startsWith('http://') || u.startsWith('https://')) {
    return const {'User-Agent': kImageUserAgent};
  }
  return null;
}

/// 统一海报组件：磁盘缓存优先，命中缓存时不发网络请求。
///
/// [url] 为空或加载失败时显示 [fallbackText] 的首字。
/// [memCacheWidth] 用于限制内存里解码后的尺寸——列表里的缩略图
/// 没必要按原图解到内存，手机上一屏几十张海报很容易 OOM。
class NetPoster extends StatelessWidget {
  const NetPoster({
    super.key,
    required this.url,
    this.fallbackText = '',
    this.fallbackSize = 26,
    this.memCacheWidth = 300,
    this.outline = true,
  });

  final String url;
  final String fallbackText;
  final double fallbackSize;
  final int memCacheWidth;
  final bool outline;

  @override
  Widget build(BuildContext context) {
    final u = url.trim();
    final content = u.isEmpty
        ? _fallback()
        : CachedNetworkImage(
            imageUrl: u,
            fit: BoxFit.cover,
            // 关键：和片库用同一套 headers + 同一个 cacheKey，
            // 才能命中片库已经下好的磁盘缓存，不会重新下载。
            httpHeaders: posterHeadersFor(u),
            cacheKey: u,
            memCacheWidth: memCacheWidth,
            maxHeightDiskCache: 800,
            fadeInDuration: const Duration(milliseconds: 150),
            placeholder: (_, _) => ColoredBox(color: P.surfaceAlt),
            errorWidget: (_, _, _) => _fallback(),
          );
    if (!outline) return content;
    final edgeColor = P.isNight
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: edgeColor, width: 1),
            ),
          ),
        ),
      ],
    );
  }

  /// 无海报时的占位：图标 + 「无海报」三个字。
  ///
  /// 为什么写文字而不是只放图标：只放一个灰色胶片图标，用户分不清是
  /// 「这部片本来就没海报」还是「海报加载失败/还在加载」。
  /// 写明「无海报」就不用猜了。
  Widget _fallback() => SizedBox.expand(
        child: ColoredBox(
          color: P.surfaceAlt,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.image_not_supported_outlined,
                  size: fallbackSize * 0.72, color: P.ink3),
              const SizedBox(height: 4),
              Text(
                '无海报',
                style: t(fallbackSize * 0.42, w: FontWeight.w600, color: P.ink3),
              ),
            ],
          ),
        ),
      );
}

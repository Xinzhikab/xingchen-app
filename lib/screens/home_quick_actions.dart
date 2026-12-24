import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

/// A 方向首页的四个快捷入口。预览内容保持轻量，入口本身仍使用项目的
/// Material/OneUI 卡片、焦点和按压反馈，不引入页面级的独立样式系统。
class HomeQuickActions extends StatelessWidget {
  const HomeQuickActions({super.key, required this.actions});

  final List<HomeQuickAction> actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = 12.0;
        // Column gives children a loose horizontal constraint. Resolve that
        // case from the phone canvas so the two-column cards keep a stable
        // touch target instead of receiving an infinite width.
        final availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 34;
        final width = (availableWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final action in actions)
              SizedBox(
                width: width,
                height: 138,
                child: HomeQuickActionCard(action: action),
              ),
          ],
        );
      },
    );
  }
}

class HomeQuickAction {
  const HomeQuickAction({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.preview,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget preview;
  final VoidCallback? onTap;
}

class HomeQuickActionCard extends StatefulWidget {
  const HomeQuickActionCard({super.key, required this.action});

  final HomeQuickAction action;

  @override
  State<HomeQuickActionCard> createState() => _HomeQuickActionCardState();
}

class _HomeQuickActionCardState extends State<HomeQuickActionCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  void didUpdateWidget(covariant HomeQuickActionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.action.onTap == null) {
      _hovered = false;
      _focused = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.action.onTap != null;
    final emphasized = enabled && (_hovered || _focused);
    final foreground = enabled ? P.ink : P.ink3;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${widget.action.title}，${widget.action.subtitle}',
      child: MouseRegion(
        onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
        onExit: enabled ? (_) => setState(() => _hovered = false) : null,
        child: FocusableActionDetector(
          enabled: enabled,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          child: AppSquircleCard(
            onTap: widget.action.onTap,
            elevated: emphasized,
            border: BorderSide(
              color: emphasized ? P.primary.withValues(alpha: .58) : P.line,
              width: emphasized ? 1.2 : .7,
            ),
            color: enabled ? P.surface : P.surfaceAlt,
            padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 106),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(widget.action.icon, size: 21, color: foreground),
                      const Spacer(),
                      SizedBox(
                        width: 54,
                        height: 30,
                        child: widget.action.preview,
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    widget.action.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.action.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: enabled ? P.ink2 : P.ink3,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeAvatarPreview extends StatelessWidget {
  const HomeAvatarPreview({super.key, this.count = 2});
  final int count;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        for (var i = 0; i < count.clamp(1, 3); i++)
          Positioned(
            right: i * 13.0,
            child: CircleAvatar(
              radius: 13,
              backgroundColor: [
                P.primaryContainer,
                P.secondaryContainer,
                P.tertiaryContainer,
              ][i],
              child: Icon(
                Icons.person_rounded,
                size: 15,
                color: P.onPrimaryContainer,
              ),
            ),
          ),
      ],
    );
  }
}

class HomePosterPreview extends StatelessWidget {
  const HomePosterPreview({super.key});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: Image.asset('assets/ui/rail.png', fit: BoxFit.cover),
  );
}

class HomeWavePreview extends StatelessWidget {
  const HomeWavePreview({super.key});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      for (final height in const [10.0, 18.0, 13.0, 24.0, 15.0, 20.0])
        Padding(
          padding: const EdgeInsets.only(left: 3),
          child: Container(
            width: 4,
            height: height,
            decoration: BoxDecoration(
              color: P.primary.withValues(alpha: .72),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
    ],
  );
}

class HomeDatePreview extends StatelessWidget {
  const HomeDatePreview({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: P.primaryContainer,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Center(
      child: Text(
        '今晚 20:30',
        style: TextStyle(
          color: P.onPrimaryContainer,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

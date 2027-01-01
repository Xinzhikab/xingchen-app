import 'dart:async';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../auth_service.dart';
import '../kazumi/bean/widget/connected_button_group.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../profile/profile_components.dart';
import '../profile_store.dart';
import '../ui/liquid_glass/controls.dart';
import '../ui/liquid_glass/surfaces.dart';
import 'decoration_controller.dart';
import 'decoration_models.dart';
import 'decoration_widgets.dart';

class DecorationShopHeader extends StatelessWidget {
  const DecorationShopHeader({
    super.key,
    required this.index,
    required this.onSelected,
  });
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = DecorationScope.of(context);
    final wallet = c.walletState;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    void open() => showCheckInSheet(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        children: [
          Material(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: open,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 20,
                                color: colors.onPrimaryContainer,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${wallet.stardust} 星尘',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      color: colors.onPrimaryContainer,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '已连签 ${wallet.checkInStreak} 天',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: FilledButton(
                        onPressed: open,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: Text(
                          wallet.checkedInToday
                              ? '已签到'
                              : '今日签到 +${wallet.nextReward}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          ConnectedButtonGroup<int>(
            segments: [
              for (final (i, label) in const ['主题', '头像框', '卡面', '气泡'].indexed)
                ButtonSegment(
                  value: i,
                  label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
                ),
            ],
            selected: index,
            onSelected: onSelected,
          ),
        ],
      ),
    );
  }
}

Future<void> _sheet(BuildContext context, Widget child) {
  final original = DecorationScope.of(context);
  original.clearError();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    clipBehavior: Clip.none,
    shape: const RoundedRectangleBorder(),
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: GlassSurface(
          child: GlassPanelTint(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: .28),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    child: identical(original, DecorationScope.maybeOf(context))
                        ? child
                        : const Text('账号连接已变化，请重新打开'),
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

Future<void> showCheckInSheet(BuildContext context) {
  final c = DecorationScope.of(context);
  unawaited(c.refreshWallet());
  return _sheet(context, const _CheckInCalendar());
}

class _CheckInCalendar extends StatefulWidget {
  const _CheckInCalendar();
  @override
  State<_CheckInCalendar> createState() => _CheckInCalendarState();
}

class _CheckInCalendarState extends State<_CheckInCalendar> {
  int? _awarded;
  @override
  Widget build(BuildContext context) {
    final c = DecorationScope.of(context);
    final w = c.walletState;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rewards = w.rewards.length == 7 ? w.rewards : kDefaultCheckInRewards;
    final done = w.checkedInToday && w.checkInStreak > 0
        ? (w.checkInStreak - 1) % 7 + 1
        : w.checkInStreak % 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('每日签到', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          '已连签 ${w.checkInStreak} 天 · 累计 ${w.totalCheckIns} 天 · 余额 ${w.stardust} 星尘',
        ),
        const SizedBox(height: 20),
        Row(
          spacing: 4,
          children: [
            for (final (i, reward) in rewards.indexed)
              Expanded(
                child: _Day(
                  day: i + 1,
                  reward: reward,
                  done: i < done,
                  today: i == done - (w.checkedInToday ? 1 : 0),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          _awarded == null
              ? '连续签到第 7 天可领 ${rewards.last} 星尘，之后重新计数。'
              : '+$_awarded 星尘已到账',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.primary),
        ),
        if (c.error != null)
          Text(
            c.error!,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.error),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: w.checkedInToday || c.mutating
              ? null
              : () async {
                  final reward = await c.checkIn();
                  if (context.mounted &&
                      ModalRoute.of(context)?.isCurrent == true) {
                    setState(() => _awarded = reward);
                  }
                },
          child: c.checkingIn
              ? const LoadingIndicator(size: 24)
              : Text(w.checkedInToday ? '已签到' : '签到领取 ${w.nextReward} 星尘'),
        ),
      ],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.reward,
    required this.done,
    required this.today,
  });
  final int day, reward;
  final bool done, today;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (bg, fg) = today
        ? (colors.primary, colors.onPrimary)
        : done
        ? (colors.secondaryContainer, colors.onSecondaryContainer)
        : (colors.surfaceContainerHighest, colors.onSurfaceVariant);
    return Semantics(
      label:
          '第 $day 天，$reward 星尘${done
              ? '，已领取'
              : today
              ? '，待领取'
              : ''}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  today ? '今天' : '$day 天',
                  style: TextStyle(color: fg, fontSize: 12),
                ),
              ),
              const SizedBox(height: 8),
              Icon(
                done
                    ? Icons.check_rounded
                    : day == 7
                    ? Icons.redeem_rounded
                    : Icons.auto_awesome_rounded,
                color: fg,
                size: 18,
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '+$reward',
                  style: TextStyle(color: fg, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DecorationGrid extends StatelessWidget {
  const DecorationGrid({super.key, required this.category});
  final DecorationCategory category;
  @override
  Widget build(BuildContext context) {
    final c = DecorationScope.of(context);
    final items = c.catalogFor(category);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: 162 + MediaQuery.textScalerOf(context).scale(42),
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final worn = c.isEquipped(item);
          final badge = worn
              ? '佩戴中'
              : item.isFree
              ? '免费'
              : c.isOwned(item)
              ? '已拥有'
              : '${item.price} 星尘';
          return Material(
            color: colors.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.circular(24),
            child: InkWell(
              onTap: () => _sheet(context, _ItemDetails(item.id)),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Center(child: _preview(item))),
                    const SizedBox(height: 8),
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: worn
                            ? colors.primary
                            : colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Text(
                          badge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: worn
                                ? colors.onPrimary
                                : colors.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _preview(DecorationItem item) =>
      item.category == DecorationCategory.chatBubble
      ? FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(width: 152, child: DecorationPreview(item: item)),
        )
      : DecorationPreview(item: item, size: 68);
}

class _ItemDetails extends StatelessWidget {
  const _ItemDetails(this.id);
  final String id;
  @override
  Widget build(BuildContext context) {
    final c = DecorationScope.of(context);
    final item = c.resolveItem(id);
    if (item == null) return const Text('该装扮暂不可用');
    final theme = Theme.of(context);
    final worn = c.isEquipped(item);
    final owned = c.isOwned(item);
    final balance = c.walletState.stardust;
    final shortage = !owned && (balance < item.price || c.error == '星尘不足');
    final label = worn
        ? '卸下，恢复默认'
        : owned
        ? '佩戴'
        : shortage
        ? '去签到'
        : '购买 · ${item.price} 星尘';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(item.name, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          '${item.category.label} · ${item.rarity.label} · ${item.author}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
        _TryOn(item),
        const SizedBox(height: 24),
        Text(item.description),
        const SizedBox(height: 12),
        Text(
          '${item.isFree
              ? '免费'
              : owned
              ? '已拥有'
              : '售价 ${item.price} 星尘'} · 余额 $balance 星尘',
        ),
        if (shortage || c.error != null)
          Text(
            shortage ? '星尘不足，签到可领取星尘' : c.error!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: c.mutating
              ? null
              : () async {
                  if (shortage) {
                    await showCheckInSheet(context);
                  } else if (!owned) {
                    await c.purchase(item);
                  } else if (await c.equip(item.category, worn ? null : id) &&
                      context.mounted &&
                      ModalRoute.of(context)?.isCurrent == true) {
                    Navigator.pop(context);
                  }
                },
          child: c.mutating ? const LoadingIndicator(size: 24) : Text(label),
        ),
      ],
    );
  }
}

class _TryOn extends StatelessWidget {
  const _TryOn(this.item);
  final DecorationItem item;
  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    final account = auth.accountScope;
    final profile =
        (account == null ? null : LocalProfileRepository().cached(account)) ??
        const UserProfile();
    final name = profile.nameFor(auth.username);
    Widget avatar(double size) => DecoratedAvatarFrame(
      radius: size / 2,
      frameIdOverride: item.category == DecorationCategory.avatarFrame
          ? item.id
          : null,
      child: UserAvatar(
        displayName: name,
        serverOrigin: auth.adminPage,
        avatarUrl: profile.avatarUrl,
        palette: profile.avatarPalette,
        glyph: profile.avatarGlyph,
        size: size,
      ),
    );
    return switch (item.category) {
      DecorationCategory.chatBubble => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: DecoratedChatBubble(
              bubbleId: item.id,
              child: const Text('今晚一起看电影吧'),
            ),
          ),
          const SizedBox(width: 12),
          avatar(36),
        ],
      ),
      DecorationCategory.avatarFrame => Center(child: avatar(88)),
      DecorationCategory.profileCard => DecoratedProfileCardCanvas(
        cardId: item.id,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              avatar(56),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: DecoratedProfileCardCanvas.textColorOf(
                      context,
                      item.id,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    };
  }
}

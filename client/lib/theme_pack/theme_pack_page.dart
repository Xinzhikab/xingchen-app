import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' show RequestAbortedException;
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../decorations/decoration_controller.dart';
import '../decorations/decoration_models.dart';
import '../decorations/decoration_shop_widgets.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../ui/liquid_glass/controls.dart';
import 'theme_pack_controller.dart';
import 'theme_pack_manifest.dart';
import 'theme_pack_scope.dart';
import 'theme_pack_store.dart';
import 'theme_pack_widgets.dart';

class ThemePackPage extends StatefulWidget {
  const ThemePackPage({super.key, this.controller, this.pickFile});
  final ThemePackController? controller;
  final Future<String?> Function()? pickFile;
  @override
  State<ThemePackPage> createState() => _ThemePackPageState();
}

class _ThemePackPageState extends State<ThemePackPage> {
  ThemePackController? _owned;
  bool _shop = false;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final decorations = DecorationScope.maybeOf(context);
      if (decorations?.service != null) unawaited(decorations!.refresh());
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on RequestAbortedException {
      return;
    } catch (error) {
      if (!mounted) return;
      final text = error is FormatException ? '主题包格式或校验不正确' : '操作未完成，请稍后重试';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<String?> _pick() async {
    // Android providers may omit custom extensions from the MIME filter.
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: false,
    );
    if (result == null) return null;
    final path = result.files.single.path;
    if (path == null ||
        !RegExp(r'[.](zip|xctheme)$', caseSensitive: false).hasMatch(path)) {
      throw const FormatException('请选取 .zip 或 .xctheme');
    }
    return path;
  }

  Future<void> _import(ThemePackController c) => _run(() async {
    final path = await (widget.pickFile ?? _pick)();
    if (path != null && mounted) {
      await c.importLocalZip(path);
      if (mounted) setState(() => _shop = false);
    }
  });
  Future<void> _delete(ThemePackController c, InstalledThemePack pack) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除主题？'),
        content: Text(
          '将移除「${pack.manifest.name}」的本地文件。${c.activeId == pack.id ? '当前装扮将恢复默认。' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _run(() => c.deletePack(pack.id));
  }

  void _coverage(InstalledThemePack pack) {
    const groups = {
      '底栏': 'nav_',
      '首页': 'home_',
      '个人卡面': 'profile_',
      '其他页面': 'other_',
    };
    showGlassSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            Text('槽位覆盖', style: Theme.of(context).textTheme.titleLarge),
            for (final b in Brightness.values)
              Builder(
                builder: (context) {
                  final slots = pack.manifest
                      .resolve(b, files: pack.files)
                      .assets
                      .keys;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 16),
                      Text(
                        '${b == Brightness.light ? '浅色' : '深色'} · ${slots.length}/${themePackSlots.length}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final group in groups.entries)
                        Builder(
                          builder: (context) {
                            final names = slots.where(
                              (slot) => switch (group.value) {
                                'home_' =>
                                  slot.startsWith('home_') ||
                                      slot == 'room_card_bg',
                                'profile_' =>
                                  slot.startsWith('profile_') ||
                                      slot == 'avatar_frame',
                                'other_' => const {
                                  'other_bg',
                                  'mine_bg',
                                  'library_bg',
                                  'source_bg',
                                  'settings_bg',
                                  'player_bg',
                                  'player_loading',
                                  'chat_bg',
                                  'empty_state',
                                  'splash_bg',
                                }.contains(slot),
                                _ => slot.startsWith(group.value),
                              },
                            );
                            return Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                '${group.key}　${names.isEmpty ? '默认' : names.join('、')}',
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            const SizedBox(height: 16),
            const Text('包含共用背景覆盖的页面。未覆盖的槽位沿用系统样式。'),
            const Text(
              '视频加载 player_loading：360×360，支持动图；聊天室 chat_bg：1080×2400；空态 empty_state：480×480；启动页 splash_bg：1080×2400。四个可选槽位不回退共用背景。',
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final decorations = DecorationScope.maybeOf(context);
    final c =
        widget.controller ??
        ThemePackScope.maybeOf(context) ??
        (_owned ??= ThemePackController());
    unawaited(c.initialize());
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final installed = c.installed;
        final items = c.storeItems ?? const <ThemeStoreItem>[];
        final count = _shop ? items.length : installed.length;
        return ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: ThemePackBackground(
            slot: ThemeAssetSlot.otherBg,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                title: const Text('装扮中心'),
                actions: [
                  if (_index != 0 && decorations != null)
                    IconButton(
                      tooltip: '刷新装扮',
                      onPressed: decorations.loading
                          ? null
                          : () => decorations.refresh(forceCatalog: true),
                      icon: const Icon(Icons.refresh_rounded),
                    )
                  else if (_shop)
                    IconButton(
                      tooltip: '刷新商店',
                      onPressed: c.refreshing ? null : c.refreshStore,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                ],
              ),
              body: SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: _index == 0 && !c.ready
                        ? const Center(child: LoadingIndicator())
                        : CustomScrollView(
                            key: PageStorageKey('decoration.scroll.$_index'),
                            slivers: [
                              if (decorations != null)
                                SliverToBoxAdapter(
                                  child: DecorationShopHeader(
                                    index: _index,
                                    onSelected: (index) =>
                                        setState(() => _index = index),
                                  ),
                                ),
                              if (_index != 0)
                                DecorationGrid(
                                  category:
                                      DecorationCategory.values[_index - 1],
                                )
                              else ...[
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    8,
                                    16,
                                    12,
                                  ),
                                  sliver: SliverToBoxAdapter(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _current(c),
                                        const SizedBox(height: 14),
                                        _switcher(c),
                                        if (_shop && c.refreshing)
                                          const Padding(
                                            padding: EdgeInsets.all(24),
                                            child: Center(
                                              child: LoadingIndicator(
                                                semanticsLabel: '正在加载商店',
                                              ),
                                            ),
                                          )
                                        else if (_shop && c.storeError != null)
                                          _empty(
                                            Icons.cloud_off_rounded,
                                            c.storeError!,
                                            TextButton(
                                              onPressed: c.refreshStore,
                                              child: const Text('重试'),
                                            ),
                                          )
                                        else if (count == 0)
                                          _shop
                                              ? _empty(
                                                  Icons.auto_awesome_rounded,
                                                  '官方主题即将上架，也支持直接导入本地 .zip 主题包',
                                                  null,
                                                )
                                              : _empty(
                                                  Icons.palette_outlined,
                                                  '还没有安装主题',
                                                  TextButton(
                                                    onPressed: () {
                                                      setState(
                                                        () => _shop = true,
                                                      );
                                                      if (c.storeItems ==
                                                          null) {
                                                        unawaited(
                                                          c.refreshStore(),
                                                        );
                                                      }
                                                    },
                                                    child: const Text('逛逛主题商店'),
                                                  ),
                                                ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (count > 0)
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      32,
                                    ),
                                    sliver: SliverGrid(
                                      delegate: SliverChildBuilderDelegate((
                                        context,
                                        index,
                                      ) {
                                        final item = _shop
                                            ? items[index]
                                            : null;
                                        final pack = item == null
                                            ? installed[index]
                                            : c.findPack(item.id);
                                        return _tile(c, pack, item);
                                      }, childCount: count),
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            crossAxisSpacing: 12,
                                            mainAxisSpacing: 12,
                                            childAspectRatio: .46,
                                          ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _empty(IconData icon, String title, Widget? action) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
      child: Column(
        children: [
          ThemePackEmptyIllustration(
            fallback: CircleAvatar(
              radius: 32,
              backgroundColor: theme.colorScheme.secondaryContainer,
              child: Icon(
                icon,
                size: 32,
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          ?action,
        ],
      ),
    );
  }

  Widget _current(ThemePackController c) {
    final pack = c.activePack;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前使用',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pack?.manifest.name ?? '星辰默认',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _mode(pack?.manifest.mode ?? ThemePackMode.adaptive),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _cover(pack, null, 100),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: c.busy ? null : () => _import(c),
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('本地导入 .zip'),
                ),
                TextButton(
                  onPressed: pack == null || c.busy
                      ? null
                      : () => _run(c.resetToDefault),
                  child: const Text('恢复默认'),
                ),
                if (c.busy && c.downloadingId == null)
                  const LoadingIndicator(size: 24),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _switcher(ThemePackController c) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget tab(String title, int count, bool selected, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
            decoration: BoxDecoration(
              color: selected ? colors.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                Text(
                  ' · $count',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            tab('已安装', c.installed.length, !_shop, () {
              if (mounted) setState(() => _shop = false);
            }),
            tab('主题商店', c.storeItems?.length ?? 0, _shop, () {
              if (!mounted) return;
              setState(() => _shop = true);
              if (c.storeItems == null) unawaited(c.refreshStore());
            }),
          ],
        ),
      ),
    );
  }

  Widget _mode(ThemePackMode mode) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          mode.label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }

  Widget _cover(InstalledThemePack? pack, ThemeStoreItem? item, double size) {
    final colors = Theme.of(context).colorScheme;
    final uri = item?.preview;
    final file = pack?.preview;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primaryContainer, colors.tertiaryContainer],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.nights_stay_rounded,
          size: size * .5,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
    final image = uri != null
        ? uri.path.toLowerCase().endsWith('.svg')
              ? SvgPicture.network(
                  uri.toString(),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                )
              : Image.network(
                  uri.toString(),
                  fit: BoxFit.cover,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
                  errorBuilder: (_, _, _) => fallback,
                )
        : file != null
        ? ThemePackImage(file: file, fallback: fallback)
        : fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox.square(dimension: size, child: image),
    );
  }

  Widget _tile(
    ThemePackController c,
    InstalledThemePack? pack,
    ThemeStoreItem? item,
  ) {
    final m = pack?.manifest;
    final theme = Theme.of(context);
    final downloading = item != null && item.id == c.downloadingId;
    final update = item != null && m != null && m.version != item.version;
    final active = m != null && c.activeId == m.id;
    final size = item == null
        ? ''
        : item.size >= 1048576
        ? ' · ${(item.size / 1048576).toStringAsFixed(1)} MiB'
        : ' · ${(item.size / 1024).ceil()} KiB';
    return Card.filled(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: InkWell(
        onTap: () => _details(c, pack, item),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  AspectRatio(aspectRatio: .82, child: _cover(pack, item, 180)),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface.withValues(alpha: .78),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          (item?.mode ?? m!.mode).label,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                item?.name ?? m!.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item?.author ?? m!.author} · v${item?.version ?? m!.version}$size',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (downloading)
                Column(
                  children: [
                    LinearProgressIndicator(
                      value: c.progress,
                      semanticsLabel: '下载进度',
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('${(c.progress * 100).round()}%'),
                        TextButton(
                          onPressed: c.cancelDownload,
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ],
                )
              else ...[
                if (item == null && pack != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () => _coverage(pack),
                          child: const Text('槽位覆盖'),
                        ),
                      ),
                      IconButton(
                        tooltip: '删除主题',
                        visualDensity: VisualDensity.compact,
                        onPressed: c.busy ? null : () => _delete(c, pack),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
                _primaryAction(
                  context,
                  c,
                  pack: pack,
                  item: item,
                  update: update,
                  active: active,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _primaryAction(
    BuildContext context,
    ThemePackController c, {
    required InstalledThemePack? pack,
    required ThemeStoreItem? item,
    required bool update,
    required bool active,
    VoidCallback? beforeAction,
  }) {
    final colors = Theme.of(context).colorScheme;
    final baseStyle = FilledButton.styleFrom(
      minimumSize: const Size(double.infinity, 40),
      fixedSize: const Size.fromHeight(40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    );
    if (item != null && (pack == null || update)) {
      return FilledButton.icon(
        style: baseStyle,
        onPressed: c.busy
            ? null
            : () {
                beforeAction?.call();
                unawaited(_run(() => c.downloadAndInstall(item)));
              },
        icon: const Icon(Icons.download_rounded, size: 18),
        label: Text(update ? '更新' : '下载'),
      );
    }
    if (active) {
      return FilledButton.tonalIcon(
        style: baseStyle.copyWith(
          backgroundColor: WidgetStatePropertyAll(colors.primaryContainer),
          foregroundColor: WidgetStatePropertyAll(colors.onPrimaryContainer),
          iconColor: WidgetStatePropertyAll(colors.onPrimaryContainer),
        ),
        onPressed: null,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('使用中'),
      );
    }
    return FilledButton.tonal(
      style: baseStyle,
      onPressed: c.busy
          ? null
          : () {
              beforeAction?.call();
              unawaited(_run(() => c.applyPack(pack!.id)));
            },
      child: const Text('使用'),
    );
  }

  void _details(
    ThemePackController c,
    InstalledThemePack? pack,
    ThemeStoreItem? item,
  ) {
    final title = item?.name ?? pack?.manifest.name ?? '主题';
    final description = item?.description ?? pack?.manifest.description ?? '';
    showGlassSheet<void>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: ListView(
          shrinkWrap: true,
          children: [
            Row(
              children: [
                _cover(pack, item, 92),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      _mode(
                        item?.mode ??
                            pack?.manifest.mode ??
                            ThemePackMode.adaptive,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${item?.author ?? pack?.manifest.author ?? ''} · v${item?.version ?? pack?.manifest.version ?? ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(description),
            ],
            const SizedBox(height: 16),
            if (item != null || pack != null)
              _primaryAction(
                context,
                c,
                pack: pack,
                item: item,
                update:
                    item != null &&
                    pack != null &&
                    pack.manifest.version != item.version,
                active: pack != null && c.activeId == pack.id,
                beforeAction: () => Navigator.pop(context),
              ),
            if (pack != null) ...[
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _coverage(pack);
                },
                child: const Text('查看槽位覆盖'),
              ),
              TextButton.icon(
                onPressed: c.busy
                    ? null
                    : () {
                        Navigator.pop(context);
                        unawaited(_delete(c, pack));
                      },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('删除主题'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

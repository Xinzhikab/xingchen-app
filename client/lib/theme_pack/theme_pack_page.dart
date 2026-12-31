import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' show RequestAbortedException;
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../kazumi/bean/widget/loading_indicator.dart';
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
    final ok = await showDialog<bool>(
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
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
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
        return Scaffold(
          appBar: AppBar(
            title: const Text('主题装扮'),
            actions: [
              if (_shop)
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
                constraints: const BoxConstraints(maxWidth: 680),
                child: !c.ready
                    ? const Center(child: LoadingIndicator())
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        itemCount: count + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _current(c),
                                const SizedBox(height: 20),
                                SegmentedButton<bool>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: false,
                                      label: Text('已安装'),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text('主题商店'),
                                    ),
                                  ],
                                  selected: {_shop},
                                  onSelectionChanged: (value) {
                                    setState(() => _shop = value.single);
                                    if (_shop && c.storeItems == null) {
                                      unawaited(c.refreshStore());
                                    }
                                  },
                                ),
                                const SizedBox(height: 12),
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
                                              setState(() => _shop = true);
                                              if (c.storeItems == null) {
                                                unawaited(c.refreshStore());
                                              }
                                            },
                                            child: const Text('逛逛主题商店'),
                                          ),
                                        ),
                              ],
                            );
                          }
                          final item = _shop ? items[index - 1] : null;
                          final pack = item == null
                              ? installed[index - 1]
                              : c.findPack(item.id);
                          return _tile(c, pack, item);
                        },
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
          CircleAvatar(
            radius: 32,
            backgroundColor: theme.colorScheme.secondaryContainer,
            child: Icon(
              icon,
              size: 32,
              color: theme.colorScheme.onSecondaryContainer,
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
        padding: const EdgeInsets.all(16),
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
                        maxLines: 2,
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
            const SizedBox(height: 16),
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
    final description = item?.description ?? m!.description;
    final size = item == null
        ? ''
        : item.size >= 1048576
        ? ' · ${(item.size / 1048576).toStringAsFixed(1)} MiB'
        : ' · ${(item.size / 1024).ceil()} KiB';
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _cover(pack, item, 80),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item?.name ?? m!.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '${item?.author ?? m!.author} · v${item?.version ?? m!.version}$size',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _mode(item?.mode ?? m!.mode),
                    ],
                  ),
                ),
              ],
            ),
            if (description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            const SizedBox(height: 12),
            if (downloading)
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: c.progress,
                      semanticsLabel: '下载进度',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${(c.progress * 100).round()}%'),
                  TextButton(
                    onPressed: c.cancelDownload,
                    child: const Text('取消'),
                  ),
                ],
              )
            else
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (item == null && pack != null) ...[
                    IconButton(
                      tooltip: '删除主题',
                      onPressed: c.busy ? null : () => _delete(c, pack),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                    TextButton(
                      onPressed: () => _coverage(pack),
                      child: const Text('槽位覆盖'),
                    ),
                  ],
                  if (item != null && (pack == null || update))
                    FilledButton.icon(
                      onPressed: c.busy
                          ? null
                          : () => _run(() => c.downloadAndInstall(item)),
                      icon: const Icon(Icons.download_rounded),
                      label: Text(update ? '更新' : '下载'),
                    )
                  else if (active)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('使用中'),
                    )
                  else
                    FilledButton.tonal(
                      onPressed: c.busy
                          ? null
                          : () => _run(() => c.applyPack(pack!.id)),
                      child: const Text('使用'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'ui/liquid_glass/surfaces.dart';
import 'watch_album.dart';
import 'watch_history.dart';

class WatchAlbumPage extends StatefulWidget {
  WatchAlbumPage({
    super.key,
    required this.accountScope,
    WatchAlbumStore? store,
    this.accountChanges,
    this.isAccountCurrent,
  }) : store = store ?? WatchAlbumStore.instance;

  final String? accountScope;
  final WatchAlbumStore store;
  final Listenable? accountChanges;
  final bool Function()? isAccountCurrent;

  @override
  State<WatchAlbumPage> createState() => _WatchAlbumPageState();
}

class _WatchAlbumPageState extends State<WatchAlbumPage> {
  bool _byFilm = false;
  bool _clearing = false;
  bool _accountEnded = false;

  bool get _current =>
      !_accountEnded && (widget.isAccountCurrent?.call() ?? true);

  @override
  void initState() {
    super.initState();
    widget.accountChanges?.addListener(_onAccountChange);
    _onAccountChange();
  }

  void _onAccountChange() {
    if (widget.isAccountCurrent?.call() == false) _accountEnded = true;
  }

  @override
  void dispose() {
    _accountEnded = true;
    widget.accountChanges?.removeListener(_onAccountChange);
    super.dispose();
  }

  Future<void> _clear(String account) async {
    if (_clearing || !_current) return;
    setState(() => _clearing = true);
    try {
      final confirmed = await showGlassConfirmation(
        context,
        title: '清空观影相册？',
        message: '这会删除当前账号在本机的全部观影照片和配文。手机相册中已保存的副本会保留。',
        confirm: '清空',
        destructive: true,
      );
      if (confirmed != true || !mounted || !_current) return;
      await widget.store.clear(account, isCurrent: () => mounted && _current);
    } catch (_) {
      if (mounted && _current) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('部分照片未能删除，请重试')));
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.accountChanges]),
    builder: (context, _) {
      final account = _current ? widget.accountScope : null;
      return FutureBuilder(
        key: ValueKey(account),
        future: account == null ? null : widget.store.photos(account),
        builder: (context, snapshot) {
          final photos = [...?snapshot.data];
          if (_byFilm) {
            photos.sort((a, b) {
              final film = a.title.compareTo(b.title);
              if (film != 0) return film;
              final recent = b.createdAtMs.compareTo(a.createdAtMs);
              return recent != 0 ? recent : a.id.compareTo(b.id);
            });
          }
          return Scaffold(
            appBar: AppBar(
              title: const Text('观影相册'),
              actions: [
                if (account != null && photos.isNotEmpty)
                  IconButton(
                    tooltip: '清空相册',
                    icon: const Icon(Icons.delete_sweep_outlined),
                    onPressed: _clearing ? null : () => _clear(account),
                  ),
                if (photos.isNotEmpty)
                  PopupMenuButton<bool>(
                    tooltip: '照片排序',
                    icon: const Icon(Icons.sort_rounded),
                    initialValue: _byFilm,
                    onSelected: (byFilm) => setState(() => _byFilm = byFilm),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: false, child: Text('最近拍摄')),
                      PopupMenuItem(value: true, child: Text('按影片排列')),
                    ],
                  ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Text(
                            '${photos.length} 张照片',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ),
                      if (photos.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              children: [
                                const Icon(
                                  Icons.photo_library_outlined,
                                  size: 40,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  snapshot.hasError
                                      ? '暂时无法读取观影相册'
                                      : snapshot.connectionState ==
                                            ConnectionState.waiting
                                      ? '正在读取观影相册…'
                                      : '在放映室播放时点击截图，即可记录精彩瞬间',
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          sliver: SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent:
                                      124 +
                                      MediaQuery.textScalerOf(context)
                                          .scale(72),
                                ),
                            itemCount: photos.length,
                            itemBuilder: (context, index) {
                              final photo = photos[index];
                              return _PhotoCard(
                                photo: photo,
                                onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => _WatchAlbumViewer(
                                      account: account!,
                                      store: widget.store,
                                      id: photo.id,
                                      accountChanges: widget.accountChanges,
                                      isAccountCurrent: () => _current,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _PhotoCard extends StatelessWidget {
  const _PhotoCard({required this.photo, required this.onTap});
  final WatchAlbumPhoto photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _PhotoImage(photo: photo, thumbnail: true)),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    photo.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    '${watchTimeLabel(photo.positionMs)} · ${_date(photo.createdAt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoImage extends StatelessWidget {
  const _PhotoImage({required this.photo, this.thumbnail = false});
  final WatchAlbumPhoto photo;
  final bool thumbnail;

  @override
  Widget build(BuildContext context) => Image.file(
    File(photo.path),
    width: double.infinity,
    height: double.infinity,
    fit: thumbnail ? BoxFit.cover : BoxFit.contain,
    cacheWidth: thumbnail ? 640 : null,
    gaplessPlayback: false,
    errorBuilder: (context, error, stack) => ColoredBox(
      color: thumbnail
          ? Theme.of(context).colorScheme.surfaceContainerHighest
          : Colors.black,
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: thumbnail
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : Colors.white70,
        ),
      ),
    ),
  );
}

class _WatchAlbumViewer extends StatefulWidget {
  const _WatchAlbumViewer({
    required this.account,
    required this.store,
    required this.id,
    this.accountChanges,
    this.isAccountCurrent,
  });

  final String account, id;
  final WatchAlbumStore store;
  final Listenable? accountChanges;
  final bool Function()? isAccountCurrent;

  @override
  State<_WatchAlbumViewer> createState() => _WatchAlbumViewerState();
}

class _WatchAlbumViewerState extends State<_WatchAlbumViewer> {
  bool _busy = false;
  WatchAlbumExport? _export;
  bool get _current => widget.isAccountCurrent?.call() ?? true;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted && _current) _message('操作未完成，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _export?.cancel();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_current) return;
    final export = WatchAlbumExport(
      () => mounted && _current,
      widget.accountChanges,
    );
    _export = export;
    try {
      await _run(() async {
        await widget.store.saveToGallery(
          widget.account,
          widget.id,
          export: export,
        );
        if (mounted && export.active) _message('已保存到手机相册');
      });
    } finally {
      _export = null;
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _edit(WatchAlbumPhoto photo) async {
    var caption = photo.caption;
    final next = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('编辑配文'),
        content: TextFormField(
          initialValue: caption,
          maxLength: 300,
          minLines: 1,
          maxLines: 4,
          onChanged: (text) => caption = text,
          decoration: const InputDecoration(hintText: '记下这一刻的感受'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(caption),
            child: const Text('保存配文'),
          ),
        ],
      ),
    );
    if (mounted && next != null) {
      await _run(
        () => widget.store.editCaption(widget.account, widget.id, next),
      );
    }
  }

  Future<void> _delete() async {
    final confirmed = await showGlassConfirmation(
      context,
      title: '删除这张照片？',
      message: '照片及配文将从观影相册移除。本机相册里已保存的副本会保留。',
      confirm: '删除',
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await widget.store.delete(widget.account, widget.id);
      if (mounted && _current) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.accountChanges]),
    builder: (context, _) => FutureBuilder(
      key: ValueKey(_current),
      future: _current ? widget.store.photo(widget.account, widget.id) : null,
      builder: (context, snapshot) {
        final photo = snapshot.data;
        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            title: Text(photo?.title ?? '观影照片'),
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            actions: [
              if (photo != null) ...[
                IconButton(
                  tooltip: '保存到手机相册',
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.download_outlined),
                ),
                PopupMenuButton<String>(
                  tooltip: '照片操作',
                  enabled: !_busy,
                  onSelected: (action) {
                    switch (action) {
                      case 'edit':
                        _edit(photo);
                      case 'delete':
                        _delete();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑配文')),
                    PopupMenuItem(value: 'delete', child: Text('删除照片')),
                  ],
                ),
              ],
            ],
          ),
          body: photo == null
              ? Center(
                  child: Text(
                    snapshot.connectionState == ConnectionState.waiting
                        ? '正在打开照片…'
                        : '照片已不可用',
                    style: const TextStyle(color: Colors.white70),
                  ),
                )
              : SafeArea(
                  top: false,
                  child: LayoutBuilder(
                    builder: (context, viewport) => ListView(
                      children: [
                        SizedBox(
                          height: (viewport.maxHeight - 72)
                              .clamp(128, double.infinity)
                              .toDouble(),
                          child: InteractiveViewer(
                            maxScale: 5,
                            child: _PhotoImage(photo: photo),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${watchTimeLabel(photo.positionMs)} · ${_date(photo.createdAt)}'
                                '${photo.roomId.isEmpty ? '' : ' · 房间 ${photo.roomId}'}',
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                photo.caption.isEmpty ? '还没有配文' : photo.caption,
                                style: const TextStyle(color: Colors.white),
                              ),
                            ],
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

String _date(DateTime date) =>
    '${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';

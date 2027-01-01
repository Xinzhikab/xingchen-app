import 'package:material_ui/material_ui.dart';

import 'network_favorite_store.dart';
import 'network_source_widgets.dart';

class NetworkFavoriteButton extends StatefulWidget {
  const NetworkFavoriteButton({
    super.key,
    required this.entry,
    required this.isCurrent,
    this.store,
  });
  final NetworkFavoriteEntry Function() entry;
  final bool Function() isCurrent;
  final NetworkFavoriteStore? store;
  @override
  State<NetworkFavoriteButton> createState() => _NetworkFavoriteButtonState();
}

class _NetworkFavoriteButtonState extends State<NetworkFavoriteButton> {
  late final store = widget.store ?? NetworkFavoriteStore.instance;
  late final generation = store.generation;
  bool saving = false;
  bool get current =>
      mounted && generation == store.generation && widget.isCurrent();

  NetworkFavoriteEntry? _entry() {
    try {
      return widget.entry();
    } on FormatException {
      return null;
    }
  }

  Future<void> toggle() async {
    if (!current || saving || !store.available) return;
    final entry = _entry();
    if (entry == null) {
      networkSourceMessage(context, '影片信息不完整，暂时无法收藏');
      return;
    }
    final removing = store.contains(entry.key);
    setState(() => saving = true);
    final saved = await store.toggle(entry);
    if (!mounted) return;
    setState(() => saving = false);
    if (!current) return;
    networkSourceMessage(
      context,
      !saved
          ? '保存失败，请重试'
          : removing
          ? '已取消收藏'
          : '已收藏，可在片库「我的收藏」查看',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (_, _) {
      if (!current || !store.available) return const SizedBox.shrink();
      final entry = _entry();
      if (entry == null) return const SizedBox.shrink();
      final active = store.contains(entry.key);
      return IconButton(
        tooltip: active ? '取消收藏' : '收藏剧集',
        onPressed: saving ? null : toggle,
        icon: Icon(
          active ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
          color: active ? const Color(0xffff758b) : null,
        ),
      );
    },
  );
}

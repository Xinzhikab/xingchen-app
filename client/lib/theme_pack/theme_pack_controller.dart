import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'theme_pack_manifest.dart';
import 'theme_pack_store.dart';

class ThemePackController extends ChangeNotifier {
  ThemePackController({ThemePackStore? store})
    : store = store ?? ThemePackStore();
  final ThemePackStore store;
  final _packs = <String, InstalledThemePack>{};
  final _resolved = <Brightness, ResolvedThemePack>{};
  String? _activeId;
  Future<void>? _initialization;
  bool _disposed = false, _busy = false, _refreshing = false, _ready = false;
  ThemeDownload? _download;
  String? _downloadingId, _storeError;
  double _progress = 0;
  List<ThemeStoreItem>? _items;

  String? get activeId => _activeId;
  InstalledThemePack? get activePack => _packs[_activeId];
  ThemeMode? get themeModeOverride => activePack?.manifest.themeModeOverride;
  List<InstalledThemePack> get installed => List.unmodifiable(_packs.values);
  InstalledThemePack? findPack(String id) => _packs[id];
  List<ThemeStoreItem>? get storeItems => _items;
  bool get ready => _ready;
  bool get busy => _busy;
  bool get refreshing => _refreshing;
  String? get storeError => _storeError;
  String? get downloadingId => _downloadingId;
  double get progress => _progress;
  ResolvedThemePack resolve(Brightness brightness) {
    final pack = activePack;
    if (pack == null) return const ResolvedThemePack();
    return _resolved[brightness] ??= pack.manifest.resolve(
      brightness,
      files: pack.files,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() => _initialization ??= _restore();
  Future<void> _restore() async {
    try {
      for (final pack in await store.installed()) {
        _packs[pack.id] = pack;
      }
      final id = await store.activeId;
      if (id != null && !_packs.containsKey(id)) {
        throw const FormatException('主题已失效');
      }
      _activeId = id;
    } catch (_) {
      debugPrint('无法恢复主题，已使用默认主题');
      _activeId = null;
      _resolved.clear();
      try {
        await store.setActive(null);
      } catch (_) {
        debugPrint('无法清除失效主题记录');
      }
    } finally {
      _ready = true;
      _notify();
    }
  }

  Future<void> _change(Future<void> Function() run) async {
    await initialize();
    if (_disposed || _busy) throw StateError('主题操作不可用');
    _busy = true;
    _notify();
    try {
      await run();
    } finally {
      _busy = false;
      _resolved.clear();
      _notify();
    }
  }

  Future<void> _activate(String? id) async {
    if (id != null && !_packs.containsKey(id)) {
      throw const FormatException('主题未安装');
    }
    await store.setActive(id);
    _activeId = id;
  }

  Future<void> applyPack(String id) => _change(() => _activate(id));
  Future<void> resetToDefault() => _change(() => _activate(null));
  Future<void> importLocalZip(String path) => _change(() async {
    final pack = await store.importFromZipFile(File(path));
    _packs[pack.id] = pack;
    await _activate(pack.id);
  });
  Future<void> deletePack(String id) => _change(() async {
    if (id == activeId) await _activate(null);
    await store.deletePack(id);
    _packs.remove(id);
  });
  Future<void> downloadAndInstall(
    ThemeStoreItem item, {
    ValueChanged<double>? onProgress,
  }) => _change(() async {
    _downloadingId = item.id;
    _download = ThemeDownload();
    _progress = 0;
    _notify();
    try {
      final pack = await store.downloadAndInstall(
        item,
        download: _download,
        onProgress: (value) {
          _progress = value;
          onProgress?.call(value);
          _notify();
        },
      );
      _packs[pack.id] = pack;
    } finally {
      _downloadingId = null;
      _download = null;
      _progress = 0;
    }
  });
  void cancelDownload() => _download?.cancel();
  Future<void> refreshStore() async {
    if (_disposed || _refreshing) return;
    _refreshing = true;
    _storeError = null;
    _notify();
    try {
      _items = List.unmodifiable(await store.fetchIndex());
    } catch (_) {
      _storeError = '暂时无法加载主题商店';
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cancelDownload();
    super.dispose();
  }
}

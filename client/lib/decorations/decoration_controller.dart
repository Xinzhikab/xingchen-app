import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'decoration_models.dart';
import 'decoration_service.dart';
import 'decoration_store.dart';

/// 装扮中心状态：钱包、商店清单、签到、购买、佩戴与素材缓存。
///
/// [service] 为 null 时仅使用本地缓存（未登录或未配置服务器），装扮仍可渲染。
class DecorationController extends ChangeNotifier {
  DecorationController({
    this.service,
    DecorationStore? store,
    this._preferences,
    this.storageScope = '',
    this.assetRetryDelay = const Duration(seconds: 30),
  }) : store = store ?? DecorationStore();

  final DecorationService? service;
  final DecorationStore store;

  /// 区分多账号的存储后缀，例如用户 ID；默认空字符串。
  final String storageScope;

  /// 素材下载失败后的冷却时间，避免滚动重建时反复请求。
  final Duration assetRetryDelay;

  SharedPreferences? _preferences;
  WalletDecorationState _wallet = const WalletDecorationState();
  List<DecorationItem> _remote = const [];
  List<DecorationItem>? _merged;
  Map<String, DecorationItem>? _byId;
  final _purchasing = <String>{};
  final _assetFiles = <String, File>{};
  final _inflight = <String, Future<File?>>{};
  final _failedAt = <String, DateTime>{};
  DecorationCategory? _equipping;
  Future<void>? _initialization, _refreshing;
  bool _loading = false,
      _checkingIn = false,
      _ready = false,
      _disposed = false,
      _catalogFetched = false;
  String? _error;
  int? _lastCheckInReward;
  int _generation = 0;
  bool _stale(int generation) => _disposed || generation != _generation;
  bool get mutating =>
      _checkingIn || _purchasing.isNotEmpty || _equipping != null;

  String get _walletKey => 'decorations.wallet.v1$storageScope';
  String get _equippedKey => 'decorations.equipped.v1$storageScope';

  WalletDecorationState get walletState => _wallet;
  EquippedDecorations get equipped => _wallet.equipped;

  /// 远端清单与内置兜底合并后的目录；远端同 ID 条目优先。
  List<DecorationItem> get catalog => _merged ??= _merge();
  List<DecorationItem> catalogFor(DecorationCategory category) => [
    for (final item in catalog)
      if (item.category == category) item,
  ];
  bool get loading => _loading;
  bool get checkingIn => _checkingIn;
  Set<String> get purchasingIds => Set.unmodifiable(_purchasing);
  DecorationCategory? get equippingCategory => _equipping;
  String? get error => _error;
  bool get ready => _ready;

  /// 最近一次签到获得的星尘，供 UI 展示动画；下次签到前保持不变。
  int? get lastCheckInReward => _lastCheckInReward;
  bool get catalogLoadedFromNetwork => _catalogFetched;

  bool isPurchasing(String itemId) => _purchasing.contains(itemId);
  bool isOwned(DecorationItem item) => item.isFree || _wallet.owns(item.id);
  bool isEquipped(DecorationItem item) =>
      _wallet.equipped[item.category] == item.id;
  DecorationItem? equippedItem(DecorationCategory category) =>
      resolveItem(_wallet.equipped[category]);

  List<DecorationItem> _merge() {
    final ids = {for (final item in _remote) item.id};
    return List.unmodifiable([
      ..._remote,
      for (final item in kBuiltInStarterDecorations)
        if (!ids.contains(item.id)) item,
    ]);
  }

  /// 按 ID 返回装扮（先查远端清单，再查内置兜底），自己与同房好友渲染共用。
  DecorationItem? resolveItem(String? itemId) {
    if (itemId == null || itemId.isEmpty) return null;
    final map = _byId ??= {for (final item in catalog) item.id: item};
    return map[itemId];
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setCatalog(List<DecorationItem> items) {
    _remote = List.unmodifiable(items);
    _merged = null;
    _byId = null;
  }

  Future<SharedPreferences> get _prefs async =>
      _preferences ??= await SharedPreferences.getInstance();

  // ------------------------------------------------------------------ 启动恢复
  Future<void> initialize() => _initialization ??= _restore();

  Future<void> _restore() async {
    final generation = _generation;
    try {
      final prefs = await _prefs;
      if (_stale(generation)) return;
      final raw = prefs.getString(_walletKey);
      var restoredWallet = false;
      if (raw != null) {
        try {
          _wallet = WalletDecorationState.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          );
          restoredWallet = true;
        } catch (_) {
          debugPrint('装扮钱包缓存损坏，已忽略');
        }
      }
      final equippedRaw = prefs.getString(_equippedKey);
      if (!restoredWallet && equippedRaw != null) {
        try {
          // 钱包缓存缺失时，仍能保持上次佩戴的装扮，冷启动不闪烁。
          final equipped = EquippedDecorations.fromJson(
            jsonDecode(equippedRaw),
          );
          _wallet = _wallet.copyWith(equipped: equipped);
        } catch (_) {
          debugPrint('装扮佩戴缓存损坏，已忽略');
        }
      }
      final cached = await store.readCachedIndex();
      if (cached != null) _setCatalog(cached);
    } catch (_) {
      debugPrint('无法恢复装扮缓存');
    } finally {
      _ready = true;
      _notify();
    }
    unawaited(_warmEquipped());
  }

  Future<void> _persist() async {
    final generation = _generation;
    try {
      final prefs = _preferences ?? await _prefs;
      // A completed mutation may still need persisting on normal disposal.
      if (generation != _generation) return;
      await Future.wait([
        prefs.setString(_walletKey, jsonEncode(_wallet.toJson())),
        prefs.setString(_equippedKey, jsonEncode(_wallet.equipped.toJson())),
      ]);
    } catch (_) {
      debugPrint('无法保存装扮缓存');
    }
  }

  void _setWallet(WalletDecorationState state) {
    _wallet = state;
    unawaited(_persist());
    unawaited(_warmEquipped());
  }

  /// 退出登录时清除本账号的装扮状态与缓存记录（素材缓存保留，可跨账号复用）。
  Future<void> reset() async {
    _generation++;
    _checkingIn = false;
    _wallet = const WalletDecorationState();
    _error = null;
    _lastCheckInReward = null;
    _purchasing.clear();
    _equipping = null;
    try {
      final prefs = await _prefs;
      await Future.wait([prefs.remove(_walletKey), prefs.remove(_equippedKey)]);
    } catch (_) {
      debugPrint('无法清除装扮缓存');
    }
    _notify();
  }

  // ------------------------------------------------------------------ 刷新
  Future<void> refresh({bool forceCatalog = false}) async {
    if (_disposed) return;
    final running = _refreshing;
    if (running != null) return running;
    return _refreshing = _refresh(forceCatalog).whenComplete(() {
      _refreshing = null;
    });
  }

  Future<void> _refresh(bool forceCatalog) async {
    final generation = _generation;
    _loading = true;
    _error = null;
    _notify();
    try {
      await initialize();
      if (_stale(generation)) return;
      await Future.wait([_refreshCatalog(forceCatalog), refreshWallet()]);
    } finally {
      _loading = false;
      _notify();
    }
  }

  Future<void> _refreshCatalog(bool force) async {
    if (_catalogFetched && !force) return;
    try {
      _setCatalog(await store.fetchIndex());
      _catalogFetched = true;
      unawaited(_warmEquipped());
    } catch (_) {
      // 断网时沿用缓存与内置兜底，商店依然可浏览。
      debugPrint('装扮商店清单刷新失败，沿用本地缓存');
    }
  }

  /// A balance update must not wait for (or be swallowed by) the CDN fetch.
  Future<void> refreshWallet() async {
    final svc = service;
    if (svc == null || _disposed || mutating) return;
    final initial = _generation;
    await initialize();
    if (_stale(initial)) return;
    final generation = ++_generation;
    _error = null;
    try {
      final state = await svc.fetchState();
      if (_stale(generation)) return;
      _setWallet(state);
      _notify();
    } on DecorationException catch (e) {
      if (!_stale(generation)) {
        _error = e.userMessage;
        _notify();
      }
    }
  }

  // ------------------------------------------------------------------ 操作
  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  /// 每日签到，成功返回获得的星尘，失败或重复返回 null（原因见 [error]）。
  Future<int?> checkIn() async {
    final svc = service;
    if (svc == null) {
      _error = const DecorationException(DecorationException.notConfigured)
          .userMessage;
      _notify();
      return null;
    }
    if (_disposed || mutating || _wallet.checkedInToday) return null;
    final generation = ++_generation;
    _checkingIn = true;
    _error = null;
    _notify();
    try {
      final result = await svc.checkIn();
      if (_stale(generation)) return null;
      _setWallet(result.state);
      if (result.alreadyCheckedIn) {
        _error = const DecorationException(DecorationException.alreadyCheckedIn)
            .userMessage;
        return null;
      }
      _lastCheckInReward = result.reward;
      return result.reward;
    } on DecorationException catch (e) {
      if (_stale(generation)) return null;
      if (e.isAlreadyCheckedIn) {
        _wallet = _wallet.copyWith(checkedInToday: true);
        unawaited(_persist());
      }
      _error = e.userMessage;
      return null;
    } finally {
      if (!_stale(generation)) {
        _checkingIn = false;
        _notify();
      }
    }
  }

  /// 购买装扮，成功返回 true。星尘不足时直接给出明确提示，不发起请求。
  Future<bool> purchase(DecorationItem item) async {
    final svc = service;
    if (isOwned(item)) return true;
    if (_disposed || mutating) return false;
    if (svc == null) {
      _error = const DecorationException(DecorationException.notConfigured)
          .userMessage;
      _notify();
      return false;
    }
    if (item.price > _wallet.stardust) {
      _error = const DecorationException(
        DecorationException.insufficientStardust,
      ).userMessage;
      _notify();
      return false;
    }
    final generation = ++_generation;
    _purchasing.add(item.id);
    _error = null;
    _notify();
    try {
      final state = await svc.purchase(
        itemId: item.id,
        price: item.price,
        category: item.category,
      );
      if (_stale(generation)) return false;
      _setWallet(state);
      return true;
    } on DecorationException catch (e) {
      if (_stale(generation)) return false;
      if (e.isAlreadyOwned) {
        _wallet = _wallet.copyWith(
          ownedItems: {..._wallet.ownedItems, item.id},
        );
        unawaited(_persist());
        return true;
      }
      _error = e.userMessage;
      return false;
    } finally {
      if (!_stale(generation)) {
        _purchasing.remove(item.id);
        _notify();
      }
    }
  }

  /// 佩戴或卸下（[itemId] 为 null）装扮。界面即时响应，失败时回滚。
  Future<bool> equip(DecorationCategory category, String? itemId) async {
    final svc = service;
    if (_disposed || mutating) return false;
    if (_wallet.equipped[category] == itemId) return true;
    if (itemId != null) {
      final item = resolveItem(itemId);
      if (item == null || item.category != category) {
        _error = const DecorationException(DecorationException.itemUnavailable)
            .userMessage;
        _notify();
        return false;
      }
      if (!isOwned(item)) {
        _error = const DecorationException(DecorationException.notOwned)
            .userMessage;
        _notify();
        return false;
      }
    }
    if (svc == null) {
      _error = const DecorationException(DecorationException.notConfigured)
          .userMessage;
      _notify();
      return false;
    }
    final generation = ++_generation;
    final previous = _wallet;
    _equipping = category;
    _error = null;
    _wallet = _wallet.copyWith(
      equipped: _wallet.equipped.withItem(category, itemId),
    );
    _notify();
    unawaited(_warmEquipped());
    try {
      final state = await svc.equip(category, itemId);
      if (_stale(generation)) return false;
      _setWallet(state);
      return true;
    } on DecorationException catch (e) {
      if (_stale(generation)) return false;
      _wallet = previous;
      _error = e.userMessage;
      return false;
    } finally {
      if (!_stale(generation)) {
        _equipping = null;
        _notify();
      }
    }
  }

  // ------------------------------------------------------------------ 素材缓存
  String _assetKey(DecorationItem item) =>
      '${item.id}|${item.assetUrl}|${item.sha256}';

  /// 已校验的本地素材文件；未缓存时返回 null，调用 [ensureAssetCached] 触发下载。
  File? cachedAssetFile(DecorationItem item) => _assetFiles[_assetKey(item)];

  /// 确保素材已缓存：并发请求去重，完成后 [notifyListeners] 无感刷新。
  Future<File?> ensureAssetCached(DecorationItem item) {
    if (item.assetUrl == null) return Future.value();
    final key = _assetKey(item);
    final known = _assetFiles[key];
    if (known != null) return Future.value(known);
    final failed = _failedAt[key];
    if (failed != null && DateTime.now().difference(failed) < assetRetryDelay) {
      return Future.value();
    }
    return _inflight[key] ??= _loadAsset(item, key).whenComplete(() {
      _inflight.remove(key);
    });
  }

  Future<File?> _loadAsset(DecorationItem item, String key) async {
    try {
      final file =
          await store.cachedAsset(item) ?? await store.downloadAsset(item);
      _assetFiles[key] = file;
      _failedAt.remove(key);
      _notify();
      return file;
    } catch (_) {
      _failedAt[key] = DateTime.now();
      return null;
    }
  }

  Future<void> _warmEquipped() async {
    for (final category in DecorationCategory.values) {
      final item = resolveItem(_wallet.equipped[category]);
      if (item != null && item.hasAsset) {
        await ensureAssetCached(item);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class DecorationScope extends InheritedNotifier<DecorationController> {
  const DecorationScope({
    super.key,
    required DecorationController controller,
    required super.child,
  }) : super(notifier: controller);

  static DecorationController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DecorationScope>()?.notifier;

  static DecorationController of(BuildContext context) =>
      maybeOf(context) ??
      (throw FlutterError(
        'DecorationScope 不在组件树中，请在应用根部提供 DecorationController',
      ));

  /// 无作用域时回退内置兜底表，保证装扮在任何位置都能渲染。
  static DecorationItem? resolve(BuildContext context, String? itemId) {
    final controller = maybeOf(context);
    if (controller != null) return controller.resolveItem(itemId);
    if (itemId == null) return null;
    for (final item in kBuiltInStarterDecorations) {
      if (item.id == itemId) return item;
    }
    return null;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';

import 'network_source_models.dart';

typedef NetworkGroupsRequest = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> fields, {
  bool write,
});

class NetworkGroupsException implements Exception {
  const NetworkGroupsException(this.code);
  final String code;
}

class NetworkSourceController extends ChangeNotifier {
  static final NetworkSourceController instance = NetworkSourceController();

  NetworkSourceController({
    Directory? storageDirectory,
    Future<Directory> Function()? directoryLoader,
  }) : _directoryLoader =
           directoryLoader ??
           (() async =>
               storageDirectory ?? await getApplicationSupportDirectory());

  final Future<Directory> Function() _directoryLoader;
  File? _activeFile;
  bool _loading = false;
  bool _disposed = false;
  Object? persistenceError;

  bool get isLoading => _loading;
  final List<NetworkSourceGroup> _groups = <NetworkSourceGroup>[];
  String? _scopeKey;
  int _accountGeneration = 0;
  int _idCounter = 0;

  List<NetworkSourceGroup> get groups => List.unmodifiable(_groups);
  int get accountGeneration => _accountGeneration;
  String? get accountScope => _scopeKey;

  NetworkGroupsRequest? _roomRequest;
  bool Function()? _canManage;
  String? _roomId;
  Object? _roomGeneration;
  bool get isRoomBound => _roomId != null;
  String? get roomId => _roomId;
  Object? get roomGeneration => _roomGeneration;
  bool get canManage => !isRoomBound || (_canManage?.call() ?? false);
  Object? syncError;
  final _snapshots = <String, List<Map<String, dynamic>>>{};
  Future<void> _remoteTail = Future.value();
  Future<void>? _refreshing;
  bool _refreshAgain = false;
  int _dataRevision = 0;
  String? _pendingRefreshKey;
  bool _refreshPending = false;

  bool isBoundTo(String? scope, String? room, Object? generation) =>
      _scopeKey == scope && _roomId == room && _roomGeneration == generation;

  void markRoomRefreshPending({
    required String? cacheScope,
    required String roomId,
    required Object? roomGeneration,
  }) {
    if (cacheScope == null) return;
    final key = jsonEncode([cacheScope, roomId, roomGeneration]);
    _pendingRefreshKey = key;
    if (isBoundTo(cacheScope, roomId, roomGeneration)) {
      _refreshPending = true;
    }
  }

  bool takeRoomRefreshPending() {
    if (!isRoomBound) return false;
    final key = jsonEncode([_scopeKey, _roomId, _roomGeneration]);
    if (_refreshPending || _pendingRefreshKey == key) {
      _refreshPending = false;
      _pendingRefreshKey = null;
      return true;
    }
    return false;
  }

  /// Room mode never edits a local snapshot optimistically. Writes serialize
  /// through the server and every response replaces the complete group list.
  Future<void> bindRoom({
    required String? cacheScope,
    required String? roomId,
    required Object? roomGeneration,
    required NetworkGroupsRequest request,
    required bool Function() canManage,
  }) async {
    if (_disposed) throw StateError('网络片源存储已释放');
    if (cacheScope == null || roomId == null) {
      await bind(null);
      return;
    }
    if (isBoundTo(cacheScope, roomId, roomGeneration)) return;
    final generation = ++_accountGeneration;
    _scopeKey = cacheScope;
    _dataRevision = 0;
    _roomId = roomId;
    _roomGeneration = roomGeneration;
    _roomRequest = request;
    _canManage = canManage;
    _remoteTail = Future.value();
    _refreshing = null;
    _refreshAgain = false;
    _refreshPending =
        _pendingRefreshKey == jsonEncode([cacheScope, roomId, roomGeneration]);
    _activeFile = null;
    persistenceError = syncError = null;
    final key = jsonEncode([cacheScope, roomId]);
    final cached = _snapshots[key];
    _groups
      ..clear()
      ..addAll(cached == null ? [] : _parseGroups(cached));
    _loading = cached == null;
    notifyListeners();
    var hasCache = cached != null;
    try {
      final file = await _fileForScope(key);
      if (generation != _accountGeneration) return;
      _activeFile = file;
      if (!hasCache && _dataRevision == 0 && await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (generation != _accountGeneration) return;
        if (_dataRevision != 0) {
          hasCache = true;
          _persistSync();
          return;
        }
        final loaded = _parseGroups(data is Map ? data['groups'] : null);
        _groups
          ..clear()
          ..addAll(loaded);
        _snapshots[key] = loaded.map((g) => g.toJson()).toList();
        hasCache = true;
      }
    } catch (_) {
      // An unavailable cache must not block the authenticated server read.
    } finally {
      if (generation == _accountGeneration) {
        _loading = false;
        notifyListeners();
      }
    }
    if (generation != _accountGeneration) return;
    if (_dataRevision != 0) {
      hasCache = true;
      if (_activeFile != null) _persistSync();
    }
    if (!hasCache) {
      try {
        await refresh();
      } catch (_) {
        /* Display a manual retry action. */
      }
    }
  }

  List<NetworkSourceGroup> _parseGroups(Object? raw) {
    if (raw is! List) throw const FormatException('房间分组响应格式无效');
    final parsed = <NetworkSourceGroup>[];
    final ids = <String>{};
    for (final item in raw) {
      if (item is! Map) throw const FormatException('房间分组格式无效');
      final group = NetworkSourceGroup.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (group.id.isEmpty || !ids.add(group.id)) {
        throw const FormatException('房间分组标识无效');
      }
      parsed.add(group);
    }
    return parsed;
  }

  Future<Map<String, dynamic>> _remote(
    Map<String, dynamic> fields, {
    required bool write,
  }) {
    final generation = _accountGeneration;
    final request = _roomRequest;
    Future<Map<String, dynamic>> run() async {
      if (_disposed || generation != _accountGeneration || request == null) {
        throw const NetworkGroupsException('STALE_REQUEST');
      }
      if (write && !canManage) throw const NetworkGroupsException('FORBIDDEN');
      try {
        final response = await request(fields, write: write);
        if (_disposed || generation != _accountGeneration) {
          throw const NetworkGroupsException('STALE_REQUEST');
        }
        if (write && !canManage) {
          throw const NetworkGroupsException('FORBIDDEN');
        }
        if (response['success'] != true) {
          throw NetworkGroupsException(
            (response['code'] ?? response['error'] ?? 'INVALID_RESPONSE')
                .toString(),
          );
        }
        final loaded = _parseGroups(response['groups']);
        _groups
          ..clear()
          ..addAll(loaded);
        syncError = null;
        _dataRevision++;
        final key = jsonEncode([_scopeKey, _roomId]);
        _snapshots[key] = loaded.map((g) => g.toJson()).toList();
        while (_snapshots.length > 12) {
          _snapshots.remove(_snapshots.keys.first);
        }
        if (_activeFile != null) _persistSync();
        notifyListeners();
        return response;
      } catch (error) {
        if (!_disposed && generation == _accountGeneration) {
          syncError = error;
          notifyListeners();
        }
        rethrow;
      }
    }

    final future = _remoteTail.then((_) => run());
    _remoteTail = future.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return future;
  }

  Future<void> refresh({bool afterPending = false}) {
    if (!isRoomBound) return Future.value();
    final pending = _refreshing;
    if (pending != null) {
      if (afterPending) _refreshAgain = true;
      return pending;
    }
    final generation = _accountGeneration;
    Future<void> load() async {
      do {
        _refreshAgain = false;
        await _remote({'op': 'list'}, write: false);
      } while (generation == _accountGeneration && _refreshAgain);
    }

    final future = load();
    _refreshing = future;
    return future.whenComplete(() {
      if (generation == _accountGeneration) _refreshing = null;
    });
  }

  Future<NetworkSourceGroup> createGroupAsync(String name) async {
    if (!isRoomBound) return createGroup(name);
    final normalized = _validateGroupName(name);
    if (_groups.any((g) => g.name == normalized)) throw StateError('分组名称已存在');
    final response = await _remote({
      'op': 'createGroup',
      'name': normalized,
    }, write: true);
    return groupById(response['groupId']?.toString() ?? '') ??
        (throw const FormatException('服务端未返回新分组'));
  }

  Future<void> renameGroupAsync(String id, String name) async {
    if (!isRoomBound) {
      renameGroup(id, name);
      return;
    }
    final normalized = _validateGroupName(name);
    if (_groups.any((g) => g.id != id && g.name == normalized)) {
      throw StateError('分组名称已存在');
    }
    await _remote({
      'op': 'renameGroup',
      'groupId': id,
      'name': normalized,
    }, write: true);
  }

  Future<void> deleteGroupAsync(String id) async {
    if (!isRoomBound) {
      deleteGroup(id);
      return;
    }
    await _remote({'op': 'deleteGroup', 'groupId': id}, write: true);
  }

  Future<({int added, int updated, int skipped})> importRulesAsync(
    String id,
    List<Plugin> plugins, {
    String? origin,
  }) async {
    if (!isRoomBound) return importRules(id, plugins, origin: origin);
    if (plugins.isEmpty) return (added: 0, updated: 0, skipped: 0);
    final generation = _accountGeneration;
    const maxChunkBytes = 256 * 1024;
    const maxSinglePayloadBytes = 480 * 1024;
    Map<String, dynamic> payload(List<Map<String, dynamic>> rules) => {
      'op': 'importRules',
      'groupId': id,
      'plugins': rules,
      'origin': ?origin,
    };
    final overhead = utf8.encode(jsonEncode(payload([]))).length;
    final chunks = <List<Map<String, dynamic>>>[];
    var chunk = <Map<String, dynamic>>[];
    var size = overhead;
    for (final plugin in plugins) {
      final rule = NetworkSourceRule.pluginJson(plugin);
      final bytes = utf8.encode(jsonEncode(rule)).length;
      if (overhead + bytes > maxSinglePayloadBytes) {
        throw const NetworkGroupsException('PAYLOAD_TOO_LARGE');
      }
      if (chunk.isNotEmpty && size + 1 + bytes > maxChunkBytes) {
        chunks.add(chunk);
        chunk = [];
        size = overhead;
      }
      size += bytes + (chunk.isEmpty ? 0 : 1);
      chunk.add(rule);
    }
    if (chunk.isNotEmpty) chunks.add(chunk);
    var added = 0, updated = 0, skipped = 0;
    for (final rules in chunks) {
      // Never let the next chunk capture a new room/account after an await.
      if (_disposed || generation != _accountGeneration || !isRoomBound) {
        throw const NetworkGroupsException('STALE_REQUEST');
      }
      final result = await _remote(payload(rules), write: true);
      if (_disposed || generation != _accountGeneration) {
        throw const NetworkGroupsException('STALE_REQUEST');
      }
      added += (result['added'] as num?)?.toInt() ?? 0;
      updated += (result['updated'] as num?)?.toInt() ?? 0;
      skipped += (result['skipped'] as num?)?.toInt() ?? 0;
    }
    return (added: added, updated: updated, skipped: skipped);
  }

  Future<void> setRuleEnabledAsync(
    String groupId,
    String ruleId,
    bool enabled,
  ) async {
    if (!isRoomBound) {
      setRuleEnabled(groupId, ruleId, enabled);
      return;
    }
    await _remote({
      'op': 'setRuleEnabled',
      'groupId': groupId,
      'ruleId': ruleId,
      'enabled': enabled,
    }, write: true);
  }

  Future<void> removeRuleAsync(String groupId, String ruleId) async {
    if (!isRoomBound) {
      removeRule(groupId, ruleId);
      return;
    }
    await _remote({
      'op': 'removeRule',
      'groupId': groupId,
      'ruleId': ruleId,
    }, write: true);
  }

  Future<void> reorderRulesAsync(
    String groupId,
    int oldIndex,
    int newIndex,
  ) async {
    if (!isRoomBound) {
      reorderRules(groupId, oldIndex, newIndex);
      return;
    }
    final rules = List<NetworkSourceRule>.of(groupById(groupId)?.rules ?? []);
    if (oldIndex < 0 ||
        oldIndex >= rules.length ||
        newIndex < 0 ||
        newIndex > rules.length) {
      throw RangeError('排序索引无效');
    }
    if (oldIndex < newIndex) newIndex--;
    rules.insert(newIndex, rules.removeAt(oldIndex));
    await _remote({
      'op': 'reorderRules',
      'groupId': groupId,
      'ruleIds': rules.map((r) => r.id).toList(),
    }, write: true);
  }

  Future<void> bind(Object? accountScope) async {
    if (_disposed) throw StateError('网络片源存储已释放');
    _roomId = null;
    _roomGeneration = null;
    _roomRequest = null;
    _canManage = null;
    _remoteTail = Future.value();
    _refreshing = null;
    _refreshAgain = false;
    _refreshPending = false;
    syncError = null;
    final generation = ++_accountGeneration;
    final value = accountScope?.toString();
    final scope = value == null || value.trim().isEmpty ? null : value;
    _scopeKey = scope;
    _activeFile = null;
    persistenceError = null;
    _loading = scope != null;
    _groups.clear();
    notifyListeners();
    if (scope == null) return;

    try {
      final file = await _fileForScope(scope);
      if (generation != _accountGeneration) return;
      _activeFile = file;
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      final rawGroups = decoded is Map ? decoded['groups'] : decoded;
      if (rawGroups is! List) throw const FormatException('分组文件格式错误');
      final loaded = <NetworkSourceGroup>[];
      for (final item in rawGroups) {
        if (item is Map) {
          loaded.add(
            NetworkSourceGroup.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
      if (generation != _accountGeneration) return;
      _groups
        ..clear()
        ..addAll(loaded);
      notifyListeners();
    } catch (_) {
      if (generation != _accountGeneration) return;
      _groups.clear();
    } finally {
      if (generation == _accountGeneration) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountGeneration++;
    _groups.clear();
    _activeFile = null;
    super.dispose();
  }

  void _requireReady() {
    if (isRoomBound) {
      throw const NetworkGroupsException('REMOTE_WRITE_REQUIRED');
    }
    if (_disposed || _scopeKey == null || _loading || _activeFile == null) {
      throw StateError('请先等待网络片源账号绑定完成');
    }
  }

  NetworkSourceGroup createGroup(String name) {
    _requireReady();
    final normalized = _validateGroupName(name);
    if (_groups.any((group) => group.name == normalized)) {
      throw StateError('分组名称已存在');
    }
    final now = DateTime.now();
    final group = NetworkSourceGroup(
      id: _newId('group'),
      name: normalized,
      createdAt: now,
      updatedAt: now,
    );
    _groups.add(group);
    _persistAndNotify();
    return group;
  }

  void renameGroup(String groupId, String name) {
    final group = _requireGroup(groupId);
    final normalized = _validateGroupName(name);
    if (_groups.any((item) => item.id != groupId && item.name == normalized)) {
      throw StateError('分组名称已存在');
    }
    group.name = normalized;
    group.updatedAt = DateTime.now();
    _persistAndNotify();
  }

  bool deleteGroup(String groupId) {
    _requireReady();
    final before = _groups.length;
    _groups.removeWhere((group) => group.id == groupId);
    final removed = _groups.length != before;
    if (removed) _persistAndNotify();
    return removed;
  }

  NetworkSourceGroup? groupById(String groupId) {
    for (final group in _groups) {
      if (group.id == groupId) return group;
    }
    return null;
  }

  ({int added, int updated, int skipped}) importRules(
    String groupId,
    List<Plugin> plugins, {
    String? origin,
  }) {
    final group = _requireGroup(groupId);
    var added = 0;
    var updated = 0;
    var skipped = 0;
    for (final plugin in plugins) {
      if (plugin.name.trim().isEmpty) {
        skipped++;
        continue;
      }
      final key = pluginNameKey(plugin.name);
      final index = group.rules.indexWhere(
        (rule) => pluginNameKey(rule.plugin.name) == key,
      );
      if (index < 0) {
        group.rules.add(
          NetworkSourceRule(id: _newId('rule'), plugin: plugin, origin: origin),
        );
        added++;
      } else {
        final current = group.rules[index];
        if (jsonEncode(NetworkSourceRule.pluginJson(current.plugin)) ==
                jsonEncode(NetworkSourceRule.pluginJson(plugin)) &&
            (origin == null || origin == current.origin)) {
          skipped++;
          continue;
        }
        group.rules[index] = NetworkSourceRule(
          id: current.id,
          plugin: plugin,
          enabled: current.enabled,
          importedAt: current.importedAt,
          origin: origin ?? current.origin,
        );
        updated++;
      }
    }
    if (added > 0 || updated > 0) {
      group.updatedAt = DateTime.now();
      _persistAndNotify();
    }
    return (added: added, updated: updated, skipped: skipped);
  }

  NetworkSourceRule upsertRule(
    String groupId,
    Plugin plugin, {
    String? ruleId,
    String? origin,
  }) {
    final group = _requireGroup(groupId);
    if (plugin.name.trim().isEmpty) throw const FormatException('规则名称不能为空');
    ruleId = ruleId?.trim();
    if (ruleId == '') ruleId = null;
    final duplicate = group.rules.where(
      (rule) => pluginNameKey(rule.name) == pluginNameKey(plugin.name),
    );
    if (ruleId != null && duplicate.any((rule) => rule.id != ruleId)) {
      throw StateError('分组内已有同名规则');
    }
    final index = ruleId == null
        ? group.rules.indexWhere(
            (rule) =>
                pluginNameKey(rule.plugin.name) == pluginNameKey(plugin.name),
          )
        : group.rules.indexWhere((rule) => rule.id == ruleId);
    final rule = index >= 0
        ? NetworkSourceRule(
            id: group.rules[index].id,
            plugin: plugin,
            enabled: group.rules[index].enabled,
            importedAt: group.rules[index].importedAt,
            origin: origin ?? group.rules[index].origin,
          )
        : NetworkSourceRule(
            id: ruleId?.trim().isNotEmpty == true
                ? ruleId!.trim()
                : _newId('rule'),
            plugin: plugin,
            origin: origin,
          );
    if (index >= 0) {
      group.rules[index] = rule;
    } else {
      group.rules.add(rule);
    }
    group.updatedAt = DateTime.now();
    _persistAndNotify();
    return rule;
  }

  bool setRuleEnabled(String groupId, String ruleId, bool enabled) {
    final group = _requireGroup(groupId);
    final index = group.rules.indexWhere((rule) => rule.id == ruleId);
    if (index < 0) return false;
    if (group.rules[index].enabled == enabled) return true;
    group.rules[index].enabled = enabled;
    group.updatedAt = DateTime.now();
    _persistAndNotify();
    return true;
  }

  bool removeRule(String groupId, String ruleId) {
    final group = _requireGroup(groupId);
    final before = group.rules.length;
    group.rules.removeWhere((rule) => rule.id == ruleId);
    final removed = group.rules.length != before;
    if (removed) {
      group.updatedAt = DateTime.now();
      _persistAndNotify();
    }
    return removed;
  }

  bool reorderRules(String groupId, int oldIndex, int newIndex) {
    final group = _requireGroup(groupId);
    if (oldIndex < 0 ||
        oldIndex >= group.rules.length ||
        newIndex < 0 ||
        newIndex > group.rules.length) {
      return false;
    }
    if (oldIndex < newIndex) newIndex--;
    final rule = group.rules.removeAt(oldIndex);
    group.rules.insert(newIndex.clamp(0, group.rules.length).toInt(), rule);
    group.updatedAt = DateTime.now();
    _persistAndNotify();
    return true;
  }

  String exportGroupJson(String groupId) {
    final group = groupById(groupId) ?? (throw StateError('分组不存在'));
    return const JsonEncoder.withIndent('  ').convert(group.toJson());
  }

  String exportRuleJson(NetworkSourceRule rule) =>
      const JsonEncoder.withIndent('  ')
          .convert(NetworkSourceRule.pluginJson(rule.plugin));

  Future<File> _fileForScope(String scope) async {
    final base = await _directoryLoader();
    final directory = Directory('${base.path}/network_sources');
    await directory.create(recursive: true);
    final hash = sha256.convert(utf8.encode(scope)).toString();
    return File('${directory.path}/$hash.json');
  }

  void _persistAndNotify() {
    _persistSync();
    notifyListeners();
  }

  void _persistSync() {
    final file = _activeFile!;
    final tmp = File('${file.path}.tmp');
    try {
      tmp.writeAsStringSync(
        jsonEncode({'groups': _groups.map((g) => g.toJson()).toList()}),
        flush: true,
      );
      tmp.renameSync(file.path);
      persistenceError = null;
    } catch (error) {
      persistenceError = error;
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }

  NetworkSourceGroup _requireGroup(String id) {
    _requireReady();
    return groupById(id) ?? (throw StateError('未找到网络片源分组'));
  }

  String _validateGroupName(String name) {
    final value = name.trim();
    if (value.isEmpty || value.runes.length > 32) {
      throw const FormatException('分组名称长度必须为 1–32 个字符');
    }
    return value;
  }

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';
}

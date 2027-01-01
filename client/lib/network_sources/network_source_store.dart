import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';

import 'network_source_models.dart';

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

  Future<void> bind(Object? accountScope) async {
    if (_disposed) throw StateError('网络片源存储已释放');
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
    final group = _requireGroup(groupId);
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

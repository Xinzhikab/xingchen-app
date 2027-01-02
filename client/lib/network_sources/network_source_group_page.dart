import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../auth_service.dart';
import '../theme_pack/theme_pack_widgets.dart';
import '../room.dart';
import '../ui/liquid_glass/controls.dart';
import 'network_source_import_sheet.dart';
import 'network_source_importer.dart';
import 'network_source_models.dart';
import 'network_source_resolver.dart';
import 'network_source_search_page.dart';
import 'network_source_store.dart';
import 'network_source_widgets.dart';

Future<NetworkSourceGroup?> showNetworkSourceGroupNameDialog(
  BuildContext context, {
  required NetworkSourceController controller,
  String? groupId,
  bool Function()? isAccountCurrent,
}) => showGlassDialog<NetworkSourceGroup>(
  context: context,
  builder: (_) => _GroupNameDialog(
    controller: controller,
    groupId: groupId,
    isAccountCurrent: isAccountCurrent,
  ),
);

class _GroupNameDialog extends StatefulWidget {
  const _GroupNameDialog({
    required this.controller,
    this.groupId,
    this.isAccountCurrent,
  });
  final NetworkSourceController controller;
  final String? groupId;
  final bool Function()? isAccountCurrent;
  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final generation = widget.controller.accountGeneration;
  late final input = TextEditingController(
    text: widget.controller.groupById(widget.groupId ?? '')?.name ?? '',
  );
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  bool saving = false;
  Future<void> _save() async {
    if (saving) return;
    if (generation != widget.controller.accountGeneration ||
        widget.controller.isLoading ||
        !widget.controller.canManage ||
        widget.controller.accountScope == null ||
        widget.isAccountCurrent?.call() == false ||
        (widget.groupId != null &&
            widget.controller.groupById(widget.groupId!) == null)) {
      setState(() => error = '账号或分组已变化，请返回后重试');
      return;
    }
    setState(() => saving = true);
    try {
      final NetworkSourceGroup group;
      if (widget.groupId case final id?) {
        await widget.controller.renameGroupAsync(id, input.text);
        group = widget.controller.groupById(id)!;
      } else {
        group = await widget.controller.createGroupAsync(input.text);
      }
      if (mounted && generation == widget.controller.accountGeneration) {
        Navigator.pop(context, group);
      }
    } on FormatException {
      if (mounted) setState(() => error = '分组名称长度必须为 1–32 个字符');
    } on StateError {
      if (mounted) setState(() => error = '分组名称已存在或当前无法保存');
    } catch (cause) {
      if (mounted) setState(() => error = networkSourceErrorMessage(cause));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.groupId == null ? '添加网络片源分组' : '重命名分组'),
    content: TextField(
      key: const Key('network-group-name'),
      controller: input,
      autofocus: true,
      enabled: !saving,
      maxLength: 32,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: '分组名称',
        hintText: '例如：我的影视',
        errorText: error,
      ),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: saving ? null : _save, child: const Text('保存')),
    ],
  );
}

class NetworkSourceGroupPage extends StatefulWidget {
  const NetworkSourceGroupPage({
    super.key,
    required this.groupId,
    this.controller,
    this.importer,
    this.resolver,
    this.auth,
    this.room,
    this.openPlayer,
    this.isAccountCurrent,
    this.onSearch,
  });
  final String groupId;
  final NetworkSourceController? controller;
  final NetworkSourceImporter? importer;
  final NetworkSourceResolver? resolver;
  final AuthService? auth;
  final Room? room;
  final VoidCallback? openPlayer;
  final bool Function()? isAccountCurrent;

  /// Optional navigation override for embedding this page.
  final void Function(String keyword, String? ruleId)? onSearch;
  @override
  State<NetworkSourceGroupPage> createState() => _NetworkSourceGroupPageState();
}

class _NetworkSourceGroupPageState extends State<NetworkSourceGroupPage> {
  late final store = widget.controller ?? NetworkSourceController.instance;
  late final session = NetworkGroupSession(
    store,
    widget.groupId,
    isAccountCurrent: () =>
        widget.isAccountCurrent?.call() != false &&
        networkSourceAccountMatches(store, widget.auth, widget.room),
  );
  final search = TextEditingController();
  bool get current => mounted && session.current;
  bool get manage =>
      current &&
      store.canManage &&
      (widget.auth == null ||
          (widget.auth!.canManageDrive && !widget.auth!.recovering.value));
  Future<void> _manage(Future<void> Function() action) async {
    if (!manage) return;
    try {
      await action();
    } catch (error) {
      if (mounted && session.current) {
        networkSourceMessage(context, networkSourceErrorMessage(error));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    widget.auth?.room.addListener(_changed);
    widget.auth?.recovering.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    widget.auth?.room.removeListener(_changed);
    widget.auth?.recovering.removeListener(_changed);
    search.dispose();
    super.dispose();
  }

  void _search({String? ruleId}) {
    if (!current) return;
    final group = store.groupById(widget.groupId)!;
    if (ruleId != null && !group.enabledRules.any((r) => r.id == ruleId)) {
      networkSourceMessage(context, '请先启用该规则再搜索');
      return;
    }
    if (group.enabledCount == 0) {
      networkSourceMessage(context, '请先导入并启用规则');
      return;
    }
    final override = widget.onSearch;
    if (override != null) {
      override(search.text.trim(), ruleId);
      return;
    }
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => NetworkSourceSearchPage(
          groupId: widget.groupId,
          controller: store,
          resolver: widget.resolver,
          auth: widget.auth,
          room: widget.room,
          openPlayer: widget.openPlayer,
          initialKeyword: search.text.trim(),
          onlyRuleId: ruleId,
          isAccountCurrent: () => current,
        ),
      ),
    );
  }

  void _import([NetworkSourceImportMode mode = NetworkSourceImportMode.paste]) {
    if (!manage) return;
    showNetworkSourceImportSheet(
      context,
      groupId: widget.groupId,
      controller: store,
      importer: widget.importer,
      initialMode: mode,
      isAccountCurrent: () => manage,
      permissionChanges: widget.auth == null
          ? null
          : Listenable.merge([widget.auth!.room, widget.auth!.recovering]),
    );
  }

  Future<void> _deleteGroup() async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('删除分组？'),
        content: const Text('将删除此房间分组及其中的规则，同房成员会同步更新。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!manage || confirmed != true) return;
    await _manage(() async {
      await store.deleteGroupAsync(widget.groupId);
      if (mounted && store.accountGeneration == session.generation) {
        Navigator.pop(context);
      }
    });
  }

  Future<void> _groupMenu(String action) async {
    if (!manage) return;
    if (action == 'refresh') {
      await _manage(store.refresh);
      return;
    }
    if (action == 'rename') {
      await showNetworkSourceGroupNameDialog(
        context,
        controller: store,
        groupId: widget.groupId,
        isAccountCurrent: () => current,
      );
    } else if (action == 'export') {
      final json = store.exportGroupJson(widget.groupId);
      await Clipboard.setData(ClipboardData(text: json));
      if (mounted && current) networkSourceMessage(context, '已复制整组 JSON');
    } else if (action == 'delete') {
      await _deleteGroup();
    }
  }

  Future<void> _ruleMenu(NetworkSourceRule rule, String action) async {
    if (!current) return;
    if (action == 'up' || action == 'down') {
      if (!manage) return;
      final index = store
          .groupById(widget.groupId)!
          .rules
          .indexWhere((r) => r.id == rule.id);
      await _manage(
        () => store.reorderRulesAsync(
          widget.groupId,
          index,
          action == 'up' ? index - 1 : index + 2,
        ),
      );
      return;
    }
    if (action == 'delete') {
      if (!manage) return;
      final confirmed = await showGlassDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('删除规则？'),
          content: Text('从房间分组移除「${rule.name}」'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (manage && confirmed == true) {
        await _manage(() => store.removeRuleAsync(widget.groupId, rule.id));
      }
      return;
    }
    final json = store.exportRuleJson(rule);
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: json));
      if (mounted && current) networkSourceMessage(context, '已复制规则 JSON');
    } else {
      await showGlassDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('规则 JSON'),
          content: SizedBox(width: 600, child: SelectableText(json)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    }
  }

  Widget _rule(NetworkSourceRule rule) {
    final host = Uri.tryParse(rule.plugin.baseUrl)?.host ?? rule.plugin.baseUrl;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: NetworkSourcePanel(
        child: Column(
          children: [
            ListTile(
              key: ValueKey('network-rule-${rule.id}'),
              title: Text(
                rule.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${rule.plugin.version} · ${rule.plugin.type}\n$host${rule.origin == null ? '' : '\n来源：${rule.origin}'}',
              ),
              isThreeLine: true,
              onTap: () => _search(ruleId: rule.id),
              trailing: PopupMenuButton<String>(
                tooltip: '${rule.name} 更多操作',
                onSelected: (action) => _ruleMenu(rule, action),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'view', child: Text('查看规则 JSON')),
                  PopupMenuItem(value: 'copy', child: Text('复制规则 JSON')),
                  if (manage) ...[
                    PopupMenuItem(
                      value: 'up',
                      enabled:
                          store.groupById(widget.groupId)!.rules.first.id !=
                          rule.id,
                      child: const Text('上移规则'),
                    ),
                    PopupMenuItem(
                      value: 'down',
                      enabled:
                          store.groupById(widget.groupId)!.rules.last.id !=
                          rule.id,
                      child: const Text('下移规则'),
                    ),
                    const PopupMenuItem(value: 'delete', child: Text('删除规则')),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      rule.enabled ? '已启用 · 点击规则搜片' : '已停用',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (manage)
                    Switch(
                      key: ValueKey('network-rule-enabled-${rule.id}'),
                      value: rule.enabled,
                      onChanged: (value) {
                        if (current) {
                          _manage(
                            () => store.setRuleEnabledAsync(
                              widget.groupId,
                              rule.id,
                              value,
                            ),
                          );
                        }
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = session.current ? store.groupById(widget.groupId) : null;
    return NetworkSourceScaffold(
      title: group?.name ?? '网络片源分组',
      actions: [
        if (manage)
          IconButton(
            tooltip: '导入规则',
            onPressed: group == null ? null : () => _import(),
            icon: const Icon(Icons.add_to_photos_outlined),
          ),
        if (group != null && manage)
          PopupMenuButton<String>(
            tooltip: '分组更多操作',
            onSelected: _groupMenu,
            itemBuilder: (_) => [
              PopupMenuItem(value: 'rename', child: Text('重命名分组')),
              PopupMenuItem(value: 'export', child: Text('复制导出整组 JSON')),
              PopupMenuItem(value: 'delete', child: Text('删除分组')),
            ],
          ),
        if (group != null && store.isRoomBound)
          IconButton(
            tooltip: '刷新网络片源分组',
            onPressed: () async {
              try {
                await store.refresh();
              } catch (error) {
                if (context.mounted) {
                  networkSourceMessage(
                    context,
                    networkSourceErrorMessage(error),
                  );
                }
              }
            },
            icon: const Icon(Icons.refresh),
          ),
      ],
      child: group == null
          ? networkSourceUnavailable
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const Key('network-group-search'),
                  controller: search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    labelText: '在分组中搜片',
                    hintText: '输入片名，搜索已启用的规则',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: '搜索分组',
                      onPressed: () => _search(),
                      icon: const Icon(Icons.arrow_forward),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '片源规则',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Text('${group.enabledCount}/${group.ruleCount} 个源启用'),
                  ],
                ),
                const SizedBox(height: 16),
                if (group.rules.isEmpty)
                  NetworkSourcePanel(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const ThemePackEmptyIllustration(
                            fallback: Icon(
                              Icons.video_library_outlined,
                              size: 40,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '分组里还没有规则',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            manage
                                ? '导入 Kazumi 规则后，房间成员即可点选片源搜片。'
                                : '等待房主或管理员导入片源规则。',
                          ),
                          const SizedBox(height: 24),
                          if (manage) ...[
                            FilledButton(
                              onPressed: () => _import(),
                              child: const Text('粘贴 JSON / Base64'),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: () =>
                                  _import(NetworkSourceImportMode.file),
                              child: const Text('导入本地 .json 文件'),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: () =>
                                  _import(NetworkSourceImportMode.repository),
                              child: const Text('从 Kazumi 规则仓库 / 链接导入'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                for (final rule in group.rules) _rule(rule),
                if (store.persistenceError != null)
                  const NetworkSourceNotice('本机保存失败，请检查存储空间后重试', error: true),
              ],
            ),
    );
  }
}

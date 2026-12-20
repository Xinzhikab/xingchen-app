import 'package:flutter/material.dart';

import '../source_v2.dart';
import '../source_overview.dart';
import '../theme.dart';
import '../widgets.dart';
import '../session.dart';
import 'room_drive_route.dart';
import 'library_settings.dart';
import 'live_platforms.dart';
import 'source_hub.dart';
import 'source_v2_pages.dart';
import 'rule_subscriptions.dart';

class SourceManagement extends StatefulWidget {
  const SourceManagement({
    super.key,
    required this.category,
    required this.model,
    required this.manager,
    required this.managed,
    this.initialDrives,
    this.initialRules,
    this.onRefreshNeeded,
  });
  final MediaSourceCategory category;
  final SourceV2Controller model;
  final bool manager, managed;
  final List<Map>? initialDrives, initialRules;
  final VoidCallback? onRefreshNeeded;
  @override
  State<SourceManagement> createState() => _SourceManagementState();
}

class _SourceManagementState extends State<SourceManagement> {
  SourceV2Controller get model => widget.model;
  MediaSourceCategory get cat => widget.category;
  bool get drive => cat == MediaSourceCategory.drive;
  bool get rules => cat == MediaSourceCategory.rules;
  bool get pairing => widget.managed && (drive || rules);
  late final Object? scope;
  late final bool owner;
  late List<Map>? rows = drive ? widget.initialDrives : widget.initialRules;
  bool get valid =>
      mounted &&
      scope == model.scopeIdentity &&
      owner == model.owner &&
      model.enabled;
  bool busy = false;
  String? message;
  @override
  void initState() {
    super.initState();
    // Capture the opening membership before any further socket notification.
    scope = model.scopeIdentity;
    owner = model.owner;
    if (pairing && rows == null) load();
  }

  Future<Map<String, dynamic>> call(Map<String, dynamic> body) async {
    if (!valid || !widget.manager) {
      return {'success': false, 'code': 'STALE_REQUEST'};
    }
    final r = await model.post('room-drive', body);
    return valid ? r : {'success': false, 'code': 'STALE_REQUEST'};
  }

  Future<void> load() async {
    if (!valid || busy) return;
    widget.onRefreshNeeded?.call();
    setState(() {
      busy = true;
      message = null;
    });
    try {
      if (pairing) {
        final r = await call({'action': drive ? 'list' : 'rules'});
        final data = r[drive ? 'drives' : 'rules'];
        if (r['success'] != true || data is! List) {
          throw const FormatException();
        }
        rows = data.whereType<Map>().toList();
      } else {
        await model.loadProviders();
      }
    } catch (_) {
      message = '无法刷新，请稍后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(String kind, {Map? row, String? action}) async {
    if (!valid) return;
    widget.onRefreshNeeded?.call();
    await Navigator.push(
      context,
      MaterialPageRoute<dynamic>(
        builder: (_) {
          if (pairing && drive) {
            return RoomDriveRoute(
              AppSession.I,
              drive: row?['drive'],
              initialAction: action,
            );
          }
          if (pairing && rules) {
            return ListenableBuilder(
              listenable: model,
              builder: (_, _) => Scaffold(
                appBar: AppBar(
                  title: Text(kind == 'tvbox' ? 'TVBox' : 'Kazumi'),
                ),
                body: !valid
                    ? const Center(child: Text('房间或权限已变化'))
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          RuleSubscriptions(
                            call: call,
                            kind: kind,
                            owner: owner,
                          ),
                        ],
                      ),
              ),
            );
          }
          if (kind == 'bilibili-app') {
            return const SourceV2Page(appProvider: 'bilibili-app');
          }
          return SourceConfigurationScreen(kinds: {kind});
        },
      ),
    );
    if (valid) await load();
  }

  Future<void> add() async {
    final options = pairing
        ? (drive
              ? {'openlist': '夸克网盘 · 扫码绑定'}
              : {'kazumi': 'Kazumi', 'tvbox': 'TVBox'})
        : {
            for (final p in model.providers)
              if (sourceKinds[cat.name]!.contains(p.kind) &&
                  (p.permits('configure') || p.permits('content')))
                p.kind: p.label,
          };
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            if (options.isEmpty) const ListTile(title: Text('本房暂无可添加的平台')),
            for (final e in options.entries)
              ListTile(
                leading: Icon(cat.icon),
                title: Text(e.value),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(ctx, e.key),
              ),
          ],
        ),
      ),
    );
    if (valid && kind != null) await open(kind, action: drive ? 'start' : null);
  }

  Future<void> actions(Map row) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(row['name']),
              subtitle: Text(drive ? '夸克网盘' : row['kind']),
            ),
            for (final e
                in (drive
                        ? {
                            if (row['scanEveryHours'] is int) ...{
                              'scan': '增量扫描',
                              'full': '全量扫描',
                            } else
                              'scan': '重新扫描',
                            'report': '扫描报告',
                            'replace': '重新扫码换绑',
                            'unbind': '解除绑定',
                          }
                        : {
                            'toggle': row['enabled'] == true ? '停用' : '启用',
                            'delete': '移除规则',
                          })
                    .entries)
              ListTile(
                title: Text(e.value),
                onTap: () => Navigator.pop(ctx, e.key),
              ),
          ],
        ),
      ),
    );
    if (!mounted || !valid || action == null || busy) return;
    if (drive) {
      await open('openlist', row: row, action: action);
      return;
    }
    if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('移除规则？'),
          content: Text('移除「${row['name']}」后，本房将无法再使用这条规则。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (!valid || ok != true) return;
    }
    setState(() => busy = true);
    widget.onRefreshNeeded?.call();
    final result = await call({
      'action': action == 'delete' ? 'ruleDelete' : 'ruleToggle',
      'ruleId': row['uid'],
      if (action == 'toggle') 'enabled': row['enabled'] != true,
    });
    if (!valid) return;
    setState(() => busy = false);
    if (result['success'] == true) {
      await load();
    } else {
      setState(() => message = '操作失败，请刷新后重试');
    }
  }

  Widget managedRow(Map row) => Dismissible(
    key: ValueKey(row[drive ? 'drive' : 'uid']),
    direction: DismissDirection.endToStart,
    background: Container(
      color: P.primary,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.all(16),
      child: const Icon(Icons.more_horiz, color: Colors.white),
    ),
    confirmDismiss: (_) async {
      if (!busy) await actions(row);
      return false;
    },
    child: ListTile(
      leading: Icon(cat.icon, color: P.primary),
      title: Text(row['name']),
      subtitle: Text(
        drive
            ? '夸克网盘 · 已绑定'
            : '${row['kind'] == 'kazumi' ? 'Kazumi' : 'TVBox'} · ${row['enabled'] == true ? '已启用' : '已停用'}',
      ),
      onLongPress: busy ? null : () => actions(row),
      onTap: busy
          ? null
          : () => open(
              drive ? 'openlist' : row['kind'],
              row: row,
              action: drive ? 'report' : null,
            ),
      trailing: const Icon(Icons.chevron_right_rounded),
    ),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final items = <Widget>[
        if (pairing)
          for (final row in rows ?? <Map>[]) managedRow(row)
        else
          for (final p in model.providers)
            if (p.configured && sourceKinds[cat.name]!.contains(p.kind))
              ListTile(
                leading: Icon(cat.icon, color: P.primary),
                title: Text(p.label),
                subtitle: Text(p.guidance),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => open(p.kind),
              ),
      ];
      final canAdd =
          valid &&
          widget.manager &&
          (!pairing || rows != null) &&
          !(pairing && drive && items.isNotEmpty);
      return Scaffold(
        appBar: AppBar(
          title: Text(cat.label),
          actions: [
            if (valid)
              IconButton(
                tooltip: '刷新',
                onPressed: busy ? null : load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            if (canAdd)
              IconButton(
                tooltip: '添加${cat.label}',
                onPressed: busy ? null : add,
                icon: const Icon(Icons.add_rounded),
              ),
          ],
        ),
        body: !valid
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    model.enabled
                        ? '房间或权限已变化，请返回片源页'
                        : '当前服务端尚未开放片源能力，请连接房间后重试',
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  if (busy || model.busy) const LinearProgressIndicator(),
                  if (cat == MediaSourceCategory.live) ...[
                    const PersonalLivePlatforms(),
                    const SizedBox(height: 20),
                  ],
                  if (message != null) Text(message!),
                  if (items.isNotEmpty)
                    AppGroupedSection(children: items)
                  else if (!busy && !model.busy && message == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 90),
                      child: Column(
                        children: [
                          SourceCategoryIcon(category: cat),
                          const SizedBox(height: 18),
                          Text('暂无${cat.label}片源', style: T2.title2),
                          const SizedBox(height: 10),
                          if (canAdd)
                            FilledButton.icon(
                              onPressed: add,
                              icon: const Icon(Icons.add),
                              label: Text('添加${cat.label}'),
                            )
                          else
                            Text('请联系房主或管理员配置', style: T2.caption),
                        ],
                      ),
                    ),
                  if (pairing && drive && widget.manager)
                    HiddenWorks(call: call),
                  if (drive &&
                      sourceProbeState(model, 'drive') ==
                          SourceProbeState.ready) ...[
                    TextButton(
                      onPressed: model.busy
                          ? null
                          : () async {
                              if (!valid ||
                                  sourceProbeState(model, 'drive') !=
                                      SourceProbeState.ready) {
                                setState(() {});
                                return;
                              }
                              widget.onRefreshNeeded?.call();
                              await model.probe();
                            },
                      child: const Text('测速'),
                    ),
                    if (model.latencyMs != null)
                      Text(
                        '元数据响应 ${model.latencyMs!.round()} ms · 不代表带宽或首帧',
                        style: T2.caption,
                      ),
                  ],
                  if (model.code.isNotEmpty)
                    Text(sourceV2Message(model.code), style: T2.caption),
                ],
              ),
      );
    },
  );
}

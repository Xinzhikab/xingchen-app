import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../source_overview.dart';
import '../log.dart';
import '../drive_scan.dart';
import '../source_v2.dart';
import '../source_v2_session.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'source_hub.dart';
import 'source_management.dart';
import 'quickwin_routes.dart';

class SourceScreen extends StatefulWidget {
  const SourceScreen({super.key, this.controller, this.preferences});
  final SourceV2Controller? controller;
  final Future<SharedPreferences> Function()? preferences;
  @override
  State<SourceScreen> createState() => _SourceScreenState();
}

class _SourceScreenState extends State<SourceScreen> {
  late final SourceV2Controller model;
  static const initial = ['drive', 'rules', 'live', 'apps'];
  List<String> order = [...initial];
  late String layout;
  Object? scope;
  bool owner = false, enabled = false, storageFailed = false;
  int revision = 0, loadId = 0;
  Timer? timer;
  Future<void> tail = Future.value();
  List<Map>? drives, rules;
  bool get manager => widget.controller == null
      ? canManageCurrentRoom(AppSession.I)
      : model.owner;
  bool get managed => manager && model.drivePairing;
  bool refreshing = false;
  List<int>? previewCounts;
  String get countKey => 'source.counts.v1.$managed.$layout';

  Future<void> restoreCounts(int pending) async {
    final key = countKey;
    try {
      final saved = (await prefs()).getStringList(key);
      if (!mounted || pending != loadId || !refreshing || !model.enabled ||
          key != countKey || saved == null || saved.length != initial.length) return;
      final counts = saved.map(int.parse).toList();
      if (counts.every((n) => n >= 0)) setState(() => previewCounts = counts);
    } catch (_) {
      // A missing optional snapshot never blocks a fresh request.
    }
  }

  Future<void> rememberCounts(String key, List<int> counts) async {
    try {
      final storage = await prefs();
      if (!mounted || key != countKey || !model.enabled || !identical(previewCounts,counts)) return;
      await storage.setStringList(key, counts.map((n) => n.toString()).toList());
    } catch (_) {}
  }

  bool get incomplete => managed && (rules == null || drives == null);
  Future<SharedPreferences> prefs() =>
      (widget.preferences ?? SharedPreferences.getInstance)();
  String get layoutKey {
    final s = AppSession.I;
    final identity = widget.controller == null
        ? [
            s.baseUrl,
            s.me['username'],
            s.roomState['id'] ?? s.roomState['roomId'],
          ]
        : [model.scopeIdentity.toString()];
    return 'source.order.v2.${jsonEncode(identity)}';
  }

  @override
  void initState() {
    super.initState();
    model = widget.controller ?? SessionSourceV2Controller(AppSession.I);
    layout = layoutKey;
    model.addListener(changed);
    changed(first: true);
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void changed({bool first = false}) {
    if (first ||
        scope != model.scopeIdentity ||
        owner != model.owner ||
        enabled != model.enabled) {
      scope = model.scopeIdentity;
      owner = model.owner;
      enabled = model.enabled;
      loadId++;
      refreshing = enabled;
      previewCounts = null;
      drives = null;
      rules = null;
      if (first || layoutKey != layout) {
        layout = layoutKey;
        order = [...initial];
        storageFailed = false;
        restore();
      }
      if (enabled) {
        final pending = loadId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || pending != loadId) return;
          refreshing = false;
          refresh();
        });
      }
    }
    if (!first && mounted) setState(() {});
  }

  Future<void> restore() async {
    final id = ++revision, key = layout;
    try {
      await tail;
      final saved = (await prefs()).getStringList(key);
      if (!mounted || id != revision) return;
      if (saved != null &&
          saved.length == 4 &&
          saved.toSet().containsAll(initial)) {
        setState(() => order = [...saved]);
      }
    } catch (_) {
      if (mounted && id == revision) setState(() => storageFailed = true);
    }
  }

  void move(String from, String to) {
    if (from == to) return;
    final at = order.indexOf(to);
    setState(() {
      order.remove(from);
      order.insert(at, from);
    });
    persist();
  }

  void persist() {
    final id = ++revision, key = layout, snapshot = [...order];
    tail = tail.then((_) async {
      bool ok = false;
      try {
        ok = await (await prefs()).setStringList(key, snapshot);
      } catch (_) {}
      if (mounted && id == revision) setState(() => storageFailed = !ok);
    });
  }

  Future<void> refresh() async {
    if (!mounted || !model.enabled || model.busy || refreshing) return;
    final id = ++loadId;
    Log.event(Diag.sourceRefresh, id: id);
    if (previewCounts == null) unawaited(restoreCounts(id));
    setState(() {
      refreshing = true;
      drives = null;
      rules = null;
    });
    Future<List<Map>?> read(String op, String field) async {
      try {
        final result = await model.post('room-drive', {'action': op});
        return result['success'] == true && result[field] is List
            ? (result[field] as List).whereType<Map>().toList()
            : null;
      } catch (e) {
        Log.event(Diag.sourceError, id: id, op: op, error: e);
        return null;
      }
    }

    try {
      await model.loadProviders();
      if (!mounted || id != loadId || !managed || !model.providersLoaded) return;
      final data = await Future.wait([
        read('list', 'drives'),
        read('rules', 'rules'),
      ]);
      if (mounted && id == loadId && managed) {
        drives = data.first;
        rules = data.last;
      }
    } finally {
      if (mounted && id == loadId) {
        setState(() => refreshing = false);
        if (sourceProvidersFresh(model) && !incomplete && model.code.isEmpty) {
          final counts = initial.map((category) => count(category)!).toList();
          previewCounts = counts;
          unawaited(rememberCounts(countKey, counts));
        } else {
          previewCounts = null;
        }
        Log.event(
          model.providersLoaded && !incomplete ? Diag.sourceReady : Diag.sourceError,
          id: id, code: model.code, drives: drives?.length, rules: rules?.length,
        );
      } else {
        Log.event(Diag.sourceDiscarded, id: id);
      }
    }
  }

  int? count(String id) {
    if (!sourceProvidersFresh(model)) return null;
    if (managed && id == 'drive') return drives?.length;
    if (managed && id == 'rules') return rules?.length;
    return model.providers
        .where((p) => p.configured && sourceKinds[id]!.contains(p.kind))
        .length;
  }

  Future<void> open(String id) async {
    final openedScope = scope;
    var refreshNeeded = false;
    Log.event(Diag.sourceOpen, op: id);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SourceManagement(
          category: MediaSourceCategory.values.byName(id),
          model: model,
          manager: manager,
          managed: managed,
          initialDrives: drives,
          initialRules: rules,
          onRefreshNeeded: () => refreshNeeded = true,
        ),
      ),
    );
    Log.event(Diag.sourceBack, op: id);
    if (mounted && scope == openedScope &&
        (refreshNeeded || !sourceProvidersFresh(model) || incomplete)) {
      await refresh();
    }
  }

  Widget card(String id, double width) {
    final category = MediaSourceCategory.values.byName(id);
    final tint = const {
      'drive': Color(0xff398dff),
      'rules': Color(0xff9861ff),
      'live': Color(0xffff647d),
      'apps': Color(0xff10b9b2),
    }[id]!;
    final number = count(id) ?? (refreshing && model.enabled && model.code.isEmpty
        ? (previewCounts?[initial.indexOf(id)]) : null);
    final label = category.label;
    final face = AppGlassSurface(
      radius: 24,
      padding: EdgeInsets.zero,
      child: Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(15, 14, 12, 13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: tint.withValues(alpha: .23)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tint.withValues(alpha: .32), tint.withValues(alpha: .06)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SourceCategoryIcon(category: category),
                const Spacer(),
                Icon(Icons.chevron_right_rounded, size: 19, color: P.ink3),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 9,
              children: [
                Text(
                  label,
                  key: ValueKey('source-config-$id'),
                  style: t(17, w: FontWeight.w600, color: P.ink),
                ),
                Text(number == null ? '—' : '$number 项', style: T2.caption),
              ],
            ),
          ],
        ),
      ),
    );
    return SizedBox(
      width: width,
      child: DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != id,
        onAcceptWithDetails: (d) => move(d.data, id),
        builder: (_, over, _) => AnimatedScale(
          duration: const Duration(milliseconds: 120),
          scale: over.isEmpty ? 1 : .94,
          child: LongPressDraggable<String>(
            data: id,
            maxSimultaneousDrags: 1,
            feedback: Material(
              type: MaterialType.transparency,
              child: SizedBox(
                width: width,
                child: Opacity(opacity: .92, child: face),
              ),
            ),
            childWhenDragging: Opacity(opacity: .28, child: face),
            child: Semantics(
              button: true,
              hint: '长按拖动可排序',
              customSemanticsActions: {
                CustomSemanticsAction(label: '前移一位'): () =>
                    move(id, order[(order.indexOf(id) + 3) % 4]),
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => open(id),
                child: face,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    model.removeListener(changed);
    if (widget.controller == null) model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns =
          box.maxWidth < 304 || MediaQuery.textScalerOf(context).scale(1) > 1.4
          ? 1
          : 2;
      final width = (box.maxWidth - P.pageH * 2 - 12 * (columns - 1)) / columns;
      return ListView(
        padding: EdgeInsets.fromLTRB(
          P.pageH,
          10,
          P.pageH,
          CapsuleTabBar.floatingBottomSpace(context),
        ),
        children: [
          Row(
            children: [
              Text('片源', style: T2.pageTitle),
              const Spacer(),
              AppGlassButton(
                icon: Icons.refresh_rounded,
                tooltip: '刷新片源状态',
                onTap: !model.enabled || model.busy || refreshing ? null : refresh,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            !model.enabled
                ? '连接当前房间后确认来源与权限'
                : !refreshing && !model.busy && (!sourceProvidersFresh(model) || incomplete)
                ? model.providersLoaded && !sourceProvidersFresh(model)
                    ? '状态已过期，请刷新'
                    : '部分数量暂不可用，请刷新'
                : (AppSession.I.roomState['name'] ?? '本房片源配置').toString(),
            style: T2.caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (managed)
            ListenableBuilder(
              listenable: DriveScan.of(AppSession.I),
              builder: (context, _) {
                final task = DriveScan.of(AppSession.I);
                if (task.message == null) return const SizedBox.shrink();
                return Row(
                  children: [
                    Expanded(child: Text(task.message!)),
                    if (task.running)
                      const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        tooltip: '关闭扫描提示',
                        onPressed: task.clear,
                        icon: const Icon(Icons.close),
                      ),
                  ],
                );
              },
            ),
          if (storageFailed)
            TextButton(onPressed: persist, child: const Text('布局保存或读取失败，点击重试')),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 14,
            children: [for (final id in order) card(id, width)],
          ),
        ],
      );
    },
  );
}

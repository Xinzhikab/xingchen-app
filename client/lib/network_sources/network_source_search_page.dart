import 'dart:async';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../auth_service.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../party_source.dart';
import '../playback.dart' show playParty;
import '../room.dart';
import 'network_source_models.dart';
import 'network_favorite_store.dart';
import 'network_favorite_button.dart';
import 'network_source_diagnostics.dart';
import 'network_source_resolver.dart';
import 'network_source_store.dart';
import 'network_source_widgets.dart';
import 'network_source_verify_page.dart';
import 'network_playback_session.dart';
import 'network_playback_activation.dart';

typedef NetworkPartyPlayer = Future<void> Function(
  AuthService auth,
  Room room,
  PartySource source,
);

class NetworkSourceSearchPage extends StatefulWidget {
  const NetworkSourceSearchPage({
    super.key,
    required this.groupId,
    this.controller,
    this.resolver,
    this.initialKeyword = '',
    this.onlyRuleId,
    this.auth,
    this.room,
    this.openPlayer,
    this.isAccountCurrent,
    this.partyPlayer,
    this.verifyPageBuilder,
  });
  final String groupId;
  final NetworkSourceController? controller;
  final NetworkSourceResolver? resolver;
  final String initialKeyword;
  final String? onlyRuleId;
  final AuthService? auth;
  final Room? room;
  final VoidCallback? openPlayer;
  final bool Function()? isAccountCurrent;
  final NetworkPartyPlayer? partyPlayer;
  final Widget Function(NetworkSourceRule rule, String keyword)?
  verifyPageBuilder;
  @override
  State<NetworkSourceSearchPage> createState() =>
      _NetworkSourceSearchPageState();
}

class _NetworkSourceSearchPageState extends State<NetworkSourceSearchPage> {
  late final store = widget.controller ?? NetworkSourceController.instance;
  late final resolver = widget.resolver ?? NetworkSourceResolver();
  late final session = NetworkGroupSession(
    store,
    widget.groupId,
    isAccountCurrent: () =>
        widget.isAccountCurrent?.call() != false &&
        networkSourceAccountMatches(store, widget.auth, widget.room),
  );
  late final input = TextEditingController(text: widget.initialKeyword);
  late String? onlyRuleId = widget.onlyRuleId;
  RuleCancelToken? cancel;
  int request = 0;
  final states = <String, NetworkRuleSearchState>{};
  List<String> pending = [];
  bool searching = false, searched = false;
  String? verifying;
  bool get current => mounted && session.current;
  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    if (widget.initialKeyword.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current) _search();
      });
    }
  }

  void _changed() {
    if (!mounted) return;
    // Rule removal, disable or update also invalidates in-flight result lists.
    cancel?.cancel();
    request++;
    setState(() {
      searching = false;
      states.clear();
      pending = [];
      searched = false;
    });
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    cancel?.cancel();
    request++;
    input.dispose();
    super.dispose();
  }

  Future<void> _search({String? retryRuleId}) async {
    if (!current) return;
    cancel?.cancel();
    final keyword = input.text.trim();
    final group = store.groupById(widget.groupId)!;
    final token = cancel = RuleCancelToken();
    final run = ++request;
    final rules = group.enabledRules
        .where(
          (r) =>
              (retryRuleId ?? onlyRuleId) == null ||
              r.id == (retryRuleId ?? onlyRuleId),
        )
        .toList();
    setState(() {
      if (retryRuleId == null) {
        states.clear();
        pending = rules.map((r) => r.id).toList();
      } else {
        states.remove(retryRuleId);
      }
      searching = keyword.isNotEmpty && rules.isNotEmpty;
      searched = keyword.isNotEmpty;
    });
    if (!searching) return;
    try {
      await resolver.searchGroup(
        group,
        keyword,
        onlyRuleId: retryRuleId ?? onlyRuleId,
        cancelToken: token,
        onRuleDone: (state) {
          if (!current || request != run || token.isCancelled) return;
          setState(() => states[state.ruleId] = state);
        },
      );
    } finally {
      if (current && request == run) setState(() => searching = false);
    }
  }

  bool _needsVerification(NetworkRuleSearchState? state) =>
      state?.captchaRequired == true ||
      (state?.error != null &&
          networkSourceFailure(state!.error!).message.startsWith('HTTP 403'));

  Future<void> _verify(NetworkSourceRule rule) async {
    if (!current || verifying != null) return;
    final keyword = input.text.trim();
    try {
      buildVerifySearchUri(rule.plugin, keyword);
    } on FormatException {
      networkSourceMessage(context, '该规则未提供有效的公网验证地址');
      return;
    }
    // Verification supersedes pending searches; late callbacks cannot overwrite it.
    cancel?.cancel();
    final run = ++request;
    setState(() {
      searching = false;
      verifying = rule.id;
    });
    try {
      final result = await Navigator.push<NetworkVerifyResult>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              widget.verifyPageBuilder?.call(rule, keyword) ??
              NetworkSourceVerifyPage(plugin: rule.plugin, keyword: keyword),
        ),
      );
      if (!current || !mounted || request != run || result?.verified != true) {
        return;
      }
      final response = result!.harvestedResponse;
      if (response != null && response.data.isNotEmpty) {
        setState(
          () => states[rule.id] = NetworkRuleSearchState(
            ruleId: rule.id,
            ruleName: rule.name,
            hits: [
              for (final item in response.data)
                NetworkSearchHit.fromSearchItem(
                  groupId: widget.groupId,
                  rule: rule,
                  item: item,
                ),
            ],
          ),
        );
      } else {
        await _search(retryRuleId: rule.id);
      }
    } finally {
      if (mounted) setState(() => verifying = null);
    }
  }

  void _openHit(NetworkSearchHit hit) {
    if (!current) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => NetworkSourceEpisodesPage(
          hit: hit,
          controller: store,
          resolver: resolver,
          auth: widget.auth,
          room: widget.room,
          openPlayer: widget.openPlayer,
          partyPlayer: widget.partyPlayer,
          isAccountCurrent: () => current,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = session.current ? store.groupById(widget.groupId) : null;
    final enabled = group?.enabledRules ?? <NetworkSourceRule>[];
    final selected = enabled.any((r) => r.id == onlyRuleId) ? onlyRuleId : null;
    int rank(NetworkSourceRule rule) {
      final state = states[rule.id];
      if (state == null) return 1;
      if (state.hits.isNotEmpty) return 0;
      return state.error != null || state.captchaRequired ? 3 : 2;
    }

    final order = {for (var i = 0; i < enabled.length; i++) enabled[i].id: i};
    final visible = enabled.where((r) => pending.contains(r.id)).toList()
      ..sort((a, b) {
        final result = rank(a).compareTo(rank(b));
        return result != 0 ? result : order[a.id]!.compareTo(order[b.id]!);
      });
    return NetworkSourceScaffold(
      title: '${group?.name ?? '分组'} · 搜片',
      child: group == null
          ? networkSourceUnavailable
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const Key('network-search-keyword'),
                  controller: input,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    labelText: '影片名称',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: '开始搜片',
                      onPressed: _search,
                      icon: const Icon(Icons.arrow_forward),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  key: ValueKey((
                    'network-search-filter',
                    selected,
                    enabled.map((r) => r.id).join(','),
                  )),
                  initialValue: selected ?? '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '搜索范围'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('全部启用源')),
                    for (final rule in enabled)
                      DropdownMenuItem(
                        value: rule.id,
                        child: Text(
                          rule.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    cancel?.cancel();
                    request++;
                    setState(() {
                      onlyRuleId = value == '' ? null : value;
                      searching = false;
                      states.clear();
                      pending = [];
                      searched = false;
                    });
                    if (input.text.trim().isNotEmpty) _search();
                  },
                ),
                const SizedBox(height: 16),
                if (enabled.isEmpty) const NetworkSourceNotice('请返回分组导入并启用规则'),
                if (searching)
                  Row(
                    children: [
                      const LoadingIndicator(size: 32),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '已完成 ${states.length}/${pending.length} 个源',
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          cancel?.cancel();
                          request++;
                          setState(() => searching = false);
                        },
                        child: const Text('停止搜索'),
                      ),
                    ],
                  ),
                if (!searched && enabled.isNotEmpty)
                  const NetworkSourceNotice('输入片名，在房间分组的规则中搜索'),
                for (final rule in visible) ...[
                  const SizedBox(height: 8),
                  NetworkSourcePanel(
                    key: ValueKey('network-rule-${rule.id}'),
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(rule.name),
                          subtitle: Text(_status(states[rule.id])),
                          trailing: searching && !states.containsKey(rule.id)
                              ? const LoadingIndicator(size: 24)
                              : null,
                        ),
                        if (_needsVerification(states[rule.id]))
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: TextButton.icon(
                              key: ValueKey('network-verify-${rule.id}'),
                              onPressed: verifying == null
                                  ? () => _verify(rule)
                                  : null,
                              icon: const Icon(Icons.verified_user_outlined),
                              label: const Text('手动验证'),
                            ),
                          ),
                        for (final hit
                            in states[rule.id]?.hits ?? <NetworkSearchHit>[])
                          ListTile(
                            key: ValueKey((
                              'network-hit',
                              hit.ruleId,
                              hit.detailUrl,
                            )),
                            leading: const Icon(Icons.movie_outlined),
                            title: Text(
                              hit.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(hit.ruleName),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openHit(hit),
                          ),
                      ],
                    ),
                  ),
                ],
                if (searched &&
                    !searching &&
                    states.isNotEmpty &&
                    states.values.every((s) => s.hits.isEmpty))
                  const NetworkSourceNotice('暂未找到影片，可更换关键词或片源重试', empty: true),
              ],
            ),
    );
  }

  String _status(NetworkRuleSearchState? state) => state == null
      ? (searching ? '正在搜索' : '已停止')
      : state.captchaRequired
      ? '该源需要验证码，请换源或稍后重试'
      : state.error != null
      ? networkSourceFailure(state.error!).message
      : '${state.hits.length} 个结果 · ${state.elapsedMs} ms';
}

class NetworkSourceEpisodesPage extends StatefulWidget {
  const NetworkSourceEpisodesPage({
    super.key,
    required this.hit,
    required this.controller,
    required this.resolver,
    this.auth,
    this.room,
    this.openPlayer,
    this.isAccountCurrent,
    this.partyPlayer,
    this.favoriteStore,
  });
  final NetworkFavoriteStore? favoriteStore;
  final NetworkSearchHit hit;
  final NetworkSourceController controller;
  final NetworkSourceResolver resolver;
  final AuthService? auth;
  final Room? room;
  final VoidCallback? openPlayer;
  final bool Function()? isAccountCurrent;
  final NetworkPartyPlayer? partyPlayer;
  @override
  State<NetworkSourceEpisodesPage> createState() =>
      _NetworkSourceEpisodesPageState();
}

class _NetworkSourceEpisodesPageState extends State<NetworkSourceEpisodesPage> {
  late final session = NetworkGroupSession(
    widget.controller,
    widget.hit.groupId,
    isAccountCurrent: () =>
        widget.isAccountCurrent?.call() != false &&
        networkSourceAccountMatches(
          widget.controller,
          widget.auth,
          widget.room,
        ),
  );
  final cancel = RuleCancelToken();
  RuleCancelToken? playCancel;

  void _cancelPlay() {
    playCancel?.cancel();
    playCancel = null;
    if (mounted) setState(() => resolving = null);
  }

  List<Road>? roads;
  String error = '';
  int road = 0;
  int? resolving;
  String resolvingStage = '正在解析视频地址…';
  bool loading = false;
  bool get current =>
      mounted &&
      session.current &&
      (widget.controller.groupById(widget.hit.groupId)?.rules ?? const []).any(
        (r) =>
            r.id == widget.hit.ruleId &&
            r.enabled &&
            r.plugin.toJson().toString() ==
                widget.hit.plugin.toJson().toString(),
      );
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current) _load();
    });
  }

  void _changed() {
    if (!current) {
      cancel.cancel();
      _cancelPlay();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    cancel.cancel();
    playCancel?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!current || loading) return;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final result = await widget.resolver.loadRoads(
        widget.hit.plugin,
        widget.hit.detailUrl,
        cancelToken: cancel,
      );
      if (!current) return;
      setState(() {
        roads = result;
        road = 0;
      });
    } catch (cause) {
      if (current) {
        setState(
          () => error = '线路加载失败 · ${networkSourceFailure(cause).message}',
        );
      }
    } finally {
      if (current) setState(() => loading = false);
    }
  }

  Future<void> _play(int episode) async {
    if (!current || resolving != null) return;
    final auth = widget.auth, snapshot = widget.room;
    final active = auth?.room.value;
    if (auth == null ||
        snapshot == null ||
        active == null ||
        auth.cacheScope(snapshot) == null) {
      setState(() => error = '请先加入房间后发起一起看');
      return;
    }
    if (!auth.canControl(active)) {
      setState(() => error = '无播放控制权限，请联系房主');
      return;
    }
    final token = playCancel = RuleCancelToken();
    final roomScope = auth.cacheScope(snapshot);
    final selection = active.selection;
    final account = auth.accountScope;
    bool roomCurrent() =>
        current &&
        identical(playCancel, token) &&
        !token.isCancelled &&
        auth.accountScope == account &&
        auth.cacheScope(snapshot) == roomScope &&
        !auth.recovering.value &&
        auth.room.value?.id == active.id &&
        auth.room.value?.data['generation'] == active.data['generation'];
    final selectedRoad = roads![road];
    final roadIndex = road;
    final episodeName = episode < selectedRoad.identifier.length
        ? selectedRoad.identifier[episode]
        : '第 ${episode + 1} 集';
    setState(() {
      resolving = episode;
      resolvingStage = '正在解析视频地址…';
      error = '';
    });
    logNetworkSourceStage('开始解析分集', widget.hit.ruleName);
    try {
      final stream = await widget.resolver.resolveStream(
        widget.hit.plugin,
        title: widget.hit.title,
        detailUrl: widget.hit.detailUrl,
        roadIndex: roadIndex,
        roadName: selectedRoad.name,
        episodeIndex: episode,
        episodeName: episodeName,
        episodeUrl: selectedRoad.data[episode],
        cancelToken: token,
      );
      if (!roomCurrent()) return;
      logNetworkSourceStage('解析完成', widget.hit.ruleName);
      final latest = auth.room.value!;
      if (!auth.canControl(latest)) {
        setState(() => error = '播放权限已变化，请联系房主');
        return;
      }
      if (latest.selection != selection) {
        setState(() => error = '房间已切换影片，请重新选择');
        return;
      }
      final target = PartySource.network(
        url: stream.url,
        title: '${stream.title} · ${stream.episodeName}',
        referer: stream.headers.entries
            .where((e) => e.key.toLowerCase() == 'referer')
            .firstOrNull
            ?.value,
      );
      setState(() => resolvingStage = '正在同步房间播放…');
      logNetworkSourceStage('发起房间播放', widget.hit.ruleName);
      await activateNetworkPlayback(
        auth: auth,
        room: latest,
        target: target,
        session: NetworkPlaybackSession(
          scope: roomScope!,
          roomId: active.id,
          roomGeneration: active.data['generation'],
          descriptor: target.descriptor,
          plugin: widget.hit.plugin,
          title: widget.hit.title,
          detailUrl: widget.hit.detailUrl,
          groupId: widget.hit.groupId,
          groupName: widget.controller.groupById(widget.hit.groupId)!.name,
          ruleId: widget.hit.ruleId,
          ruleName: widget.hit.ruleName,
          roads: roads!,
          roadIndex: roadIndex,
          episodeIndex: episode,
        ),
        isCurrent: roomCurrent,
        player: widget.partyPlayer ?? playParty,
      );
      if (!roomCurrent() ||
          auth.room.value?.party?.descriptor != target.descriptor ||
          !auth.canControl(auth.room.value!)) {
        return;
      }
      logNetworkSourceStage('房间确认成功', widget.hit.ruleName);
      logNetworkSourceStage('打开播放页', widget.hit.ruleName);
      widget.openPlayer?.call();
    } on FormatException {
      if (roomCurrent()) {
        logNetworkSourceStage('解析或同步失败 · 地址校验', widget.hit.ruleName);
      }
      if (roomCurrent()) setState(() => error = '播放地址或标题不安全，请更换片源');
    } catch (cause) {
      if (roomCurrent()) {
        logNetworkSourceStage(
          '解析或同步失败 · ${networkSourceFailure(cause).code}',
          widget.hit.ruleName,
        );
        setState(
          () => error = '解析或发起播放失败 · ${networkSourceFailure(cause).message}',
        );
      }
    } finally {
      if (mounted && identical(playCancel, token)) {
        playCancel = null;
        setState(() => resolving = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = roads != null && roads!.isNotEmpty ? roads![road] : null;
    return NetworkSourceScaffold(
      title: widget.hit.title,
      actions: [
        NetworkFavoriteButton(
          store: widget.favoriteStore,
          isCurrent: () => current,
          entry: () => NetworkFavoriteEntry(
            groupId: widget.hit.groupId,
            groupName: widget.controller.groupById(widget.hit.groupId)!.name,
            ruleId: widget.hit.ruleId,
            ruleName: widget.hit.ruleName,
            ruleType: widget.hit.plugin.type,
            title: widget.hit.title,
            detailUrl: widget.hit.detailUrl,
            savedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      ],
      child: !current
          ? networkSourceUnavailable
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.hit.ruleName,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (loading)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: LoadingIndicator()),
                  ),
                if (error.isNotEmpty) NetworkSourceNotice(error, error: true),
                if (!loading && roads == null)
                  TextButton(onPressed: _load, child: const Text('重试加载线路')),
                if (roads?.isEmpty == true)
                  const NetworkSourceNotice('该影片暂无可用线路', empty: true),
                if (selected != null) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: road,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '播放线路'),
                    items: [
                      for (final (i, item) in roads!.indexed)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            item.name.isEmpty ? '线路 ${i + 1}' : item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: resolving != null
                        ? null
                        : (value) {
                            if (value != null) setState(() => road = value);
                          },
                  ),
                  const SizedBox(height: 16),
                  const Text('选择一集 · 同房一起看'),
                  const SizedBox(height: 16),
                  if (selected.data.isEmpty)
                    const NetworkSourceNotice('该线路暂无分集', empty: true),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = (constraints.maxWidth / 128)
                          .floor()
                          .clamp(2, 6);
                      final width =
                          (constraints.maxWidth - (columns - 1) * 8) / columns;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < selected.data.length; i++)
                            SizedBox(
                              width: width,
                              child: OutlinedButton(
                                key: ValueKey('network-episode-$road-$i'),
                                onPressed: resolving != null
                                    ? null
                                    : () => _play(i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    i < selected.identifier.length
                                        ? selected.identifier[i]
                                        : '第 ${i + 1} 集',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
                if (resolving != null)
                  Padding(
                    padding: EdgeInsets.all(16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const LoadingIndicator(size: 32),
                        const SizedBox(width: 8),
                        Flexible(child: Text(resolvingStage)),
                        TextButton(
                          onPressed: _cancelPlay,
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

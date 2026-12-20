import 'package:flutter/material.dart';

import '../session.dart';
import '../source_v2.dart';
import '../source_v2_session.dart';
import '../theme.dart';
import 'source_provider_panel.dart';
import 'kazumi_plus.dart';
import 'quickwin_routes.dart';

/// 可注入合成控制器；默认仅调用06的当前会话授权HTTP。
class SourceV2Page extends StatefulWidget {
  const SourceV2Page({
    super.key,
    this.configuration = false,
    this.configurationKinds,
    this.catalog = false,
    this.liveOnly = false,
    this.appProvider,
    this.controller,
  });
  final bool configuration;
  final Set<String>? configurationKinds;
  final bool catalog;
  final bool liveOnly;
  final String? appProvider;
  final SourceV2Controller? controller;
  @override
  State<SourceV2Page> createState() => _SourceV2PageState();
}

class _SourceV2PageState extends State<SourceV2Page> {
  late final SourceV2Controller model;
  final List<String> _parents = [];
  String? _directory;
  String _query = '';
  Object? _lastScope;

  @override
  void initState() {
    super.initState();
    model = widget.controller ?? SessionSourceV2Controller(AppSession.I);
    _lastScope = model.scopeIdentity;
    model.addListener(_changed);
    if (widget.controller == null && model.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) model.loadProviders();
      });
    }
  }

  void _changed() {
    final changedRoom = _lastScope != model.scopeIdentity;
    if (_lastScope != model.scopeIdentity ||
        !model.enabled ||
        const {
          'STALE_SOURCE',
          'STALE_REQUEST',
          'FORBIDDEN',
          'NOT_FOUND',
        }.contains(model.code)) {
      _query = "";
      _parents.clear();
      _directory = null;
    }
    _lastScope = model.scopeIdentity;
    if (changedRoom && widget.controller == null && model.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) model.loadProviders();
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    model.removeListener(_changed);
    if (widget.controller == null) model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.configuration
            ? '片源配置与探测'
            : widget.catalog
            ? '规则与统一搜索'
            : widget.liveOnly
            ? '房间直播'
            : widget.appProvider != null
            ? 'App同步内容'
            : '网盘片库',
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(P.pageH),
      children: [
        if (!model.enabled)
          Text('当前服务端尚未开放片源能力。配置、目录、元数据探测和统一搜索将在接入后开放。', style: T2.caption)
        else ...[
          if (widget.appProvider == 'bilibili-app')
            Text('视频链接只提取 BV 号和分 P。投票通过后，各自使用官方客户端打开。', style: T2.caption)
          else if (!widget.liveOnly && !widget.catalog)
            Text('网盘由服务端按房间限定，手机不连接网盘服务。', style: T2.caption),
          const SizedBox(height: 16),
          if ((widget.catalog ||
                  widget.configuration &&
                      widget.configurationKinds?.contains('kazumi') == true) &&
              widget.controller == null &&
              canManageCurrentRoom(AppSession.I) &&
              AppSession.I.roomState['capabilities']?['kazumiPlus'] == true)
            KazumiPlusPanel(
              key: ValueKey(model.scopeIdentity),
              call: (args) =>
                  AppSession.I.sourceV2Post('kazumi-plus', body: args),
            ),
          if (widget.configuration) ...[
            SourceProviderPanel(
              model: model,
              configuration: true,
              kinds: widget.configurationKinds,
            ),
            if (model.latencyMs != null)
              Text(
                '元数据往返 ${model.latencyMs!.toStringAsFixed(0)} ms；不代表带宽或首帧。',
                style: T2.caption,
              ),
          ] else ...[
            if (!widget.catalog &&
                !widget.liveOnly &&
                widget.appProvider == null)
              SourceProviderPanel(model: model, kinds: const {'openlist'}),
            if (widget.appProvider != null || widget.liveOnly)
              SourceProviderPanel(
                model: model,
                kinds: widget.liveOnly
                    ? const {'iptv', 'bilibili-live', 'douyin-live'}
                    : {widget.appProvider!},
              ),
            if (widget.catalog) ...[
              SourceProviderPanel(
                model: model,
                kinds: const {'kazumi', 'tvbox'},
              ),
              OutlinedButton(
                onPressed: model.busy ? null : model.list,
                child: const Text('已发现资源'),
              ),
            ] else if (widget.liveOnly || widget.appProvider != null) ...[
              OutlinedButton(
                onPressed: model.busy ? null : model.list,
                child: Text(widget.liveOnly ? '刷新房间直播' : '刷新房间同步内容'),
              ),
            ] else ...[
              TextField(
                key: ValueKey(model.scopeIdentity),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '筛选当前列表',
                ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (model.allowsProviderAction('openlist', 'browse') &&
                      !widget.catalog)
                    OutlinedButton(
                      onPressed: model.busy
                          ? null
                          : () {
                              _parents.clear();
                              _directory = null;
                              model.browse();
                            },
                      child: const Text('浏览房间挂载'),
                    ),
                  OutlinedButton(
                    onPressed: model.busy ? null : model.list,
                    child: const Text('已发现资源'),
                  ),
                  if (model.owner && _parents.isNotEmpty)
                    OutlinedButton(
                      onPressed: model.busy
                          ? null
                          : () {
                              final parent = _parents.removeLast();
                              _directory = parent.isEmpty ? null : parent;
                              model.browse(entryId: _directory);
                            },
                      child: const Text('上级目录'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            if (!model.busy && _resources.isEmpty && model.code.isEmpty)
              Text(
                widget.liveOnly
                    ? '暂无已发现的房间直播，请刷新。'
                    : widget.appProvider != null
                    ? '暂无房间同步内容，请房主在片源配置中开通授权来源。'
                    : _query.isNotEmpty
                    ? '没有匹配的文件'
                    : '暂无已读取内容，请浏览或搜索。',
                style: T2.caption,
              ),
            for (final resource in _resources)
              ListTile(
                title: Text(resource.title),
                subtitle: Text(
                  resource.directory
                      ? '目录'
                      : model.canPropose
                      ? '由房间投票决定换片'
                      : '选片能力尚未就绪',
                ),
                trailing:
                    !resource.directory &&
                        (model.canPropose ||
                            resource.provider == 'openlist' &&
                                model.allowsProviderAction(
                                  'openlist',
                                  'import',
                                ))
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (resource.provider == 'openlist' &&
                              model.allowsProviderAction('openlist', 'import'))
                            TextButton(
                              onPressed: model.busy
                                  ? null
                                  : () => model.importResource(resource),
                              child: const Text('导入'),
                            ),
                          if (model.canPropose)
                            TextButton(
                              onPressed: model.busy
                                  ? null
                                  : () => model.proposeResource(resource),
                              child: const Text('一起看'),
                            ),
                        ],
                      )
                    : null,
                leading: Icon(
                  resource.directory
                      ? Icons.folder_outlined
                      : resource.isLive
                      ? Icons.live_tv_outlined
                      : Icons.movie_outlined,
                ),
                onTap:
                    !model.allowsProviderAction('openlist', 'browse') ||
                        !resource.directory ||
                        model.busy ||
                        widget.catalog
                    ? null
                    : () {
                        _parents.add(_directory ?? '');
                        _directory = resource.id;
                        model.browse(entryId: resource.id);
                      },
              ),
            if (model.allowsProviderAction('openlist', 'browse') &&
                !widget.catalog &&
                !widget.liveOnly &&
                widget.appProvider == null &&
                model.total > model.page * 30)
              OutlinedButton(
                onPressed: model.busy
                    ? null
                    : () => model.browse(
                        entryId: _directory,
                        page: model.page + 1,
                      ),
                child: const Text('下一页'),
              ),
          ],
        ],
        if (model.busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (model.code.isNotEmpty)
          Text(sourceV2Message(model.code), style: T2.caption),
        if (model.status.isNotEmpty) Text(model.status, style: T2.caption),
      ],
    ),
  );

  Iterable<SourceResource> get _resources => widget.liveOnly
      ? model.entries.where((entry) => entry.isLive && !entry.directory)
      : widget.appProvider != null
      ? model.entries.where(
          (entry) =>
              entry.syncOnly &&
              !entry.directory &&
              entry.provider == widget.appProvider,
        )
      : widget.catalog
      ? model.entries
      : model.entries.where(
          (e) =>
              (e.provider == 'openlist' || e.provider == 'local-smoke') &&
              (_query.isEmpty || e.title.toLowerCase().contains(_query)),
        );
}

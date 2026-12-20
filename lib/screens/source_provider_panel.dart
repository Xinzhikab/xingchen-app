import 'package:flutter/material.dart';

import '../source_provider.dart';
import '../bilibili_source.dart';
import '../source_v2.dart';

class SourceProviderPanel extends StatefulWidget {
  const SourceProviderPanel({
    super.key,
    required this.model,
    this.configuration = false,
    this.kinds,
  });
  final SourceV2Controller model;
  final bool configuration;
  final Set<String>? kinds;
  @override
  State<SourceProviderPanel> createState() => _SourceProviderPanelState();
}

class _SourceProviderPanelState extends State<SourceProviderPanel> {
  final inputs = <String, TextEditingController>{};
  final query = TextEditingController();
  final contentId = TextEditingController();
  String? selectedId, contentError;
  Object? scope;
  List<SourceProvider>? lastProviders;
  SourceV2Controller get model => widget.model;
  @override
  void initState() {
    super.initState();
    scope = model.scopeIdentity;
    lastProviders = model.providers;
    model.addListener(_changed);
  }

  void _clear() {
    for (final input in inputs.values) {
      input.clear();
    }
    query.clear();
    contentId.clear();
    contentError = null;
  }

  void _changed() {
    if (scope != model.scopeIdentity ||
        !identical(lastProviders, model.providers) ||
        !model.owner ||
        !model.enabled) {
      _clear();
      selectedId = null;
    }
    scope = model.scopeIdentity;
    lastProviders = model.providers;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    model.removeListener(_changed);
    for (final input in inputs.values) {
      input.dispose();
    }
    query.dispose();
    contentId.dispose();
    super.dispose();
  }

  void _register(SourceProvider provider) {
    String id = contentId.text.trim();
    if (provider.kind == 'bilibili-app') {
      final video = BilibiliSource.fromInput(id);
      if (video == null) {
        setState(() => contentError = '请输入 BV 号或哔哩哔哩视频完整链接，分 P 用 ?p=2 指定');
        return;
      }
      id = video.contentId;
      contentId.clear();
    }
    setState(() => contentError = null);
    model.createContent(provider, id);
  }

  Future<void> _configure(SourceProvider provider) async {
    final values = <String, String>{
      for (final field in provider.credentialFields)
        if (inputs[field]?.text.isNotEmpty == true) field: inputs[field]!.text,
    };
    _clear();
    try {
      await model.configureProvider(provider, values);
    } finally {
      values.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = model.providers
        .where((p) => widget.kinds == null || widget.kinds!.contains(p.kind))
        .toList();
    final selected =
        options.length == 1 && options.single.kind == 'bilibili-app'
        ? options.single
        : options.where((p) => p.id == selectedId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton(
          onPressed: model.busy ? null : model.loadProviders,
          child: const Text('刷新授权来源'),
        ),
        if (options.isEmpty) const Text('尚无可选来源。请刷新；若仍为空，请管理员登记授权来源并分配本房挂载。'),
        if (options.isNotEmpty)
          DropdownButton<String>(
            isExpanded: true,
            value: selected?.id,
            hint: const Text('选择服务端授权来源'),
            items: [
              for (final p in options)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(
                    '${p.label} · ${p.id}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: model.busy
                ? null
                : (id) => setState(() {
                    _clear();
                    selectedId = id;
                  }),
          ),
        if (selected != null) ...[
          Text(
            '${selected.guidance} · ${selected.configured ? '本房已配置' : '本房未配置'}',
          ),
          if (!model.owner) const Text('来源配置、检索和登记由房主操作；你可查看房间已发现资源。'),
          if (widget.configuration &&
              model.acceptsProvider(selected, 'configure')) ...[
            for (final field in selected.credentialFields)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: TextField(
                  controller: inputs.putIfAbsent(
                    field,
                    TextEditingController.new,
                  ),
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  decoration: InputDecoration(labelText: '$field（本房授权，只写即清）'),
                ),
              ),
            const Text('只提交本人为本房取得的授权；不要填写全站管理密钥。'),
            FilledButton(
              onPressed: model.busy ? null : () => _configure(selected),
              child: const Text('提交授权配置'),
            ),
          ],
          if (!widget.configuration &&
              model.acceptsProvider(selected, 'catalog')) ...[
            if (selected.features['search'] == true)
              TextField(
                controller: query,
                decoration: const InputDecoration(labelText: '搜索内容'),
              ),
            FilledButton(
              onPressed: model.busy
                  ? null
                  : () => model.providerCatalog(
                      selected,
                      query: selected.features['search'] == true
                          ? query.text
                          : '',
                    ),
              child: const Text('检索授权来源'),
            ),
          ],
          if (!widget.configuration &&
              model.acceptsProvider(selected, 'content') &&
              selected.features['contentSync'] == true) ...[
            TextField(
              controller: contentId,
              decoration: InputDecoration(
                labelText: selected.kind == 'bilibili-app'
                    ? '哔哩哔哩视频链接或 BV 号'
                    : '公共内容ID',
                errorText: contentError,
                errorMaxLines: 3,
              ),
            ),
            const Text('仅登记内容标识，不证明内容可播；投票通过后由官方App独立验证授权。'),
            FilledButton(
              onPressed: model.busy ? null : () => _register(selected),
              child: const Text('登记同步内容'),
            ),
          ],
          if (widget.configuration && model.acceptsProvider(selected, 'probe'))
            OutlinedButton(
              onPressed: model.busy ? null : model.probe,
              child: const Text('探测 OpenList 元数据往返'),
            ),
        ],
      ],
    );
  }
}

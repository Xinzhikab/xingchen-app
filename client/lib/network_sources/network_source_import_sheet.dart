import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../kazumi/bean/widget/loading_indicator.dart';
import '../kazumi/modules/plugin/plugin_http_module.dart';
import '../kazumi/plugins/plugins.dart';
import '../ui/liquid_glass/controls.dart';
import 'network_source_importer.dart';
import 'network_source_diagnostics.dart';
import 'network_source_store.dart';
import 'network_source_widgets.dart';

enum NetworkSourceImportMode { paste, file, repository }

typedef NetworkRuleFilePicker = Future<List<PlatformFile>?> Function();

Future<void> showNetworkSourceImportSheet(
  BuildContext context, {
  required String groupId,
  NetworkSourceController? controller,
  NetworkSourceImporter? importer,
  NetworkSourceImportMode initialMode = NetworkSourceImportMode.paste,
  bool Function()? isAccountCurrent,
  Listenable? permissionChanges,
}) => showGlassSheet<void>(
  context: context,
  builder: (_) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .82,
    child: NetworkSourceImportSheet(
      groupId: groupId,
      controller: controller,
      importer: importer,
      initialMode: initialMode,
      isAccountCurrent: isAccountCurrent,
      permissionChanges: permissionChanges,
    ),
  ),
);

class NetworkSourceImportSheet extends StatefulWidget {
  const NetworkSourceImportSheet({
    super.key,
    required this.groupId,
    this.controller,
    this.importer,
    this.initialMode = NetworkSourceImportMode.paste,
    this.isAccountCurrent,
    this.filePicker,
    this.permissionChanges,
  });
  final String groupId;
  final Listenable? permissionChanges;
  final NetworkSourceController? controller;
  final NetworkSourceImporter? importer;
  final NetworkSourceImportMode initialMode;
  final bool Function()? isAccountCurrent;
  final NetworkRuleFilePicker? filePicker;
  @override
  State<NetworkSourceImportSheet> createState() =>
      _NetworkSourceImportSheetState();
}

class _NetworkSourceImportSheetState extends State<NetworkSourceImportSheet> {
  late final store = widget.controller ?? NetworkSourceController.instance;
  late final importer = widget.importer ?? NetworkSourceImporter();
  late final session = NetworkGroupSession(
    store,
    widget.groupId,
    isAccountCurrent: widget.isAccountCurrent,
  );
  late NetworkSourceImportMode mode = widget.initialMode;
  final text = TextEditingController(),
      repository = TextEditingController(),
      filter = TextEditingController();
  NetworkRuleParseResult? preview;
  List<PluginHTTPItem>? catalog;
  final selected = <String>{};
  final _scroll = ScrollController();
  String message = '';
  bool busy = false;
  bool messageError = false;
  String _activeMethod = 'paste';
  bool get current => mounted && session.current && store.canManage;

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    widget.permissionChanges?.addListener(_changed);
    if (mode == NetworkSourceImportMode.file) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current) _files();
      });
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    widget.permissionChanges?.removeListener(_changed);
    text.dispose();
    repository.dispose();
    filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(String method, Future<void> Function() work) async {
    if (busy || !current) return;
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _activeMethod = method;
    logNetworkImportStage(method, 'start');
    setState(() {
      busy = true;
      messageError = false;
      if (method != 'commit') preview = null;
      message = '';
    });
    try {
      await work();
    } catch (error) {
      logNetworkImportFailure(_activeMethod, 'failed', error);
      if (current) {
        setState(() {
          messageError = true;
          message = networkSourceErrorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _commit(NetworkRuleParseResult result, String origin) async {
    if (!current) return;
    _recordParseResult(result, _activeMethod);
    if (result.plugins.isEmpty) {
      setState(() {
        preview = null;
        messageError = true;
        message = [...result.errors, ...result.warnings].join('\n');
        if (message.isEmpty) message = '没有可导入的有效规则';
      });
      return;
    }
    _activeMethod = 'commit';
    logNetworkImportStage('commit', 'write');
    final counts = await store.importRulesAsync(
      widget.groupId,
      result.plugins,
      origin: origin,
    );
    if (!current) return;
    logNetworkImportStage('commit', 'complete');
    setState(() {
      preview = null;
      messageError = result.errors.isNotEmpty;
      message =
          '新增 ${counts.added} · 更新 ${counts.updated} · 跳过 ${counts.skipped}'
          '${result.warnings.isEmpty ? '' : '\n${result.warnings.join('\n')}'}'
          '${result.errors.isEmpty ? '' : '\n${result.errors.join('\n')}'}';
    });
  }

  Future<void> _paste() => _run('paste', () async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!current) return;
    text.text = data?.text ?? '';
    setState(() {
      preview = null;
      message = text.text.isEmpty ? '剪贴板没有文本' : '';
    });
  });

  Future<void> _files() => _run('file', () async {
    final picker = widget.filePicker;
    final files = picker != null
        ? await picker()
        : (await FilePicker.platform.pickFiles(
            type: FileType.any,
            allowMultiple: true,
            withData: false,
            withReadStream: true,
          ))?.files;
    if (!current || files == null) return;
    final plugins = <Plugin>[], warnings = <String>[], errors = <String>[];
    for (final file in files) {
      if (!current) return;
      if (!file.name.toLowerCase().endsWith('.json')) {
        errors.add('${file.name}：请选择 .json 文件');
        continue;
      }
      if (file.size > NetworkSourceImporter.maxDownloadBytes) {
        errors.add('${file.name}：超过 5 MiB 大小上限');
        continue;
      }
      try {
        final Uint8List data;
        if (file.bytes != null) {
          data = file.bytes!;
        } else {
          final stream =
              file.readStream ??
              (file.path == null ? null : File(file.path!).openRead());
          if (stream == null) throw const FormatException();
          final builder = BytesBuilder(copy: false);
          await for (final chunk in stream) {
            if (!current) return;
            if (builder.length + chunk.length >
                NetworkSourceImporter.maxDownloadBytes) {
              throw const FormatException();
            }
            builder.add(chunk);
          }
          data = builder.takeBytes();
        }
        if (!current) return;
        final parsed = importer.parseRulesBytes(data);
        plugins.addAll(parsed.plugins);
        warnings.addAll(parsed.warnings.map((s) => '${file.name}：$s'));
        errors.addAll(parsed.errors.map((s) => '${file.name}：$s'));
      } catch (_) {
        errors.add('${file.name}：文件无法读取或超过 5 MiB');
      }
    }
    await _commit(
      NetworkRuleParseResult(
        plugins: plugins,
        warnings: warnings,
        errors: errors,
      ),
      '本地文件',
    );
  });

  Future<void> _catalog() => _run('catalog', () async {
    final result = await importer.fetchRepositoryCatalog(
      repository.text.trim(),
    );
    if (!current) return;
    logNetworkImportStage('catalog', 'complete');
    setState(() {
      if (result.isEmpty) {
        message = '规则仓库目录为空，没有可导入的规则';
        messageError = true;
        logNetworkImportFailure('catalog', 'parse', const FormatException());
      }
      catalog = result;
      selected.clear();
    });
  });

  Future<void> _download(List<String> names) => _run('repo_download', () async {
    // Keep this operation tied to the repository that produced the catalog.
    final result = await importer.downloadFromRepository(
      _catalogRepository,
      names,
    );
    if (!current) return;
    await _commit(
      result,
      _catalogRepository.isEmpty ? 'Kazumi 官方规则仓库' : _catalogRepository,
    );
    selected.clear();
  });
  String _catalogRepository = '';

  Future<void> _url() => _run('url', () async {
    final url = repository.text.trim();
    final result = await importer.importFromUrl(url);
    if (!current) return;
    _recordParseResult(result, 'url');
    setState(() {
      preview = result;
      message = '';
    });
    _previewOrigin = url;
  });
  String _previewOrigin = '剪贴板';

  void _recordParseResult(NetworkRuleParseResult result, String method) {
    logNetworkImportStage(method, 'parse');
    if (result.errors.isNotEmpty ||
        result.warnings.isNotEmpty ||
        result.plugins.isEmpty) {
      if (result.failures.isEmpty) {
        logNetworkImportFailure(method, 'parse', const FormatException());
      } else {
        for (final error in result.failures.take(10)) {
          logNetworkImportFailure(method, 'download', error);
        }
      }
    }
  }

  Widget _preview() {
    final result = preview;
    if (result == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NetworkSourceNotice('解析到 ${result.plugins.length} 条规则'),
        if (result.plugins.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: FilledButton(
              onPressed: busy
                  ? null
                  : () => _run('commit', () => _commit(result, _previewOrigin)),
              child: const Text('确认导入'),
            ),
          ),
        for (final plugin in result.plugins.take(10))
          Text('• ${plugin.name} · ${plugin.version}'),
        if (result.plugins.length > 10)
          Text('另有 ${result.plugins.length - 10} 条规则，确认后一起导入'),
        for (final warning in result.warnings) NetworkSourceNotice(warning),
        for (final error in result.errors)
          NetworkSourceNotice(error, error: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!session.current || !store.canManage) {
      return const Center(child: Text('需房主或管理员权限，或分组已失效'));
    }
    final existing = store
        .groupById(widget.groupId)!
        .rules
        .map((r) => pluginNameKey(r.name))
        .toSet();
    final visible = catalog
        ?.where(
          (item) => item.name.toLowerCase().contains(
            filter.text.trim().toLowerCase(),
          ),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '导入规则',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: '关闭导入',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in [
                    (NetworkSourceImportMode.paste, '粘贴规则'),
                    (NetworkSourceImportMode.file, '本地文件'),
                    (NetworkSourceImportMode.repository, '仓库 / 链接'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: mode == value,
                      onSelected: busy
                          ? null
                          : (_) => setState(() {
                              mode = value;
                              preview = null;
                              message = '';
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (mode == NetworkSourceImportMode.paste) ...[
                TextField(
                  key: const Key('network-rule-text'),
                  controller: text,
                  minLines: 5,
                  maxLines: 10,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'JSON / Base64',
                    hintText: '粘贴 Kazumi 规则或 kazumi:// 分享内容',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {
                    preview = null;
                    message = '';
                  }),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: busy ? null : _paste,
                      icon: const Icon(Icons.content_paste),
                      label: const Text('从剪贴板粘贴'),
                    ),
                    FilledButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              preview = importer.parseRulesText(text.text);
                              _recordParseResult(preview!, 'paste');
                              _previewOrigin = '剪贴板';
                              message = '';
                            }),
                      child: const Text('解析预览'),
                    ),
                  ],
                ),
              ],
              if (mode == NetworkSourceImportMode.file) ...[
                const Text('支持选择多个 .json 文件，每个文件不超过 5 MiB。'),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: busy ? null : _files,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('选择 .json 文件'),
                ),
              ],
              if (mode == NetworkSourceImportMode.repository) ...[
                TextField(
                  key: const Key('network-repository-url'),
                  controller: repository,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '规则仓库 / 规则 URL',
                    hintText: '留空使用官方 Kazumi 规则仓库',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {
                    catalog = null;
                    selected.clear();
                    preview = null;
                    message = '';
                  }),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: busy
                          ? null
                          : () {
                              _catalogRepository = repository.text.trim();
                              _catalog();
                            },
                      child: const Text('拉取规则目录'),
                    ),
                    OutlinedButton(
                      onPressed: busy || repository.text.trim().isEmpty
                          ? null
                          : _url,
                      child: const Text('直链导入'),
                    ),
                  ],
                ),
              ],
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: LoadingIndicator()),
                ),
              if (message.isNotEmpty)
                NetworkSourceNotice(message, error: messageError),
              _preview(),
              if (mode == NetworkSourceImportMode.repository) ...[
                if (catalog != null) ...[
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('network-catalog-filter'),
                    controller: filter,
                    decoration: const InputDecoration(
                      labelText: '筛选规则',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(
                                () => selected.addAll(
                                  visible!.map((e) => e.name),
                                ),
                              ),
                        child: const Text('全选筛选结果'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => setState(selected.clear),
                        child: const Text('清空选择'),
                      ),
                      FilledButton(
                        onPressed: busy || selected.isEmpty
                            ? null
                            : () => _download(selected.toList()),
                        child: Text('导入已选（${selected.length}）'),
                      ),
                    ],
                  ),
                  if (visible!.isEmpty)
                    const NetworkSourceNotice('没有匹配的规则', empty: true),
                  for (final item in visible)
                    Row(
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(item.name),
                            title: Text(
                              item.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${item.version} · ${existing.contains(pluginNameKey(item.name)) ? '已在分组' : '未导入'}',
                            ),
                            onChanged: busy
                                ? null
                                : (value) => setState(() {
                                    value == true
                                        ? selected.add(item.name)
                                        : selected.remove(item.name);
                                  }),
                          ),
                        ),
                        IconButton(
                          tooltip: '导入 ${item.name}',
                          onPressed: busy ? null : () => _download([item.name]),
                          icon: const Icon(Icons.download),
                        ),
                      ],
                    ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

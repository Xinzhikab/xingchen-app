import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../library_upload.dart';

const repository = 'AzlmZ-del/Kazumi-Plus-Rules';
const indexUrl =
    'https://raw.githubusercontent.com/$repository/main/index.json';
String ruleAddress(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException();
  }
  if (uri.host == 'github.com' &&
      (uri.path == '/$repository' || uri.path == '/$repository/')) {
    return indexUrl;
  }
  if (uri.host != 'raw.githubusercontent.com' ||
      !uri.path.startsWith('/$repository/main/')) {
    throw const FormatException();
  }
  final tail = uri.pathSegments.last;
  if (uri.pathSegments.length != 4 ||
      tail.contains('/') ||
      tail.contains('\\') ||
      tail.isNotEmpty && !tail.endsWith('.json')) {
    throw const FormatException();
  }
  return tail.isEmpty ? indexUrl : uri.toString();
}

List<Entry> readRules(dynamic value, {bool local = false}) {
  final tv = value is Map && value['sites'] is List;
  final list = tv
      ? value['sites']
      : value is List
      ? value
      : [value];
  if (list is! List || list.length > 256) throw const FormatException();
  return [
    for (final v in list)
      if (v is Map && v['name'] is String && v['name'].length <= 80)
        {
          'name': v['name'],
          'kind': tv ? 'tvbox' : 'kazumi',
          'version': (v['version'] ?? '1').toString(),
          'repo': local ? 'local' : repository,
        },
  ];
}

class RuleSubscriptions extends StatefulWidget {
  const RuleSubscriptions({
    super.key,
    required this.call,
    this.owner = false,
    this.tmdbCall,
    this.kind,
  });
  final bool owner;
  final String? kind;
  final LibraryCall call;
  final LibraryCall? tmdbCall;
  @override
  State<RuleSubscriptions> createState() => _Rules();
}

class _Rules extends State<RuleSubscriptions> {
  final link = TextEditingController(text: 'https://github.com/$repository');
  List<Entry> saved = [], choices = [];
  String? message;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    run(refresh);
    if (widget.kind == 'tvbox') link.clear();
  }

  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await task();
    } catch (_) {
      message = '读取或保存失败，请检查规则格式、权限及网络。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    final r = await widget.call({'action': 'rules'});
    if (r['success'] != true) throw const FormatException();
    saved = List<Entry>.from(r['rules'])
        .where((e) => widget.kind == null || e['kind'] == widget.kind)
        .toList();
  }

  Future<void> mutate(Entry args) async {
    final r = await widget.call(args);
    if (!mounted) return;
    if (r['success'] != true) throw const FormatException();
    await refresh();
  }

  Widget? offeredUpdate(Entry rule) {
    final state = rule['update'];
    if (state is! Map) return null;
    if (state['failed'] == true) return const Text('未能检查版本，请稍后刷新');
    final next = state['latest'];
    if (next is! String ||
        state['versions'] is! List ||
        !(state['versions'] as List).contains(next)) {
      return null;
    }
    final same = next == rule['version'];
    if (same && state['requiresConfirmation'] != true) return null;
    return TextButton(
      onPressed: busy
          ? null
          : () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(same ? '重新确认此规则？' : '更新到 $next？'),
                  content: Text(
                    '「${rule['name']}」当前版本 ${rule['version']}。确认后将使用服务器登记的版本，旧的网络搜索结果会失效。',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认'),
                    ),
                  ],
                ),
              );
              if (!mounted || ok != true) return;
              await run(
                () => mutate({
                  'action': 'ruleSave',
                  'ruleId': rule['uid'],
                  'expectedVersion': rule['version'],
                  'rule': {
                    for (final key in ['kind', 'repo', 'name']) key: rule[key],
                    'version': next,
                  },
                }),
              );
            },
      child: Text(same ? '重新确认版本' : '更新至 $next'),
    );
  }

  Future<void> check(String url) async {
    final address = ruleAddress(url);
    final dio = Dio(
      BaseOptions(
        followRedirects: false,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final response = await dio.get<ResponseBody>(
        address,
        options: Options(responseType: ResponseType.stream),
      );
      final bytes = <int>[];
      await for (final part in response.data!.stream) {
        if (bytes.length + part.length > 1048576) throw const FormatException();
        bytes.addAll(part);
      }
      choices = readRules(jsonDecode(utf8.decode(bytes)));
    } finally {
      dio.close(force: true);
    }
  }

  Future<void> localFile() async {
    final file = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (file == null || !mounted) return;
    final bytes = file.files.single.bytes;
    if (bytes == null || bytes.length > 1048576) throw const FormatException();
    choices = readRules(jsonDecode(utf8.decode(bytes)), local: true);
  }

  @override
  Widget build(BuildContext context) {
    final byName = {for (final r in saved) (r['kind'], r['name']): r};
    final count = saved.length;
    return ExpansionTile(
      initiallyExpanded: widget.kind != null,
      title: const Text('房间规则订阅'),
      subtitle: Text('已登记 $count 条'),
      children: [
        Text(
          widget.kind == 'tvbox'
              ? '从本地 JSON 登记 TVBox 站点，手动检查版本。'
              : '支持 Kazumi Plus 仓库和本地 JSON。仅手动更新，搜索结果不入库。',
        ),
        if (widget.kind != 'tvbox')
          TextField(
            controller: link,
            decoration: const InputDecoration(labelText: '仓库或规则链接'),
          ),
        Wrap(
          children: [
            if (widget.kind != 'tvbox')
              TextButton(
                onPressed: busy ? null : () => run(() => check(link.text)),
                child: const Text('检查仓库'),
              ),
            TextButton(
              onPressed: busy ? null : () => run(localFile),
              child: const Text('本地文件'),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (message != null) Text(message!),
        for (final r in saved) ...[
          ListTile(
            title: Text(r['name']),
            subtitle: Text(
              r['enabled']
                  ? '版本 ${r["version"]} · 已启用'
                  : '版本 ${r["version"]} · 已停用',
            ),
            leading: Switch(
              value: r['enabled'],
              onChanged: busy
                  ? null
                  : (v) => run(
                      () => mutate({
                        'action': 'ruleToggle',
                        'ruleId': r['uid'],
                        'enabled': v,
                      }),
                    ),
            ),
            trailing: IconButton(
              tooltip: '移除规则',
              icon: const Icon(Icons.delete_outline),
              onPressed: busy
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: Text('移除「${r['name']}」？'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c),
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('移除'),
                            ),
                          ],
                        ),
                      );
                      if (mounted && ok == true) {
                        await run(
                          () => mutate({
                            'action': 'ruleDelete',
                            'ruleId': r['uid'],
                          }),
                        );
                      }
                    },
            ),
          ),
          if (offeredUpdate(r) case final Widget button) button,
        ],
        for (final r in choices.where(
          (v) => widget.kind == null || v['kind'] == widget.kind,
        ))
          Builder(
            builder: (context) {
              final old = byName[(r['kind'], r['name'])];
              if (old != null &&
                  (old['version'] == r['version'] ||
                      old['repo'] != r['repo'])) {
                return const SizedBox.shrink();
              }
              return ListTile(
                title: Text(r['name']),
                subtitle: Text(r['version']),
                trailing: TextButton(
                  onPressed: busy
                      ? null
                      : () => run(
                          () => mutate({
                            'action': 'ruleSave',
                            'rule': r,
                            if (old != null) 'ruleId': old['uid'],
                            if (old != null) 'expectedVersion': old['version'],
                          }),
                        ),
                  child: Text(old == null ? '登记' : '确认更新'),
                ),
              );
            },
          ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../library_upload.dart';
import 'tmdb_key.dart';

class RuleImport extends StatefulWidget {
  const RuleImport({
    super.key,
    required this.call,
    required this.rule,
    required this.owner,
    this.tmdbCall,
    required this.valid,
  });
  final LibraryCall call;
  final LibraryCall? tmdbCall;
  final Entry rule;
  final bool owner;
  final bool Function() valid;
  @override
  State<RuleImport> createState() => _RuleImportState();
}

class _RuleImportState extends State<RuleImport> {
  final query = TextEditingController(),
      title = TextEditingController(),
      keyField = TextEditingController(),
      season = TextEditingController(text: '1'),
      episode = TextEditingController(text: '1'),
      offset = TextEditingController(text: '0');
  List<Entry> results = [], matches = [];
  Entry? candidate, work;
  bool busy = false, tv = true;
  String message = '';
  bool get active => mounted && widget.valid();
  @override
  void dispose() {
    for (final c in [query, title, keyField, season, episode, offset]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<Entry> request(String action, Entry data) async {
    if (!active) throw StateError('STALE_REQUEST');
    final result = await widget.call({
      'action': action,
      'ruleId': widget.rule['uid'],
      ...data,
    });
    if (!active) throw StateError('STALE_REQUEST');
    if (result['success'] != true) throw StateError(result['code'] ?? 'FAIL');
    return result;
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy || !active) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await task();
    } catch (e) {
      message = switch (e) {
        StateError(message: 'SOURCE_NOT_CONFIGURED') =>
          '本房未配置该规则的授权播放接口。仅登记清单无法入库。',
        StateError(message: 'STALE_REQUEST') => '房间、权限或候选已变化，请返回重新查找。',
        StateError(message: 'DUPLICATE_NAME') => '此资源已关联到其他作品或集数。',
        _ => '操作失败，请核对权限、网络和输入后重试。',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> search() async {
    if (query.text.trim().isEmpty) {
      message = '请填写作品名';
      return;
    }
    results = [];
    candidate = null;
    work = null;
    matches = [];
    final r = await request('ruleSearch', {'query': query.text.trim()});
    results = List<Entry>.from(r['items']);
    if (results.isEmpty) message = '没有匹配资源';
  }

  Future<void> metadata() async {
    final q = title.text.trim();
    if (q.isEmpty) {
      message = '请输入作品名或编号';
      return;
    }
    work = null;
    matches = [];
    final type = tv ? 'tv' : 'movie';
    final id = RegExp(r'^[1-9]\d{0,14}$').hasMatch(q) ? q : null;
    final r = await request('workSearch', {'query': q, 'name': type});
    matches = List<Entry>.from(r['items']);
    if (widget.owner && active) {
      List<Entry> values;
      try {
        if (keyField.text.trim().isNotEmpty) throw TmdbFailure.unsaved;
        values = await lookupTmdb(widget.tmdbCall, type, id: id, query: q);
      } on TmdbFailure catch (failure) {
        if (matches.isEmpty || failure != TmdbFailure.requiredKey) {
          message = failure.message;
        }
        return;
      }
      if (!active) return;
      final ids = matches.map((m) => m['external']).toSet();
      matches.addAll(values.where((m) => ids.add(m['external'])));
    }
    if (matches.isEmpty) message = '未找到资料，请核对名称、类型或请房主补充资料。';
  }

  Future<void> confirm() async {
    final s = int.tryParse(season.text),
        e = int.tryParse(episode.text),
        d = int.tryParse(offset.text);
    if (tv &&
        (s == null ||
            s < 0 ||
            s > 99 ||
            e == null ||
            e < 1 ||
            e > 9999 ||
            d == null ||
            e + d < 1 ||
            e + d > 9999)) {
      message = '季号为 0–99，来源集数和校正后集数为 1–9999';
      return;
    }
    await request('ruleAttach', {
      'candidate': candidate!['id'],
      'metadata': work,
      if (tv) ...{'season': s, 'episode': e, 'offset': d},
    });
    if (mounted && active) Navigator.pop(context, true);
  }

  Widget field(TextEditingController c, String label, {bool secret = false}) =>
      TextField(
        controller: c,
        enabled: !busy,
        obscureText: secret,
        enableSuggestions: !secret,
        autocorrect: false,
        decoration: InputDecoration(labelText: label),
      );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('添加作品 · ${widget.rule["name"]}')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('点击查找后，搜索词会发送给本房配置的规则服务。'),
          field(query, '作品名'),
          FilledButton(
            onPressed: busy ? null : () => run(search),
            child: const Text('查找片源'),
          ),
          if (candidate == null)
            for (final r in results)
              ListTile(
                title: Text(r['title']),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy
                    ? null
                    : () => setState(() {
                        candidate = r;
                        title.text = r['title'];
                        message = '';
                      }),
              ),
          if (candidate != null) ...[
            ListTile(
              title: Text(candidate!['title']),
              subtitle: const Text('已选片源'),
              trailing: TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        candidate = null;
                        work = null;
                        matches = [];
                        message = '';
                      }),
                child: const Text('重选'),
              ),
            ),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('剧集 / 动漫')),
                ButtonSegment(value: false, label: Text('电影')),
              ],
              selected: {tv},
              onSelectionChanged: busy
                  ? null
                  : (v) => setState(() {
                      tv = v.first;
                      matches = [];
                      work = null;
                      message = '';
                    }),
            ),
            field(title, '资料名称或 TMDB 编号'),
            if (widget.owner)
              TmdbKeyField(
                key: const ValueKey('rule-tmdb-key'),
                controller: keyField,
                call: widget.tmdbCall,
                busy: busy,
                valid: () => active,
              ),
            OutlinedButton(
              onPressed: busy ? null : () => run(metadata),
              child: const Text('查询作品资料'),
            ),
            for (final m in matches)
              ListTile(
                title: Text(m['title']),
                subtitle: Text('${m["external"]}  ${m["year"] ?? ""}'),
                selected: m == work,
                trailing: m == work ? const Icon(Icons.check) : null,
                onTap: busy
                    ? null
                    : () => setState(() {
                        work = m;
                      }),
              ),
            if (work != null) ...[
              if (tv) ...[
                field(season, '目标季号（特别篇填 0）'),
                field(episode, '来源集数'),
                field(offset, '集数偏移（可为负数）'),
              ],
              FilledButton(
                onPressed: busy ? null : () => run(confirm),
                child: const Text('确认入库'),
              ),
            ],
          ],
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty) Text(message),
        ],
      ),
    ),
  );
}

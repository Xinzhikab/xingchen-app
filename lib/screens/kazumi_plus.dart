import 'package:flutter/material.dart';

class KazumiPlusPanel extends StatefulWidget {
  const KazumiPlusPanel({super.key, required this.call});
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  @override
  State<KazumiPlusPanel> createState() => _KazumiPlusPanelState();
}

class _KazumiPlusPanelState extends State<KazumiPlusPanel> {
  final input = TextEditingController();
  List<Map> items = [];
  List<String>? episodes;
  String? selected, error;
  bool loading = false, searched = false;
  int shown = 30;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> load([Map? series]) async {
    if (loading || (series == null && input.text.trim().isEmpty)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      error = null;
      episodes = null;
      shown = 30;
      selected = null;
      if (series == null) {
        items = [];
        searched = false;
      }
    });
    try {
      final r = await widget.call(
        series == null
            ? {'query': input.text.trim()}
            : {'series': series['id']},
      );
      if (!mounted) return;
      if (r['success'] != true) {
        error = r['code'] == 'STALE_REQUEST'
            ? '搜索结果已过期，请重新搜索'
            : '暂时无法读取番剧，请稍后再试';
      } else if (series == null) {
        items = List<Map>.from(r['items'] as List);
        searched = true;
      } else {
        episodes = List<String>.from(r['episodes'] as List);
        selected = series['title'] as String;
      }
    } catch (_) {
      if (mounted) error = '暂时无法读取番剧，请稍后再试';
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Kazumi Plus · 青空次元',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text('可查番名和分集，暂不提供播放。搜索词会发送给青空次元。'),
          TextField(
            controller: input,
            enabled: !loading,
            maxLength: 64,
            onSubmitted: (_) => load(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: '搜索番剧',
              suffixIcon: IconButton(
                tooltip: '搜索番剧',
                onPressed: loading ? null : () => load(),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Text(error!),
          if (searched && items.isEmpty) const Text('没有匹配的番剧'),
          if (episodes == null)
            for (final item in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(item['title'] as String),
                subtitle: item['year'] == ''
                    ? null
                    : Text(item['year'] as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: loading ? null : () => load(item),
              )
          else ...[
            TextButton(
              onPressed: () => setState(() {
                episodes = null;
              }),
              child: const Text('返回搜索结果'),
            ),
            Text(selected!),
            if (episodes!.isEmpty) const Text('暂无分集'),
            Wrap(
              spacing: 8,
              children: [
                for (final label in episodes!.take(shown))
                  Chip(label: Text(label)),
              ],
            ),
            if (episodes!.length > shown)
              TextButton(
                onPressed: () => setState(() {
                  shown += 30;
                }),
                child: const Text('显示更多分集'),
              ),
          ],
        ],
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library_upload.dart';

const workTypes = {
  'M': '电影',
  'MC': '电影合集',
  'TV': '单季剧',
  'TVS': '多季剧',
  'A': '单季动漫',
  'AS': '多季动漫',
  'V': '综艺',
  'D': '纪录片',
};

List<String> libraryNames(
  String type,
  String input,
  String title, {
  int season = 1,
  int first = 1,
  int last = 1,
  String tag = '',
}) {
  if (!workTypes.containsKey(type)) throw const FormatException('请选择作品类型');
  var id = input.trim();
  final link = Uri.tryParse(id);
  if (link != null &&
      link.scheme == 'https' &&
      link.userInfo.isEmpty &&
      const {'www.themoviedb.org', 'themoviedb.org'}.contains(link.host)) {
    final path = RegExp(
      r'^/(movie|collection|tv)/([1-9]\d{0,14})(?:-[^/]*)?/?$',
    ).firstMatch(link.path);
    final expected = type == 'MC'
        ? 'collection'
        : type == 'M'
        ? 'movie'
        : 'tv';
    if (path == null || path[1] != expected) {
      throw const FormatException('链接和作品类型不匹配');
    }
    id = path[2]!;
  }
  if (!RegExp(r'^[1-9]\d{0,14}$').hasMatch(id)) {
    throw const FormatException('请填 TMDB 正整数编号或作品链接');
  }
  title = title.trim();
  tag = tag.trim();
  if (RegExp(r'[\\/%\x00-\x1f<>:"|?*]').hasMatch(title + tag) ||
      tag.contains('[') ||
      tag.contains(']') ||
      tag.length > 64 ||
      title.length > 180) {
    throw const FormatException('请检查名称、标签长度或特殊字符');
  }
  final folder = '[$type][$id]${title.isEmpty ? '' : ' $title'}';
  if (type == 'MC' || type == 'M') return [folder];
  if (season < 0 ||
      season > 99 ||
      (!{'TVS', 'AS'}.contains(type) && season > 1) ||
      first < 1 ||
      last < first ||
      last > 9999 ||
      last - first >= 500) {
    throw const FormatException('检查季号和集数范围，每批最多 500 集');
  }
  final prefix = 'S${season.toString().padLeft(2, '0')}';
  return [
    folder,
    if ({'TVS', 'AS'}.contains(type)) prefix,
    for (var n = first; n <= last; n++)
      '${prefix}E${n.toString().padLeft(2, '0')}${tag.isEmpty ? '' : '[$tag]'}',
  ];
}

String checkLibraryPath(String path) {
  final parts = path.replaceAll('\\', '/').split('/');
  if (parts.first == '星辰影库') parts.removeAt(0);
  if (parts.isEmpty || parts.last.isEmpty) return '请填写包含扩展名的视频文件路径';
  Entry parent = {'kind': 'category'};
  for (var i = 0; i < parts.length; i++) {
    final next = parseLibraryEntry(parent, parts[i], i < parts.length - 1);
    if (next == null) {
      final hint = switch (parent['kind']) {
        'category' => '分类用 [分类] 名称，作品用 [类型][编号] 名称',
        'MC' => '合集内电影使用 [M][电影编号] 名称',
        'M' => '电影目录下直接放视频文件，如 电影.mp4',
        'TVS' || 'AS' when parent['season'] == null => '多季作品需季目录，如 S02',
        _ => '请核对季号、集号和扩展名，如 S${parent["season"] ?? "01"}E01.mkv',
      };
      return '第 ${i + 1} 层「${parts[i]}」无法识别。$hint';
    }
    parent = next;
  }
  return '格式通过 · ${workTypes[parent["kind"]]} · 编号 ${parent["id"]}${parent["episode"] == null ? "" : " · 第 ${parent['season']} 季第 ${parent['episode']} 集"}';
}

class LibraryNamingPage extends StatefulWidget {
  const LibraryNamingPage({super.key, this.tmdbCall, this.valid});
  final LibraryCall? tmdbCall;
  final bool Function()? valid;
  @override
  State<LibraryNamingPage> createState() => _NamingState();
}

class _NamingState extends State<LibraryNamingPage> {
  String type = 'TVS',
      id = '',
      title = '',
      tag = '',
      season = '1',
      first = '1',
      last = '1';
  List<Entry> matches = [];
  bool searching = false;
  String? pathResult;
  int revision = 0;
  Future<void> search() async {
    if (searching) return;
    final kind = type == 'M'
        ? 'movie'
        : type == 'MC'
        ? 'collection'
        : 'tv';
    final previous = type;
    final query = title.trim();
    setState(() {
      searching = true;
      error = null;
      matches = [];
    });
    List<Entry> results;
    try {
      if (widget.valid?.call() == false) throw TmdbFailure.stale;
      results = await lookupTmdb(widget.tmdbCall, kind, query: query);
    } on TmdbFailure catch (failure) {
      if (mounted) {
        setState(() {
          searching = false;
          error = failure.message;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      searching = false;
      if (widget.valid?.call() == false ||
          previous != type ||
          title.trim() != query) {
        return;
      }
      matches = results;
      if (results.isEmpty) error = '没有匹配结果，请检查作品名称、网络或 TMDB 凭据';
    });
  }

  List<String> output = [];
  String? error;
  Future<void> copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已复制')));
    }
  }

  Widget input(String label, String value, ValueChanged<String> change) =>
      TextFormField(
        key: ValueKey((label, revision)),
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        onChanged: (v) => setState(() {
          change(v);
          matches = [];
          output = [];
          error = null;
        }),
      );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('命名助手')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Text('只生成名称，不改网盘文件。复制后请保留原视频扩展名。'),
        ExpansionTile(
          title: const Text('校验已有视频路径'),
          maintainState: true,
          children: [
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: '星辰影库下的相对路径',
                hintText: '[TVS][1399]/S02/S02E09.mkv',
                helperText: '仅在本机检查格式，不上传路径',
              ),
              onChanged: (value) => setState(
                () =>
                    pathResult = value.isEmpty ? null : checkLibraryPath(value),
              ),
            ),
            if (pathResult != null) Text(pathResult!),
          ],
        ),
        DropdownButtonFormField<String>(
          initialValue: type,
          items: [
            for (final e in workTypes.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text('[${e.key}] ${e.value}'),
              ),
          ],
          onChanged: (v) => setState(() {
            type = v!;
            matches = [];
            output = [];
            error = null;
          }),
        ),
        input('TMDB 编号或作品链接', id, (v) => id = v),
        input('作品名称（可选）', title, (v) => title = v),
        if (widget.tmdbCall != null)
          TextButton(
            onPressed: searching || title.trim().isEmpty ? null : search,
            child: Text(searching ? '正在查询' : '按名称搜索 TMDB'),
          ),
        for (final row in matches)
          ListTile(
            title: Text(row['title']),
            subtitle: Text('${row["external"]} · ${row["year"]}'),
            onTap: () => setState(() {
              title = row['title'];
              id = row['external'].split(':').last;
              revision++;
              matches = [];
              output = [];
            }),
          ),
        if (type != 'M' && type != 'MC') ...[
          Row(
            children: [
              Expanded(child: input('季', season, (v) => season = v)),
              Expanded(child: input('起始集', first, (v) => first = v)),
              Expanded(child: input('结束集', last, (v) => last = v)),
            ],
          ),
          input('版本标签（可选，如国语）', tag, (v) => tag = v),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => setState(() {
            try {
              output = libraryNames(
                type,
                id,
                title,
                season: int.tryParse(season) ?? -1,
                first: int.tryParse(first) ?? -1,
                last: int.tryParse(last) ?? -1,
                tag: tag,
              );
              error = null;
            } on FormatException catch (e) {
              error = e.message;
              output = [];
            }
          }),
          child: const Text('校验并生成'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (output.isNotEmpty)
          TextButton(
            onPressed: () => copy(output.join('\n')),
            child: const Text('全部复制'),
          ),
        for (final line in output)
          ListTile(
            title: Text(line),
            trailing: const Icon(Icons.copy),
            onTap: () => copy(line),
          ),
        const ExpansionTile(
          title: Text('命名规范和示例'),
          children: [
            Text(
              '根目录固定为星辰影库。分类可嵌套，每层用 [分类] 名称。其他无效目录会跳过。\n'
              '电影可直接命名为 [M][157336] 星际穿越.mp4。合集 [MC][1241] 下每部电影使用自己的电影编号。\n'
              '单季剧和动漫直接放 S01E01.mkv，多季作品按 S01、S02 分目录。特别篇用 S00E01。版本标签示例为 S02E09[国语][4K].mkv。\n'
              '校验只检查格式，作品资料以缓存或手机查询结果为准。',
            ),
          ],
        ),
      ],
    ),
  );
}

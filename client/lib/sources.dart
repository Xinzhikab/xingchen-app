import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';

List<Map> _files(Room? room) {
  final files = room?.data['files'];
  return files is List ? files.whereType<Map>().toList() : [];
}

String _name(Map file) =>
    (file['title'] ?? file['originalName'] ?? file['name'] ?? '未命名').toString();
Future<void> _sheet(BuildContext context, String title, List<Widget> rows) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 14),
            ...rows,
          ],
        ),
      ),
    );
void showLive(BuildContext context, Room? room, {required bool preview}) {
  final live = _files(room).where((f) => f['isLive'] == true);
  _sheet(context, '直播', [
    if (preview && room == null)
      const ListTile(
        leading: Icon(Icons.live_tv),
        title: Text('IPTV 示例频道'),
        subtitle: Text('本机预览 · 暂不支持播放'),
      )
    else if (live.isEmpty)
      Text(room == null ? '加入房间后可查看直播频道' : '当前房间暂未开放直播频道'),
    for (final f in live)
      ListTile(
        leading: const Icon(Icons.live_tv),
        title: Text(_name(f)),
        subtitle: const Text('频道预览 · 暂不支持播放'),
      ),
  ]);
}

// Isolated fixture. No IDs, paths or mutations from this drive go to a room.
class PreviewDrive {
  bool bound = true;
  bool? kazumi = true;
  bool? iptv;
  bool get live => iptv == true;
  final imported = <String>{};
  final selected = <String>{};
  String path = '';
  final matches = <String, String>{};
  static const samples = {
    '电影/长安三万里.2023.mp4': '长安三万里 · 2023',
    '电影/星际穿越.2014.mkv': '星际穿越 · 2014',
    '电视剧/庆余年 第二季/第01集.mp4': '庆余年 · 第 2 季 第 1 集',
    '电视剧/庆余年 第二季/第02集.mp4': '庆余年 · 第 2 季 第 2 集',
    '电视剧/繁花 第01集.mp4': '繁花 · 第 1 集',
    '动漫/葬送的芙莉莲 - 08.mkv': '葬送的芙莉莲 · 第 8 集',
    '流浪地球2.2023.4K.mkv': '流浪地球2 · 2023',
    '英雄.mp4': '',
  };
  String title(String f) => matches[f] ?? samples[f]!;
  List<String> get files =>
      samples.keys.where((f) => f.startsWith(path)).toList();
  List<String> get entries => files
      .map((f) {
        final end = f.indexOf('/', path.length);
        return end < 0 ? f : f.substring(0, end + 1);
      })
      .toSet()
      .toList();
  void toggle(List<String> group) {
    if (group.every(selected.contains)) {
      selected.removeAll(group);
    } else {
      selected.addAll(group);
    }
  }
}

class SourceTab extends StatefulWidget {
  const SourceTab({
    super.key,
    required this.library,
    required this.preview,
    required this.room,
    required this.openLibrary,
  });
  final bool library;
  final PreviewDrive preview;
  final Room? room;
  final VoidCallback openLibrary;
  @override
  State<SourceTab> createState() => _SourceTabState();
}

class _SourceTabState extends State<SourceTab> {
  PreviewDrive get drive => widget.preview;
  bool review = false, busy = false;
  String query = '', error = '';
  List<Map> results = [];
  Timer? debounce;
  int request = 0;
  final auth = AuthService.instance;
  bool get demo => widget.room == null;
  bool get network => demo ? drive.kazumi == true : auth.canSearchAnime;
  bool browsing = false;
  static const blue = Color(0xff3163ce);
  static const muted = Color(0xff526783);
  static const examples = [
    {'title': '葬送的芙莉莲', 'year': '2023'},
    {'title': '夏目友人帐', 'year': '2008'},
  ];
  @override
  void dispose() {
    debounce?.cancel();
    request++;
    super.dispose();
  }

  void search(String value) {
    final seq = ++request;
    debounce?.cancel();
    setState(() {
      query = value.trim();
      results = [];
      error = '';
      busy = query.isNotEmpty && network;
    });
    if (!busy) return;
    debounce = Timer(const Duration(milliseconds: 450), () async {
      try {
        final list = demo
            ? examples.where((e) => e['title']!.contains(query)).toList()
            : (await auth.anime(query: query))['items'] as List;
        if (mounted && request == seq) {
          setState(() {
            results = list.whereType<Map>().toList();
            busy = false;
          });
        }
      } catch (_) {
        if (mounted && seq == request) {
          setState(() {
            busy = false;
            error = '查询失败，点此重试';
          });
        }
      }
    });
  }

  Future<void> episodes(Map item) async {
    final seq = ++request;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final list = demo
          ? ['第 01 集', '第 02 集', '第 03 集']
          : (await auth.anime(series: item['id'].toString()))['episodes']
                as List;
      if (!mounted || seq != request) return;
      _sheet(context, _name(item), [
        Text(demo ? '分集示例 · 暂不支持播放' : '分集目录 · 暂不支持播放'),
        if (list.isEmpty) const Text('没有可用分集'),
        for (final e in list) ListTile(title: Text(e.toString())),
      ]);
    } catch (_) {
      if (mounted && seq == request) error = '分集查询失败，点此重新搜索';
    } finally {
      if (mounted && seq == request) setState(() => busy = false);
    }
  }

  Widget label(String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      t,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
    ),
  );
  Widget box(List<Widget> rows) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(21),
    clipBehavior: Clip.antiAlias,
    child: Column(children: rows),
  );
  Widget action(String t, VoidCallback? onTap) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: blue,
      minimumSize: const Size(0, 48),
    ),
    onPressed: onTap,
    child: Text(t),
  );
  Widget get cloud => Container(
    width: 50,
    height: 50,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xff83caff), blue],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(17),
    ),
    child: const Icon(Icons.cloud_rounded, color: Colors.white, size: 31),
  );
  Future<void> bind() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('体验绑定夸克网盘'),
        content: const Text('本机示例仅用于体验选片和匹配流程，不访问真实网盘，不向房间共享文件。关闭应用进程后清空。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('模拟绑定'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) {
      setState(() {
        drive.bound = true;
        browsing = true;
      });
    }
  }

  void back() {
    setState(() {
      if (review) {
        review = false;
      } else if (drive.path.isNotEmpty) {
        final p = drive.path;
        drive.path = p.substring(0, p.lastIndexOf('/', p.length - 2) + 1);
      } else {
        browsing = false;
      }
    });
  }

  Widget row(String entry) {
    final folder = entry.endsWith('/');
    final group = drive.files
        .where((f) => folder ? f.startsWith(entry) : f == entry)
        .toList();
    final n = group.where(drive.selected.contains).length;
    void toggle() => setState(() => drive.toggle(group));
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 6),
      leading: Icon(
        folder ? Icons.folder_rounded : Icons.smart_display_rounded,
        size: 34,
        color: folder ? const Color(0xffffbf49) : blue,
      ),
      title: Text(
        entry.substring(drive.path.length, entry.length - (folder ? 1 : 0)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        folder
            ? '${group.length} 个视频'
            : drive.imported.contains(entry)
            ? '已导入'
            : entry.split('.').last.toUpperCase(),
        style: const TextStyle(fontSize: 12, color: muted),
      ),
      onTap: folder ? () => setState(() => drive.path = entry) : toggle,
      trailing: Checkbox(
        shape: const CircleBorder(),
        tristate: true,
        value: n == 0
            ? false
            : n == group.length
            ? true
            : null,
        onChanged: (_) => toggle(),
      ),
    );
  }

  void resolve(String file) {
    _sheet(context, '确认匹配 · $file', [
      for (final t in ['英雄 · 2002 · 电影', '英雄 · 2019 · 电影'])
        ListTile(
          title: Text(t),
          onTap: () {
            Navigator.pop(context);
            setState(() => drive.matches[file] = t);
          },
        ),
      TextButton(
        onPressed: () {
          Navigator.pop(context);
          setState(() {
            drive.selected.remove(file);
            if (drive.selected.isEmpty) review = false;
          });
        },
        child: const Text('跳过这个文件'),
      ),
    ]);
  }

  Widget picker() {
    final d = drive;
    final missing = d.selected.any((f) => d.title(f).isEmpty);
    final count = d.selected.length;
    return Column(
      children: [
        if (!review)
          box([
            ListTile(
              leading: cloud,
              title: const Text(
                '夸克网盘',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text('星辰影库 · 示例'),
              trailing: TextButton(
                onPressed: () => setState(() {
                  d.path = '';
                  d.selected.clear();
                  d.bound = false;
                  browsing = false;
                }),
                child: const Text('断开示例'),
              ),
            ),
          ]),
        Row(
          children: [
            if (review || d.path.isNotEmpty)
              IconButton(
                onPressed: back,
                icon: const Icon(Icons.arrow_back_ios_new, size: 18),
              ),
            Expanded(
              child: Text(
                review
                    ? '确认匹配'
                    : d.path.isEmpty
                    ? '全部文件'
                    : d.path,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (!review)
              TextButton(
                onPressed: () => setState(() => d.toggle(d.files)),
                child: Text(d.files.every(d.selected.contains) ? '取消全选' : '全选'),
              ),
          ],
        ),
        Expanded(
          child: ListView(
            key: ValueKey((review, d.path)),
            children: [
              box([
                if (review)
                  for (final file in d.selected)
                    ListTile(
                      title: Text(
                        d.title(file).isEmpty ? '请选择正确的影片' : d.title(file),
                      ),
                      subtitle: Text(file),
                      trailing: file == '英雄.mp4'
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: '移除',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                d.selected.remove(file);
                                if (d.selected.isEmpty) review = false;
                              }),
                            ),
                      onTap: file == '英雄.mp4' ? () => resolve(file) : null,
                    )
                else
                  for (final entry in d.entries) row(entry),
              ]),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '示例文件和匹配结果仅保存在本次体验中',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 36, top: 6),
          child: Row(
            children: [
              Expanded(child: Text('已选 $count 个文件')),
              action(
                !review
                    ? '匹配影片信息'
                    : missing
                    ? '确认「英雄」'
                    : '导入示例片库',
                count == 0
                    ? null
                    : () {
                        if (!review) {
                          setState(() => review = true);
                          return;
                        }
                        if (missing) {
                          resolve('英雄.mp4');
                          return;
                        }
                        d.imported.addAll(d.selected);
                        d.selected.clear();
                        d.path = '';
                        widget.openLibrary();
                      },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget library() {
    bool contains(String s) => s.toLowerCase().contains(query.toLowerCase());
    final local = _files(widget.room)
        .where((f) => f['isLive'] != true && contains(_name(f)))
        .toList();
    final added = drive.imported
        .where((f) => contains(drive.title(f)) || contains(f))
        .toList();
    return Column(
      children: [
        TextField(
          onChanged: search,
          maxLength: 64,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            counterText: '',
            prefixIcon: const Icon(Icons.search),
            hintText: network ? '搜索片库和网络片源' : '搜索片库',
          ),
        ),
        Expanded(
          child: ListView(
            key: ValueKey(query),
            children: [
              if (!demo) ...[
                label('房间片库'),
                if (local.isEmpty)
                  const Text('没有匹配的房间影片')
                else
                  ...local.map(
                    (f) => ListTile(
                      leading: const Icon(Icons.movie_outlined),
                      title: Text(_name(f)),
                    ),
                  ),
              ],
              if (network && query.isNotEmpty) ...[
                label(demo ? '网络 · Kazumi 示例' : '网络 · Kazumi'),
                if (busy)
                  const LinearProgressIndicator()
                else if (error.isNotEmpty)
                  TextButton(onPressed: () => search(query), child: Text(error))
                else if (results.isEmpty)
                  const Text('未找到相关番剧')
                else
                  box([
                    for (final item in results)
                      ListTile(
                        title: Text(_name(item)),
                        subtitle: Text(item['year']?.toString() ?? ''),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => episodes(item),
                      ),
                  ]),
              ],
              if (demo || added.isNotEmpty) ...[
                label('本机示例片库'),
                if (added.isEmpty)
                  Text(query.isEmpty ? '从「片源」导入示例影片，或搜索「葬送的芙莉莲」。' : '暂无匹配影片')
                else
                  box([
                    for (final file in added)
                      ListTile(
                        leading: const Icon(Icons.movie_outlined, color: blue),
                        title: Text(drive.title(file)),
                        subtitle: Text(file),
                      ),
                  ]),
              ],
              const SizedBox(height: 40),
            ],
          ),
        ),
      ],
    );
  }

  Widget badge(IconData icon, Color color) => Container(
    width: 48,
    height: 48,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .11),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Icon(icon, color: color, size: 26),
  );

  Widget sourceRow(
    Widget icon,
    String name,
    String caption,
    String status,
    VoidCallback open,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    leading: icon,
    title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(caption, style: const TextStyle(fontSize: 12, color: muted)),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          status,
          style: TextStyle(
            fontSize: 12,
            color: status == '已停用' ? muted : const Color(0xff087762),
          ),
        ),
        const Icon(Icons.chevron_right, color: muted, size: 20),
      ],
    ),
    onTap: open,
  );

  void addSource() {
    Widget choice(
      Widget icon,
      String title,
      String subtitle,
      VoidCallback open,
    ) => ListTile(
      leading: icon,
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        Navigator.pop(context);
        open();
      },
    );
    _sheet(context, '添加片源', [
      choice(
        cloud,
        '网盘',
        drive.bound ? '夸克网盘 · 打开文件夹' : '夸克网盘 · 模拟绑定',
        () => drive.bound ? setState(() => browsing = true) : bind(),
      ),
      choice(
        badge(Icons.travel_explore, const Color(0xff7250c4)),
        '网络',
        'Kazumi · 片库搜索',
        () => manage(false),
      ),
      choice(
        badge(Icons.live_tv, const Color(0xffcb4565)),
        '直播',
        'IPTV · 房间直播',
        () => manage(true),
      ),
      const SizedBox(height: 36),
    ]);
  }

  void manage(bool live) {
    final enabled = live ? drive.iptv : drive.kazumi;
    final name = live ? 'IPTV' : 'Kazumi';
    void save(bool? value) {
      Navigator.pop(context);
      setState(() {
        if (live) {
          drive.iptv = value;
        } else {
          drive.kazumi = value;
        }
      });
    }

    _sheet(context, name, [
      Text(
        live
            ? '启用后，可在未入房时从「房间 → 直播」查看示例频道。暂不支持播放。'
            : '启用后，可在未入房时从「片库」搜索番剧示例。真实房间的查询权限由服务端决定。',
      ),
      const SizedBox(height: 20),
      action(
        enabled == null
            ? '添加并启用'
            : enabled
            ? '停用'
            : '启用',
        () => save(enabled != true),
      ),
      if (enabled != null)
        TextButton(onPressed: () => save(null), child: const Text('移除示例片源')),
      const SizedBox(height: 32),
    ]);
  }

  Widget sources() {
    final rows = [
      if (drive.bound)
        sourceRow(
          cloud,
          '夸克网盘',
          '网盘 · 选择文件导入',
          '已绑定',
          () => setState(() => browsing = true),
        ),
      if (drive.kazumi != null)
        sourceRow(
          badge(Icons.travel_explore, const Color(0xff7250c4)),
          'Kazumi',
          '网络 · 片库搜索',
          drive.kazumi! ? '已启用' : '已停用',
          () => manage(false),
        ),
      if (drive.iptv != null)
        sourceRow(
          badge(Icons.live_tv, const Color(0xffcb4565)),
          'IPTV',
          '直播 · 房间频道',
          drive.live ? '已启用' : '已停用',
          () => manage(true),
        ),
    ];
    return ListView(
      children: [
        if (rows.isEmpty)
          box([
            const SizedBox(height: 30),
            const Icon(Icons.link_outlined, color: blue, size: 38),
            label('还没有片源'),
            action('添加片源', addSource),
            const SizedBox(height: 30),
          ])
        else
          box(
            ListTile.divideTiles(
              context: context,
              tiles: rows,
              color: const Color(0xffe8edf6),
            ).toList(),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 14, 8, 40),
          child: Text(
            '本机体验 · 使用示例数据，退出进程后重置。',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !browsing,
    onPopInvokedWithResult: (popped, result) {
      if (!popped && browsing) back();
    },
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            Row(
              children: [
                if (browsing)
                  IconButton(
                    tooltip: '返回片源列表',
                    onPressed: () => setState(() {
                      review = false;
                      browsing = false;
                    }),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: Text(
                    widget.library
                        ? '片库'
                        : browsing
                        ? '选择文件'
                        : '片源',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 27,
                    ),
                  ),
                ),
                if (widget.library)
                  Text(
                    demo ? '本机体验 · 示例数据' : '房间 ${widget.room!.id}',
                    style: const TextStyle(color: muted, fontSize: 13),
                  )
                else if (!browsing)
                  IconButton.filled(
                    tooltip: '添加片源',
                    onPressed: addSource,
                    icon: const Icon(Icons.add),
                    style: IconButton.styleFrom(backgroundColor: blue),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Expanded(
              child: widget.library
                  ? library()
                  : browsing
                  ? picker()
                  : sources(),
            ),
          ],
        ),
      ),
    ),
  );
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'room_drive.dart';
import 'media_preview.dart';
export 'media_preview.dart';

List<Map> _files(Room? room) {
  final files = room?.data['files'];
  return files is List ? files.whereType<Map>().toList() : [];
}

List<List<Map>> _movies(List<Map> files) {
  final groups = <Object, List<Map>>{};
  for (final f in files) {
    if (f['isLive'] == true) continue;
    final id = f['episodeId'];
    final key = id is String && id.isNotEmpty ? id : Object();
    (groups[key] ??= []).add(f);
  }
  return groups.values.toList();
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

class SourceTab extends StatefulWidget {
  SourceTab({
    required this.library,
    required this.preview,
    required this.room,
    required this.openLibrary,
    required this.openSources,
    required this.openRoom,
  }) : super(key: ValueKey((library, room?.id, room?.data["generation"])));
  final bool library;
  final PreviewRooms? preview;
  final VoidCallback openSources;
  final VoidCallback openRoom;
  final Room? room;
  final VoidCallback openLibrary;
  @override
  State<SourceTab> createState() => _SourceTabState();
}

class _SourceTabState extends State<SourceTab> {
  MediaRoom get room => widget.preview!.current;
  bool get owner => widget.preview!.owner;
  String active = '夸克网盘';
  PreviewDrive get drive => room.drives[active]!;
  int category = 0;
  bool byYear = false, favoritesOnly = false;
  final searchText = TextEditingController();
  bool review = false, busy = false;
  String query = '', error = '';
  List<Map> results = [];
  Timer? debounce;
  int request = 0;
  final auth = AuthService.instance;
  bool get demo => sourcePreviewBuild && widget.room == null;
  bool get network =>
      demo ? owner && room.rules.isNotEmpty : auth.canSearchAnime;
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
    searchText.dispose();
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
  Future<void> bind(String name) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('体验绑定$name'),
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
        active = name;
        room.sources.add(name);
        room.drives[name] = PreviewDrive();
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
              title: Text(
                active,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text('星辰影库 · 示例'),
              trailing: IconButton(
                tooltip: '网盘管理',
                onPressed: driveOptions,
                icon: const Icon(Icons.more_horiz),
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
                    ? '确认导入 · ${room.id}'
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
                        room.ingest(active);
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
    if (widget.room == null && !demo) return noRoomState();
    bool contains(String s) => s.toLowerCase().contains(query.toLowerCase());
    final local = _movies(_files(widget.room))
        .where((group) => group.any((f) => contains(_name(f))))
        .toList();
    final films = (demo ? room.items.values : const <Film>[])
        .toList()
        .reversed
        .where(
          (f) =>
              contains(f.title) &&
              (category == 0 || f.genre == category) &&
              (!favoritesOnly || room.favorites[owner]!.contains(f.id)),
        )
        .toList();
    if (byYear) films.sort((a, b) => b.year.compareTo(a.year));
    return Column(
      children: [
        TextField(
          controller: searchText,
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
                  Text(query.isEmpty ? '当前房间暂无影片' : '没有匹配的房间影片')
                else
                  for (final group in local)
                    if (group.length == 1)
                      ListTile(
                        leading: const Icon(Icons.movie_outlined),
                        title: Text(_name(group.first)),
                      )
                    else
                      ExpansionTile(
                        leading: const Icon(Icons.movie_outlined),
                        title: Text(_name(group.first)),
                        subtitle: Text('${group.length} 个版本'),
                        children: [
                          for (final (index, f) in group.indexed)
                            ListTile(
                              title: Text(
                                '版本 ${index + 1} ${f['versionTags'] ?? ''}',
                              ),
                              trailing: f['priority'] == 100
                                  ? const Text('首选')
                                  : null,
                            ),
                        ],
                      ),
              ],
              if (demo) ...[
                filters(),
                if (category == 0 &&
                    query.isEmpty &&
                    !favoritesOnly &&
                    room.resume != null)
                  hero(room.items[room.resume]!),
                Row(
                  children: [
                    Expanded(
                      child: label(
                        favoritesOnly
                            ? '我的收藏'
                            : query.isNotEmpty
                            ? '房间片库'
                            : byYear
                            ? '按年份排列'
                            : '最近添加',
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => byYear = !byYear),
                      child: Text(byYear ? '最近添加' : '按年份'),
                    ),
                  ],
                ),
                if (films.isEmpty)
                  box([
                    ListTile(
                      title: Text(
                        favoritesOnly
                            ? '还没有收藏'
                            : room.items.isEmpty
                            ? '房间片库还是空的'
                            : '没有匹配的影片',
                      ),
                      subtitle: TextButton(
                        onPressed: widget.openSources,
                        child: const Text('前往片源'),
                      ),
                    ),
                  ])
                else
                  posters(films),
              ],
              if (network &&
                  query.isNotEmpty &&
                  !favoritesOnly &&
                  (category == 0 || category == 3)) ...[
                label(
                  demo ? '网络 · ${room.rules.join(' / ')} 示例' : '网络 · Kazumi',
                ),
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
              const SizedBox(height: 40),
            ],
          ),
        ),
      ],
    );
  }

  Widget noRoomState() => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.meeting_room_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          const Text(
            '加入房间后查看房间片源和片库',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          const Text(
            '片源、影片和播放状态会随当前房间同步',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () => widget.openRoom(),
            child: const Text('前往房间'),
          ),
        ],
      ),
    ),
  );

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

  Widget filters() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        for (final (i, t) in categories.indexed)
          Material(
            color: i == category ? blue : Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => category = i),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                child: Text(
                  t,
                  style: TextStyle(
                    color: i == category ? Colors.white : muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
  Widget art(Film f, Widget child, {double radius = 15}) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(f.image, fit: BoxFit.cover),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x15082142), Color(0x05082142), Color(0xe2091835)],
            ),
          ),
        ),
        DefaultTextStyle(
          style: const TextStyle(color: Colors.white, fontSize: 13),
          child: child,
        ),
      ],
    ),
  );
  Widget hero(Film f) => GestureDetector(
    onTap: () => detail(f),
    child: SizedBox(
      height: 166,
      child: art(
        f,
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              pill('继续观看'),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      f.title,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const CircleAvatar(
                    backgroundColor: Colors.white,
                    child: Icon(Icons.play_arrow, color: blue),
                  ),
                ],
              ),
              Text(f.id == 0 ? '第 3 集 · 剩余 26 分钟' : '电影 · 剩余 48 分钟'),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: room.progress,
                backgroundColor: Colors.white30,
                color: const Color(0xff8dc3ff),
              ),
            ],
          ),
        ),
        radius: 22,
      ),
    ),
  );
  Widget pill(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0x99142542),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(text, style: const TextStyle(fontSize: 11)),
  );
  Widget posters(List<Film> films) => LayoutBuilder(
    builder: (c, size) {
      final cols = (size.maxWidth / 112).round().clamp(2, 6);
      final w = (size.maxWidth - 10 * (cols - 1)) / cols;
      return Wrap(
        spacing: 10,
        runSpacing: 16,
        children: [
          for (final f in films)
            SizedBox(
              width: w,
              child: InkWell(
                onTap: () => detail(f),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: w * 1.38,
                      child: art(
                        f,
                        Stack(
                          children: [
                            Positioned(
                              right: 6,
                              top: 6,
                              child: pill(
                                f.sources.length > 1
                                    ? '${f.sources.length} 版本'
                                    : f.genre == 2 || f.genre == 3
                                    ? '剧集'
                                    : '4K',
                              ),
                            ),
                            Positioned(
                              left: 5,
                              right: 5,
                              bottom: 12,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  f.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 18,
                                    letterSpacing: 1,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      f.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${f.year} · ${categories[f.genre]}',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
  void detail(Film film) {
    final fav = room.favorites[owner]!;
    _sheet(context, film.title, [
      Text('${film.year} · ${categories[film.genre]} · 示例房间 ${room.id}'),
      TextButton.icon(
        icon: Icon(
          fav.contains(film.id) ? Icons.favorite : Icons.favorite_border,
        ),
        label: Text(fav.contains(film.id) ? '取消收藏' : '收藏'),
        onPressed: () {
          Navigator.pop(context);
          setState(() {
            if (!fav.remove(film.id)) fav.add(film.id);
          });
        },
      ),
      label('选择播放版本'),
      for (final s in film.sources)
        ListTile(
          leading: sourceIcon(s),
          title: Text(s),
          subtitle: Text(s == film.sources.first ? '4K · 原声' : '1080P · 国语'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.pop(context);
            setState(() => room.nomination = '${film.title} · $s');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('已提交到示例房间 ${room.id} 的待选列表')),
            );
          },
        ),
      for (final file in film.files) Text('${file.$1} · ${file.$2}'),
      const SizedBox(height: 14),
      const Text('本机预览仅模拟选片，不播放视频。'),
    ]);
  }

  Widget sourceIcon(String s) => switch (s) {
    '夸克网盘' => cloud,
    'UC 网盘' => badge(Icons.cloud_rounded, const Color(0xffec761b)),
    '天翼云盘' || '115 网盘' => badge(Icons.cloud_rounded, const Color(0xff138e89)),
    'Kazumi' || 'TVBox' => badge(Icons.auto_awesome, const Color(0xff7550c5)),
    _ => badge(Icons.live_tv, const Color(0xffcf4069)),
  };
  void driveOptions() {
    _sheet(context, active, [
      ListTile(
        title: Text(drive.subscribed ? '取消订阅' : '订阅电视剧文件夹'),
        subtitle: const Text('模拟订阅状态，不会自动扫描真实网盘'),
        onTap: () {
          Navigator.pop(context);
          setState(() => drive.subscribed = !drive.subscribed);
        },
      ),
      ListTile(
        title: const Text('断开示例'),
        subtitle: const Text('移除此网盘及仅来自该网盘的示例资源'),
        onTap: () {
          Navigator.pop(context);
          setState(() {
            room.drives.remove(active);
            room.sources.remove(active);
            room.items.removeWhere((id, f) {
              f.sources.remove(active);
              f.files.removeWhere((p) => p.$1 == active);
              return f.sources.isEmpty;
            });
            for (final set in room.favorites.values) {
              set.removeWhere((id) => !room.items.containsKey(id));
            }
            if (!room.items.containsKey(room.resume)) room.resume = null;
            room.nomination = null;
            browsing = false;
          });
        },
      ),
    ]);
  }

  void open(String s, {bool resume = false}) {
    if (!owner) {
      widget.openLibrary();
      return;
    }
    if (cloudNames.contains(s)) {
      if (!room.drives.containsKey(s)) {
        bind(s);
        return;
      }
      setState(() {
        active = s;
        browsing = true;
        review = resume;
      });
      return;
    }
    final exists = room.sources.contains(s), on = room.enabled(s);
    _sheet(context, s, [
      Text('仅影响示例房间 ${room.id}'),
      const SizedBox(height: 14),
      action(
        !exists
            ? '添加并启用'
            : on
            ? '停用'
            : '启用',
        () {
          Navigator.pop(context);
          setState(() {
            if (!exists) room.sources.add(s);
            if (on) {
              room.disabled.add(s);
            } else {
              room.disabled.remove(s);
            }
          });
        },
      ),
      if (exists)
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            setState(() {
              room.sources.remove(s);
              room.disabled.remove(s);
            });
          },
          child: const Text('移除示例片源'),
        ),
    ]);
  }

  void addSource() {
    const groups = {
      '网盘': cloudNames,
      '网络': ['Kazumi', 'TVBox'],
      '直播': ['IPTV', '地方频道'],
    };
    _sheet(context, '添加片源', [
      for (final g in groups.entries)
        ListTile(
          leading: sourceIcon(g.value.first),
          title: Text(g.key),
          subtitle: Text(g.value.join('、')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.pop(context);
            _sheet(context, '选择${g.key}', [
              for (final s in g.value)
                ListTile(
                  leading: sourceIcon(s),
                  title: Text(s),
                  subtitle: Text(
                    room.sources.contains(s)
                        ? '已添加 · 管理'
                        : '添加到示例房间 ${room.id}',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    open(s);
                  },
                ),
            ]);
          },
        ),
    ]);
  }

  Widget sources() {
    if (widget.room == null && !demo) return noRoomState();
    if (!demo) {
      final current = widget.room!;
      final caps = current.data['capabilities'];
      final files = _files(current);
      final channels = files.where((f) => f['isLive'] == true).length;
      final links = box([
        if (auth.canSearchAnime)
          ListTile(
            title: const Text('Kazumi'),
            subtitle: const Text('在片库搜索番剧'),
            onTap: widget.openLibrary,
          ),
        ListTile(
          leading: const Icon(Icons.movie_outlined),
          title: const Text('查看房间片库'),
          subtitle: Text('${_movies(files).length} 部影片'),
          onTap: widget.openLibrary,
        ),
        if (channels > 0)
          ListTile(
            leading: const Icon(Icons.live_tv),
            title: const Text('直播'),
            subtitle: Text('$channels 个频道'),
            onTap: () => showLive(context, current, preview: false),
          ),
      ]);
      if (caps is! Map || caps['drivePairing'] != true) {
        return ListView(children: [links]);
      }
      return ValueListenableBuilder<bool>(
        valueListenable: auth.recovering,
        builder: (context, recovering, _) {
          if (recovering || !auth.canManageDrive) {
            return ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: const Text('网盘'),
                  subtitle: Text(
                    recovering ? '正在重新连接' : '房主和房管可绑定网盘，成员可在片库查看影片。',
                  ),
                ),
                links,
              ],
            );
          }
          return RoomDrive(
            key: ValueKey(auth.isDriveOwner),
            roomId: current.id,
            owner: auth.isDriveOwner,
            request: (fields) => auth.driveRequest(current, fields),
            otherSources: links,
            openLibrary: widget.openLibrary,
          );
        },
      );
    }
    final pending = room.drives.entries.where(
      (e) => e.value.selected.isNotEmpty,
    );
    return ListView(
      children: [
        Row(
          children: [
            Expanded(child: Text('当前房间 · ${room.sources.length} 个片源')),
            Text(owner ? '房主管理' : '成员只读'),
          ],
        ),
        const SizedBox(height: 12),
        box([
          if (room.sources.isEmpty)
            ListTile(
              title: const Text('还没有片源'),
              subtitle: Text(owner ? '点击右上角 ＋ 添加' : '等待房主添加片源'),
            ),
          for (final s in room.sources) ...[
            if (s != room.sources.first) const Divider(height: 1, indent: 76),
            sourceRow(
              sourceIcon(s),
              s,
              cloudNames.contains(s)
                  ? (owner
                        ? (room.drives[s]!.subscribed
                              ? '网盘 · 已订阅 1 个文件夹'
                              : '网盘 · 手动导入')
                        : '网盘 · 共享已导入影片')
                  : ['Kazumi', 'TVBox'].contains(s)
                  ? '网络 · 片库搜索'
                  : '直播 · 房间频道',
              cloudNames.contains(s)
                  ? '已绑定'
                  : room.enabled(s)
                  ? '已启用'
                  : '已停用',
              () => open(s),
            ),
          ],
        ]),
        if (owner && pending.isNotEmpty) ...[
          label('继续导入'),
          for (final e in pending)
            Card(
              color: const Color(0xfffff6e5),
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.schedule, color: Color(0xff995815)),
                title: Text(
                  '${e.key} · ${e.value.selected.length} 项待确认',
                  style: const TextStyle(
                    color: Color(0xff995815),
                    fontSize: 14,
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(e.key, resume: true),
              ),
            ),
        ],
        const SizedBox(height: 12),
        const Text(
          '本机示例 · 只有确认导入的影片才对成员可见。关闭进程后重置。',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 50),
      ],
    );
  }

  void switchRoom() {
    final preview = widget.preview!;
    void change(MediaRoom target, bool asOwner) {
      Navigator.pop(context);
      debounce?.cancel();
      request++;
      searchText.clear();
      setState(() {
        preview.current = target;
        preview.owner = asOwner;
        category = 0;
        byYear = false;
        favoritesOnly = false;
        query = '';
        error = '';
        busy = false;
        results = [];
        review = false;
        browsing = false;
      });
    }

    _sheet(context, '切换示例房间', [
      for (final r in preview.rooms)
        ListTile(
          title: Text(r.id),
          subtitle: Text('${r.sources.length} 个片源 · ${r.items.length} 部作品'),
          trailing: room == r ? const Icon(Icons.check, color: blue) : null,
          onTap: () => change(r, owner),
        ),
      const Divider(),
      TextButton(
        onPressed: () => change(room, !owner),
        child: Text(owner ? '切换为成员视角' : '切换为房主视角'),
      ),
      if (room.nomination != null) Text('待选影片 · ${room.nomination}'),
    ]);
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
                if (demo && !browsing) ...[
                  TextButton(
                    onPressed: switchRoom,
                    style: TextButton.styleFrom(backgroundColor: Colors.white),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.circle,
                          size: 8,
                          color: Color(0xff188365),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '示例 ${room.id}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        const Icon(Icons.keyboard_arrow_down, size: 16),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (widget.library)
                    IconButton.filled(
                      tooltip: '我的收藏',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: blue,
                      ),
                      onPressed: () {
                        favoritesOnly = !favoritesOnly;
                        category = 0;
                        searchText.clear();
                        search('');
                      },
                      icon: Icon(
                        favoritesOnly ? Icons.favorite : Icons.favorite_border,
                      ),
                    )
                  else if (owner)
                    IconButton.filled(
                      tooltip: '添加片源',
                      onPressed: addSource,
                      style: IconButton.styleFrom(backgroundColor: blue),
                      icon: const Icon(Icons.add),
                    ),
                ] else if (!demo &&
                    widget.room != null &&
                    (widget.library || !auth.canManageDrive))
                  Text('房间 ${widget.room!.id}'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(demo ? (room.id, owner) : widget.room?.id),
                child: widget.library
                    ? library()
                    : browsing
                    ? picker()
                    : sources(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// Demo storage is scoped to one MainPage, separate from authenticated rooms.
const sourcePreviewBuild = bool.fromEnvironment('XINGCHEN_SOURCE_PREVIEW');

class PreviewRooms {
  final rooms = [
    MediaRoom(
      'CX1219',
      ['夸克网盘', 'UC 网盘', 'Kazumi', 'IPTV'],
      [2, 5, 7, 0, 6, 11, 12, 3, 8],
    )..disabled.add('IPTV'),
    MediaRoom('XY0628', ['天翼云盘', 'TVBox'], [9, 4, 13]),
    MediaRoom('NEW520', [], []),
  ];
  late MediaRoom current = rooms.first;
  bool owner = true;
  PreviewRooms() {
    final r = rooms.first;
    r.drives['夸克网盘']!.subscribed = true;
    r.items[2]!.sources.add('UC 网盘');
  }
}

class MediaRoom {
  final String id;
  final List<String> sources;
  final disabled = <String>{};
  final drives = <String, PreviewDrive>{};
  final items = <int, Film>{};
  final favorites = {true: <int>{}, false: <int>{}};
  String? nomination;
  int? resume;
  double progress = 0;
  MediaRoom(this.id, this.sources, List<int> ids) {
    for (final name in sources.where(cloudNames.contains)) {
      drives[name] = PreviewDrive();
    }
    for (final i in ids) {
      items[i] = Film(i, sources.first);
    }
    if (ids.isNotEmpty) {
      resume = ids.contains(0) ? 0 : ids.first;
      progress = resume == 0 ? 0.43 : 0.63;
    }
  }
  bool enabled(String n) => sources.contains(n) && !disabled.contains(n);
  bool get live => enabled('IPTV') || enabled('地方频道');
  List<String> get rules => ['Kazumi', 'TVBox'].where(enabled).toList();
  void ingest(String name) {
    final drive = drives[name]!;
    for (final path in drive.selected) {
      final id = drive.idFor(path);
      // A file without a confirmed catalog match stays out of the library.
      if (id == null) continue;
      final film = items.remove(id) ?? Film(id, name);
      film.sources.add(name);
      film.files.add((name, path));
      items[id] = film;
      drive.imported.add(path);
    }
    drive.selected.clear();
    drive.path = '';
  }
}

const cloudNames = ['夸克网盘', 'UC 网盘', '天翼云盘', '115 网盘'];
const categories = ['全部', '电影', '剧集', '动漫', '纪录片'];

class Film {
  final int id;
  final sources = <String>{};
  final files = <(String, String)>{};
  Film(this.id, String source) {
    sources.add(source);
  }
  static const titles = [
    '雪线之上',
    '英雄',
    '潮汐来信',
    '湖畔来客',
    '深空纪事',
    '城南往事',
    '落日之前',
    '星夜漫游',
    '山野之间',
    '远方公路',
    '庆余年',
    '林间日记',
    '太空旅人',
    '海港之夜',
    '英雄',
    '长安三万里',
    '星际穿越',
    '繁花',
    '葬送的芙莉莲',
    '流浪地球2',
  ];
  String get title => titles[id];
  int get year => const [
    2025,
    2002,
    2023,
    2026,
    2024,
    2023,
    2025,
    2024,
    2026,
    2025,
    2024,
    2025,
    2024,
    2025,
    2019,
    2023,
    2014,
    2023,
    2023,
    2023,
  ][id];
  int get genre =>
      const [4, 1, 1, 1, 4, 2, 1, 3, 4, 1, 2, 3, 1, 2, 1, 1, 1, 2, 3, 1][id];
  String get image =>
      'assets/media/${const [0, 9, 2, 3, 4, 5, 6, 7, 8, 9, 8, 11, 12, 13, 6, 6, 4, 5, 11, 12][id]}.jpg';
}

class PreviewDrive {
  bool subscribed = false;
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
  int? idFor(String path) {
    final value = title(path);
    if (value.isEmpty) return null;
    if (path == '英雄.mp4') return value.contains('2019') ? 14 : 1;
    final id = Film.titles.indexOf(value.split(' · ').first);
    return id < 0 ? null : id;
  }

  String title(String f) => matches[f] ?? samples[f] ?? '';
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

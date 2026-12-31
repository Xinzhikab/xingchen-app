import '../account_collection.dart';
import 'bili_models.dart';

String? _videoId(String value) {
  final input = value.trim();
  if (isBiliBvid(input)) return input;
  final uri = Uri.tryParse(input);
  if (uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      !{
        'www.bilibili.com',
        'm.bilibili.com',
        'bilibili.com',
      }.contains(uri.host)) {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length < 2 || parts.first != 'video' || !isBiliBvid(parts[1])) {
    return null;
  }
  return parts[1];
}

class BiliFavoriteEntry implements CollectionEntry {
  BiliFavoriteEntry({
    String url = '',
    String bvid = '',
    required this.title,
    String cover = '',
    this.upName = '',
    required this.savedAtMs,
  }) : bvid =
           _videoId(bvid.isNotEmpty ? bvid : url) ??
           (throw const FormatException('视频编号无效')),
       cover = biliCover(cover);

  factory BiliFavoriteEntry.fromJson(Map<String, dynamic> row) =>
      BiliFavoriteEntry(
        bvid: row['bvid'],
        title: row['title'],
        cover: row['cover'],
        upName: row['upName'],
        savedAtMs: row['savedAtMs'],
      );

  final String bvid, title, cover, upName;
  final int savedAtMs;
  String get url => 'https://www.bilibili.com/video/$bvid';
  @override
  String get key => bvid;
  @override
  int get timestamp => savedAtMs;
  @override
  Map<String, Object> toJson() => {
    'bvid': bvid,
    'url': url,
    'title': title,
    'cover': cover,
    'upName': upName,
    'savedAtMs': savedAtMs,
  };
}

class BiliFavoriteStore extends AccountCollection<BiliFavoriteEntry> {
  BiliFavoriteStore._() : super('biliFavorites.v1', BiliFavoriteEntry.fromJson);
  static final instance = BiliFavoriteStore._();
  bool isFavorite(String keyOrUrl) => contains(_videoId(keyOrUrl) ?? '');
  Future<bool> remove(String url) =>
      change((items) => items.remove(_videoId(url)) != null);
}

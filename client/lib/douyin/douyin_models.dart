import '../account_collection.dart';

class DouyinException implements Exception {
  const DouyinException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DouyinPlaySource {
  const DouyinPlaySource({
    required this.label,
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bitrate = 0,
  });
  final String label, url;
  final int width, height, bitrate;
}

class DouyinVideoDetail {
  const DouyinVideoDetail({
    required this.awemeId,
    required this.title,
    required this.author,
    required this.cover,
    required this.durationSec,
    required this.sources,
  });
  final String awemeId, title, author, cover;
  final int durationSec;
  final List<DouyinPlaySource> sources;
}

class DouyinSearchResult {
  const DouyinSearchResult({
    required this.awemeId,
    required this.title,
    required this.author,
    required this.cover,
    required this.durationSec,
  });
  final String awemeId, title, author, cover;
  final int durationSec;
}

class DouyinSelectionResult {
  const DouyinSelectionResult({required this.detail, required this.source});
  final DouyinVideoDetail detail;
  final DouyinPlaySource source;
}

class DouyinFavoriteItem implements CollectionEntry {
  DouyinFavoriteItem({
    required this.awemeId,
    required this.title,
    required this.author,
    required this.cover,
    required this.savedAt,
  }) {
    if (!RegExp(r'^\d{15,22}$').hasMatch(awemeId)) {
      throw const FormatException('抖音作品编号无效');
    }
  }
  factory DouyinFavoriteItem.fromJson(Map<String, dynamic> row) =>
      DouyinFavoriteItem(
        awemeId: row['awemeId'] as String,
        title: row['title'] as String,
        author: row['author'] as String,
        cover: row['cover'] as String,
        savedAt: DateTime.fromMillisecondsSinceEpoch(row['savedAt'] as int),
      );
  final String awemeId, title, author, cover;
  final DateTime savedAt;
  String get url => 'https://www.douyin.com/video/$awemeId';
  @override
  String get key => awemeId;
  @override
  int get timestamp => savedAt.millisecondsSinceEpoch;
  @override
  Map<String, Object> toJson() => {
    'awemeId': awemeId,
    'title': title,
    'author': author,
    'cover': cover,
    'savedAt': timestamp,
  };
}

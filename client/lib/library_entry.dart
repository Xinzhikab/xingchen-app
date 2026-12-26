import 'media_preview.dart';

/// A displayed work can contain multiple episodes and cuts. Only preview
/// entries carry an asset or rely on the preview catalog's numeric IDs.
class LibraryEntry {
  LibraryEntry.example(Film film)
    : sample = film,
      files = const [],
      meta = const {};
  LibraryEntry(this.files, this.meta) : sample = null;
  final Film? sample;
  final List<Map> files;
  final Map meta;
  String? get work =>
      files.firstOrNull?['work'] is String ? files.first['work'] : null;
  String get title =>
      sample?.title ??
      (meta['title'] ?? files.first['workTitle'] ?? fileName(files.first))
          .toString();
  static String fileName(Map file) =>
      (file['title'] ?? file['originalName'] ?? file['name'] ?? '未命名')
          .toString();
  int get year =>
      sample?.year ??
      int.tryParse((meta['year'] ?? files.first['year']).toString()) ??
      0;
  int get genre {
    if (sample != null) return sample!.genre;
    final f = files.first;
    final tags = [
      meta['genres'],
      meta['genre'],
      f["genres"],
      meta['type'],
      f['genre'],
      f['type'],
      f['category'],
    ].join(' ').toLowerCase();
    if (RegExp('动漫|动画|動畫|anime|animation').hasMatch(tags)) return 3;
    if (RegExp('纪录|紀錄|documentary').hasMatch(tags)) return 4;
    if (f['episode'] != null ||
        f['season'] != null ||
        meta['external'].toString().startsWith('tv:') ||
        RegExp('剧集|电视剧|series|tv').hasMatch(tags)) {
      return 2;
    }
    return 1;
  }

  String get caption => [if (year > 0) year, categories[genre]].join(' · ');
  String get key =>
      work ??
      (files.first['id'] ?? files.first['episodeId'] ?? title).toString();
  bool matches(String query) => [
    title,
    for (final f in files) fileName(f),
  ].any((t) => t.toLowerCase().contains(query.toLowerCase()));
  String? poster(bool wide) {
    if (sample != null) return null;
    final raw =
        (wide ? meta['backdrop'] ?? files.first['backdrop'] : null) ??
        meta['poster'] ??
        files.first['poster'];
    return artworkUrl(raw, wide);
  }

  static String? artworkUrl(dynamic raw, bool wide) {
    if (raw is! String) return null;
    if (RegExp(r'^/[a-zA-Z0-9_-]+[.](jpg|png|webp)$').hasMatch(raw)) {
      return 'https://image.tmdb.org/t/p/${wide ? "w780" : "w342"}$raw';
    }
    final uri = Uri.tryParse(raw);
    return uri != null &&
            uri.scheme == 'https' &&
            (uri.host == 'image.tmdb.org' ||
                (RegExp(r'^img[0-9]*[.]doubanio[.]com$').hasMatch(uri.host) &&
                    uri.path.startsWith('/view/'))) &&
            uri.port == 443 &&
            !uri.hasFragment &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery
        ? raw
        : null;
  }

  String get badge {
    if (sample != null) {
      final n = sample!.sources.length;
      return n > 1
          ? '$n 版本'
          : genre == 2 || genre == 3
          ? '剧集'
          : '4K';
    }
    final episodes = files
        .map((f) => f['episodeId'])
        .whereType<String>()
        .toSet();
    if (episodes.length > 1) return '${episodes.length} 集';
    return files.length > 1 ? '${files.length} 个版本' : categories[genre];
  }
}

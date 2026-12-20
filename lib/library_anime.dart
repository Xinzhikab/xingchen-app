import 'package:dio/dio.dart';

import 'library_upload.dart';

enum AnimeSite {
  bangumi('Bangumi'),
  anilist('AniList');

  const AnimeSite(this.label);
  final String label;
}

int animeId(AnimeSite site, String input) {
  final text = input.trim();
  final uri = Uri.tryParse(text);
  var value = text;
  if (uri != null &&
      uri.scheme == 'https' &&
      !uri.hasPort &&
      uri.userInfo.isEmpty) {
    if (site == AnimeSite.bangumi &&
        const {'bangumi.tv', 'bgm.tv', 'chii.in'}.contains(uri.host)) {
      value = RegExp(r'^/subject/([1-9]\d*)/?$').firstMatch(uri.path)?[1] ?? '';
    } else if (site == AnimeSite.anilist && uri.host == 'anilist.co') {
      value =
          RegExp(r'^/anime/([1-9]\d*)(?:/[^/]*)?/?$')
              .firstMatch(uri.path)?[1] ??
          '';
    }
  }
  if (!RegExp(r'^[1-9]\d{0,9}$').hasMatch(value) ||
      int.parse(value) > 2147483647) {
    throw const FormatException('请核对所选平台、动画编号或作品链接');
  }
  return int.parse(value);
}

String _text(dynamic raw) =>
    raw is String ? raw.replaceAll(RegExp(r'\s+'), ' ').trim() : '';
String _normalized(String title) => _text(title).toLowerCase();
String _year(dynamic date) =>
    RegExp(r'^\d{4}(?:-|$)').firstMatch('$date')?.group(0)?.substring(0, 4) ??
    '';

class AnimeInfo {
  const AnimeInfo(
    this.site,
    this.id,
    this.names,
    this.year,
    this.format,
    this.overview,
    this.genres,
    this.country,
  );
  final AnimeSite site;
  final int id;
  final List<String> names, genres;
  final String year, format, overview, country;
  String get title => names.first;
  String get label => '${site.label} #$id';
  String? get kind => switch (format) {
    'TV' || 'TV_SHORT' || 'WEB' || 'ONA' => 'tv',
    '剧场版' || 'MOVIE' => 'movie',
    _ => null,
  };

  static AnimeInfo? bangumi(Map row) {
    if (row['type'] != 2 ||
        row['nsfw'] == true ||
        row['id'] is! int ||
        row['id'] <= 0) {
      return null;
    }
    final names = [
      row['name_cn'],
      row['name'],
    ].map(_text).where((s) => s.isNotEmpty).toSet().toList();
    if (names.isEmpty) return null;
    return AnimeInfo(
      AnimeSite.bangumi,
      row['id'],
      names,
      _year(row['date']),
      _text(row['platform']),
      _text(row['summary']),
      const [],
      '',
    );
  }

  static AnimeInfo? anilist(Map row) {
    final t = row['title'];
    if (row['type'] != 'ANIME' ||
        row['isAdult'] == true ||
        row['id'] is! int ||
        row['id'] <= 0 ||
        t is! Map) {
      return null;
    }
    final names = [
      t['native'],
      t['english'],
      t['romaji'],
    ].map(_text).where((s) => s.isNotEmpty).toSet().toList();
    if (names.isEmpty) return null;
    final genres = row['genres'], date = row['startDate'];
    final overview = _text(row['description'])
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .trim();
    return AnimeInfo(
      AnimeSite.anilist,
      row['id'],
      names,
      date is Map ? _year(date['year']) : '',
      _text(row['format']),
      overview,
      genres is List
          ? genres
                .whereType<String>()
                .where((s) => s.isNotEmpty && s.length <= 60)
                .take(30)
                .toList()
          : const [],
      _text(row['countryOfOrigin']),
    );
  }
}

// Only an unambiguous match may introduce an alias for the second provider.
List<AnimeInfo> autoAnime(Entry work, List<AnimeInfo> rows) {
  final year = _year(work['year']);
  if (year.isEmpty) return [];
  final kind = work['external'].toString().split(':').first;
  final aliases = {_normalized(work['title'])};
  final selected = <AnimeInfo>[];
  for (var i = 0; i < 2; i++) {
    for (final site in AnimeSite.values) {
      if (selected.any((v) => v.site == site)) continue;
      final matches = rows
          .where(
            (v) =>
                v.site == site &&
                v.kind == kind &&
                v.year == year &&
                v.names.map(_normalized).any(aliases.contains),
          )
          .toList();
      if (matches.length != 1) continue;
      selected.add(matches.single);
      aliases.addAll(matches.single.names.map(_normalized));
    }
  }
  return selected;
}

Entry mergeAnime(Entry work, Iterable<AnimeInfo> selected) {
  final result = {...work};
  final ordered = selected.toList()
    ..sort((a, b) => a.site.index.compareTo(b.site.index));
  for (final row in ordered) {
    if (_text(result['year']).isEmpty && row.year.isNotEmpty) {
      result['year'] = row.year;
    }
    if (_text(result['overview']).isEmpty && row.overview.isNotEmpty) {
      final text = row.overview;
      result['overview'] = text.length <= 2000
          ? text
          : text.substring(
              0,
              RegExp(r'[\uD800-\uDBFF]').hasMatch(text[1999]) ? 1999 : 2000,
            );
    }
    if ((result['genres'] as List?)?.isNotEmpty != true &&
        row.genres.isNotEmpty) {
      result['genres'] = row.genres;
    }
    if ((result['countries'] as List?)?.isNotEmpty != true &&
        RegExp(r'^[A-Z]{2}$').hasMatch(row.country)) {
      result['countries'] = [row.country];
    }
  }
  return result;
}

typedef AnimeLookup = Future<List<AnimeInfo>> Function(
  AnimeSite site,
  String query,
  int? id,
);

Future<List<AnimeInfo>> lookupAnime(
  AnimeSite site,
  String query,
  int? id,
) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 9),
      followRedirects: false,
      headers: {'User-Agent': 'MrLin/Xingchen/3.8.22 (Flutter)'},
    ),
  );
  try {
    final List rows;
    if (site == AnimeSite.bangumi) {
      rows = id == null
          ? (await dio.post(
              'https://api.bgm.tv/v0/search/subjects',
              queryParameters: {'limit': 10},
              data: {
                'keyword': query,
                'filter': {
                  'type': [2],
                  'nsfw': false,
                },
              },
            )).data['data']
          : [(await dio.get('https://api.bgm.tv/v0/subjects/$id')).data];
    } else {
      final response = await dio.post(
        'https://graphql.anilist.co',
        data: {
          'query': r'''query($search:String,$id:Int){
          Page(page:1,perPage:10){
            media(search:$search,id:$id,type:ANIME,isAdult:false){
              id type format isAdult title{native english romaji} startDate{year}
              description(asHtml:false) genres countryOfOrigin
            }
          }
        }''',
          'variables': {if (id == null) 'search': query else 'id': id},
        },
      );
      rows = response.data['data']['Page']['media'];
    }
    return rows
        .whereType<Map>()
        .take(10)
        .map(site == AnimeSite.bangumi ? AnimeInfo.bangumi : AnimeInfo.anilist)
        .whereType<AnimeInfo>()
        .where((v) => id == null || v.id == id)
        .toList();
  } finally {
    dio.close(force: true);
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cupo_matching.dart';
import 'library_entry.dart';

class MetadataFailure implements Exception {
  const MetadataFailure(this.message, {this.statusCode});
  final int? statusCode;
  final String message;
}

typedef MetadataJson = Future<Object?> Function(Uri uri);

// No account headers, room IDs, file paths or redirects to arbitrary hosts.
Future<Uint8List> publicBytes(
  Uri uri, {
  required int limit,
  bool image = false,
}) async {
  if (image
      ? LibraryEntry.artworkUrl(uri.toString(), false) == null
      : !const {'m.douban.com', 'movie.douban.com'}.contains(uri.host)) {
    throw const FormatException();
  }
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<Uint8List> read() async {
    final request = await http.getUrl(uri);
    request.followRedirects = false;
    if (image && uri.host.endsWith('.doubanio.com')) {
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Xingchen/1.0 (Android)',
      );
    }
    if (uri.host.endsWith('.douban.com') ||
        uri.host.endsWith('.doubanio.com')) {
      request.headers.set(
        HttpHeaders.refererHeader,
        uri.host == 'movie.douban.com'
            ? 'https://movie.douban.com/'
            : 'https://m.douban.com/',
      );
    }
    final response = await request.close();
    if (response.statusCode != 200) {
      throw MetadataFailure(
        '资料请求失败（HTTP ${response.statusCode}）',
        statusCode: response.statusCode,
      );
    }
    if (response.contentLength > limit ||
        (image && response.headers.contentType?.primaryType != 'image')) {
      throw const FormatException();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > limit) throw const FormatException();
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  try {
    return await read().timeout(const Duration(seconds: 10));
  } finally {
    http.close(force: true);
  }
}

class Douban {
  Douban({MetadataJson? get}) : get = get ?? _get;
  final MetadataJson get;
  static Future<Object?> _get(Uri url) async =>
      jsonDecode(utf8.decode(await publicBytes(url, limit: 1024 * 1024)));
  static String? _image(Object? value) {
    if (value is! String) return null;
    final url = LibraryEntry.artworkUrl(value, false);
    return url != null && Uri.parse(url).host.endsWith('.doubanio.com')
        ? url
        : null;
  }

  static String? _poster(Map data) {
    final pic = data['pic'];
    return _image(data['cover_url']) ??
        _image(pic is Map ? pic['large'] : null) ??
        _image(pic is Map ? pic['normal'] : null) ??
        _image(data['img']);
  }

  static String? _name(Object? v) =>
      v is String && v.trim().isNotEmpty && v.length <= 160 ? v.trim() : null;
  static bool validId(Object? id) =>
      RegExp(r'^[1-9][0-9]{0,14}$').hasMatch('$id');
  Future<List<Map>> search(
    String title,
    String kind, {
    bool Function()? current,
  }) async {
    final query = title.trim();
    if (query.isEmpty ||
        query.length > 120 ||
        !['tv', 'movie'].contains(kind)) {
      return [];
    }
    final raw = await get(
      Uri.https('m.douban.com', '/rexxar/api/v2/search/weixin', {
        'q': query,
        'start': '0',
        'count': '6',
      }),
    );
    if (raw is! Map || raw['items'] is! List) throw const FormatException();
    final results = <Map>[];
    void append(Map row, Object? type) {
      final id = row['id'];
      final name = _name(row['title']);
      if (type != kind ||
          !validId(id) ||
          name == null ||
          results.any((r) => r['doubanId'] == '$id')) {
        return;
      }
      results.add({
        'title': name,
        'doubanId': '$id',
        'type': kind,
        'year': TitleCleaner.extractYear('${row['year']}'),
        'poster': ?_poster(row),
      });
    }

    for (final row in (raw['items'] as List).whereType<Map>()) {
      if (row['target'] is Map) append(row['target'], row['target_type']);
    }
    if (results.isEmpty && (current?.call() ?? true)) {
      final more = await get(
        Uri.https('movie.douban.com', '/j/subject_suggest', {'q': query}),
      );
      if (more is! List) throw const FormatException();
      for (final row in more.whereType<Map>()) {
        append(row, row['type']);
      }
    }
    return results;
  }

  static final _firstSeason = RegExp(
    r'(?:[\s·:：—-]*)(?:第一季|第1季|Season\s*1)\s*$',
    caseSensitive: false,
  );

  // Only the display name changes. The selected subject and its metadata
  // remain intact, including when the user explicitly picked a subject.
  static String displayTitle(String title, String original, String kind) {
    if (kind != 'tv' ||
        original.trim().isEmpty ||
        !_firstSeason.hasMatch(title) ||
        TitleCleaner.parse(original).season.isNotEmpty) {
      return title;
    }
    final base = title.replaceFirst(_firstSeason, '').trim();
    return base.isEmpty ? title : base;
  }

  Future<Map?> lookup(
    String title,
    String year,
    String kind, {
    String? id,
    String? originalTitle,
    bool Function()? current,
  }) async {
    final parsed = TitleCleaner.parse(title, year);
    if (parsed.cleanTitle.isEmpty) return null;
    Map candidate = {'doubanId': id, 'title': parsed.cleanTitle, 'type': kind};
    if (id == null) {
      final rows = await search(parsed.cleanTitle, kind, current: current);
      if (current?.call() == false) return null;
      final key = TitleCleaner.normalizeKey(parsed.cleanTitle);
      final eligible = rows.where(
        (row) => parsed.year.isEmpty || parsed.year == row['year'],
      );
      final matches = eligible
          .where((row) => TitleCleaner.normalizeKey(row['title']) == key)
          .toList();
      if (matches.isEmpty &&
          key.isNotEmpty &&
          kind == 'tv' &&
          parsed.season.isEmpty) {
        final firstSeasonKeys = {
          for (final suffix in ['第一季', '第1季', 'Season 1'])
            TitleCleaner.normalizeKey('${parsed.cleanTitle} $suffix'),
        };
        matches.addAll(
          eligible.where(
            (row) => firstSeasonKeys.contains(
              TitleCleaner.normalizeKey(row['title']),
            ),
          ),
        );
      }
      if (matches.length != 1) return null;
      candidate = matches.single;
      id = candidate['doubanId'];
    }
    if (!validId(id) || !['tv', 'movie'].contains(kind)) {
      throw const FormatException();
    }
    final path = '/rexxar/api/v2/$kind/$id';
    final data = await get(Uri.https('m.douban.com', path));
    if (current?.call() == false) return null;
    if (data is! Map || '${data['id']}' != id) throw const FormatException();
    final rating = data['rating'];
    final score = rating is Map ? rating['value'] : null;
    final actors =
        (data['actors'] is List
                ? (data['actors'] as List).whereType<Map>()
                : const <Map>[])
            .where((a) => _name(a['name']) != null)
            .take(12)
            .toList();
    String? wide;
    try {
      final raw = await get(
        Uri.https('m.douban.com', '$path/photos', {
          'type': 'S',
          'start': '0',
          'count': '6',
        }),
      );
      if (raw is Map && raw['photos'] is List) {
        wide = _image(TitleCleaner.pickBestLandscapePhotoUrl(raw['photos']));
      }
    } catch (_) {
      /* The poster and text are still usable. */
    }
    final yearText = TitleCleaner.extractYear('${data['year']}');
    final runtime = data['durations'];
    final minutes = runtime is List && runtime.isNotEmpty
        ? int.tryParse(
            RegExp(r'^(\d{1,4})\s*分钟')
                    .firstMatch('${runtime.first}')
                    ?.group(1) ??
                '',
          )
        : null;
    return {
      ...candidate,
      'title': displayTitle(
        _name(data['title']) ?? candidate['title'],
        originalTitle ?? title,
        kind,
      ),
      if (yearText.isNotEmpty) 'year': yearText,
      'poster': ?_poster(data),
      'backdrop': ?wide,
      'runtime': ?minutes,
      if (score is num && score > 0 && score <= 10) 'rating': score,
      if (data['intro'] is String &&
          (data['intro'] as String).trim().isNotEmpty)
        'overview': (data['intro'] as String).trim(),
      for (final field in ['genres', 'directors', 'countries', 'aliases'])
        if (data[field] is List && (data[field] as List).isNotEmpty)
          field: [
            for (final x in (data[field] as List).take(16))
              ?_name(x is Map ? x['name'] : x),
          ],
      if (actors.isNotEmpty) 'cast': [for (final a in actors) _name(a['name'])],
      for (final (i, a) in actors.indexed) 'cast$i': ?_poster(a),
    };
  }
}

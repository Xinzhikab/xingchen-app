// Adapted from CupO-X (773561b), title_cleaner.dart and media_meta_service.dart.
// https://github.com/kbykb/CupO-X — MIT license below.
// MIT License
//
// Copyright (c) 2026 CupO-X Contributors
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
class ParsedTitle {
  const ParsedTitle({
    required this.cleanTitle,
    required this.year,
    required this.season,
    required this.cacheKey,
  });

  final String cleanTitle;
  final String year;
  final String season;
  final String cacheKey;
}

/// Faithful cross-platform Dart port of CupO TV's battle-tested title/remark cleaner.
abstract final class TitleCleaner {
  static const _minBackdropWidth = 780;
  static final RegExp _yearPattern = RegExp(
    r'(?:^|[\s(\[（【\-_/·])((?:19|20)\d{2})(?:$|[\s)\]）】\-_/·年])',
  );
  static final RegExp _seasonPattern = RegExp(
    r'(第[一二三四五六七八九十\d]+季|S\d{1,2}|Season\s*\d+)',
    caseSensitive: false,
  );
  static final RegExp _bracketNoise = RegExp(
    r'[\[【(（<《][^\]】)）>》]*(?:4K|2160P|1080P|720P|HDR|DV|杜比|高码|蓝光|原盘|国语|粤语|中字|双语|抢先|TC|TS|HD|BD|WEB|更新|全\d+集|完结|未删减|修复|重制|加长|无水印|独播|臻彩|高帧|60帧|扫码|夸父|夸克|阿里|UC|网盘|测速|线路|弹幕)[^\]】)）>》]*[\]】)）>》]',
    caseSensitive: false,
  );
  static final RegExp _angleTag = RegExp(r'<[^>]*>');
  static final RegExp _parenNoise = RegExp(
    r'[（(][^）)]*(?:修复|扫码|更新|公告|线路|网盘|测速|备用|防走丢|切勿|推荐)[^）)]*[）)]',
  );
  static final RegExp _trailingNoise = RegExp(
    r'(?:[\s\-_/|·]+(?:(?:4K|2160P|1080P|720P|HDR\d*|DV|高码率?|蓝光|原盘|国语|粤语|中字|双语|中英|抢先版?|HD|BD|WEB-?DL|更新至?\d+集?|全\d+集|已?完结|未删减版?|高清|超清|臻彩|杜比视界|60帧)+))+\s*$',
    caseSensitive: false,
  );
  static final RegExp _trailingYear = RegExp(
    r'\s*[(（]\s*(?:19|20)\d{2}\s*[)）]\s*$',
  );
  static final RegExp _keyStrip = RegExp(
    r'''[\s\p{P}\p{S}：:，,。·—\-_！？!？（）()\[\]【】《》<>"'“”‘’]+''',
    unicode: true,
  );
  static final RegExp _multiSpace = RegExp(r'\s{2,}');
  static final RegExp _edgeDecor = RegExp(r'^[\-_/|·\s]+|[\-_/|·\s]+$');
  static ParsedTitle parse(String rawTitle, [String rawYear = '']) {
    final s = rawTitle.trim();
    var year = extractYear(rawYear);
    if (year.isEmpty) year = extractYear(s);

    var season = '';
    final sm = _seasonPattern.firstMatch(s);
    if (sm != null) season = (sm.group(1) ?? '').trim();

    var cleaned = cleanTitle(s);
    if (cleaned.isEmpty) cleaned = s;

    final norm = normalizeKey(cleaned);
    final key = '$norm|$year';
    return ParsedTitle(
      cleanTitle: cleaned,
      year: year,
      season: season,
      cacheKey: key,
    );
  }

  static String cleanTitle(String raw) {
    if (raw.trim().isEmpty) return '';
    var s = raw.trim();
    s = s.replaceAll(_angleTag, ' ');
    s = s.replaceAll(_bracketNoise, ' ');
    s = s.replaceAll(_parenNoise, ' ');
    s = s.replaceAll(_trailingYear, '');
    s = s.replaceAll(_trailingNoise, '');
    s = s.replaceAll(_trailingYear, '');
    s = s.replaceAll(_multiSpace, ' ').trim();
    s = s.replaceAll(_edgeDecor, '').trim();
    return s.isEmpty ? raw.trim() : s;
  }

  static String extractYear(String text) {
    if (text.trim().isEmpty) return '';
    final m = _yearPattern.firstMatch(text.trim());
    return m?.group(1) ?? '';
  }

  static String normalizeKey(String title) {
    if (title.trim().isEmpty) return '';
    return title.toLowerCase().replaceAll(_keyStrip, '');
  }

  static int _toInt(Object? value) => int.tryParse('$value') ?? 0;

  /// Selects the best 16:9 high-resolution landscape still (`width > height`)
  /// from a Douban Rexxar `photos` list. Exposed for unit testing.
  static String pickBestLandscapePhotoUrl(List<dynamic> photos) {
    var bestUrl = '';
    var bestScore = -1.0;

    // Fallback if no photo meets MIN_BACKDROP_WIDTH but a landscape photo exists.
    var fallbackUrl = '';
    var fallbackWidth = 0;

    for (final raw in photos) {
      if (raw is! Map) continue;
      final image = raw['image'];
      if (image is! Map) continue;
      final candidate = image['large'] is Map
          ? Map<String, dynamic>.from(image['large'] as Map)
          : (image['normal'] is Map
                ? Map<String, dynamic>.from(image['normal'] as Map)
                : null);
      if (candidate == null) continue;

      final url = (candidate['url'] ?? '').toString().trim();
      var w = _toInt(candidate['width']);
      var h = _toInt(candidate['height']);
      if (w <= 0) w = _toInt(raw['width']);
      if (h <= 0) h = _toInt(raw['height']);

      if (url.isEmpty || w <= h || h <= 0) continue;

      if (w > fallbackWidth) {
        fallbackWidth = w;
        fallbackUrl = url;
      }

      if (w < _minBackdropWidth) continue;
      final ratio = w / h;
      if (ratio < 1.30 || ratio > 2.60) continue;

      final ratioPenalty = (ratio - 1.777).abs();
      final widthBonus = (w > 1920 ? 1920 : w) / 1000.0;
      final score = 10.0 - ratioPenalty * 4.0 + widthBonus;
      if (score > bestScore) {
        bestScore = score;
        bestUrl = url;
      }
    }

    return bestUrl.isNotEmpty ? bestUrl : fallbackUrl;
  }
}

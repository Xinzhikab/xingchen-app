/// A public video and optional part. Never pass the original share URL to
/// another client or to the room server.
class BilibiliSource {
  const BilibiliSource._(this.bv, this.part);
  final String bv;
  final int part;
  String get contentId => part == 1 ? bv : '${bv}_p$part';
  String get officialUrl =>
      'https://www.bilibili.com/video/$bv/${part == 1 ? '' : '?p=$part'}';

  static final _bv = RegExp(r'^BV1[A-Za-z0-9]{9}$');
  static final _path = RegExp(r'^/video/(BV1[A-Za-z0-9]{9})/?$');
  static final _part = RegExp(r'^[1-9][0-9]{0,3}$');

  static BilibiliSource? fromInput(String text) {
    final value = text.trim();
    if (_bv.hasMatch(value)) return BilibiliSource._(value, 1);
    if (value.length > 2048 || value.contains('\\')) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        !const {
          'www.bilibili.com',
          'm.bilibili.com',
          'bilibili.com',
        }.contains(uri.host)) {
      return null;
    }
    final match = _path.firstMatch(uri.path);
    if (match == null) return null;
    try {
      final parts = uri.queryParametersAll['p'] ?? const ['1'];
      if (parts.length != 1 || !_part.hasMatch(parts.single)) return null;
      return BilibiliSource._(match[1]!, int.parse(parts.single));
    } on FormatException {
      return null;
    }
  }

  static BilibiliSource? fromId(String id) {
    final parts = id.split('_p');
    if (!_bv.hasMatch(parts.first) || parts.length > 2) return null;
    if (parts.length == 1) return BilibiliSource._(id, 1);
    if (!_part.hasMatch(parts.last)) return null;
    return BilibiliSource._(parts.first, int.parse(parts.last));
  }
}

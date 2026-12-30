import 'dart:convert';

import 'package:crypto/crypto.dart';

class BiliWbi {
  BiliWbi(this._fetchImages, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Future<Map> Function() _fetchImages;
  final DateTime Function() _clock;
  Future<String>? _key;
  DateTime? _expires;

  // Only the first 32 positions are used by the signature.
  static const _order = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
  ];

  static String mixinKey(String imgKey, String subKey) {
    final key = imgKey + subKey;
    if (imgKey.length != 32 || subKey.length != 32) {
      throw const FormatException('Invalid WBI key');
    }
    return String.fromCharCodes(_order.map(key.codeUnitAt));
  }

  static String sign(Map<String, Object> params, String key, int wts) {
    final values = {...params, 'wts': wts}..remove('w_rid');
    final names = values.keys.toList()..sort();
    final ignored = RegExp(r"[!'()*]");
    final query = names
        .map((name) {
          final value = values[name].toString().replaceAll(ignored, '');
          return '${Uri.encodeComponent(name)}=${Uri.encodeComponent(value)}';
        })
        .join('&');
    final digest = md5.convert(utf8.encode(query + key));
    return '$query&w_rid=$digest';
  }

  void invalidate() => _key = null;

  Future<String> _load() async {
    final images = await _fetchImages();
    String extract(String name) =>
        Uri.parse(images[name] as String).pathSegments.last.split('.').first;
    return mixinKey(extract('img_url'), extract('sub_url'));
  }

  Future<String> query(Map<String, Object> params) async {
    final now = _clock();
    if (_key == null || !now.isBefore(_expires!)) {
      _expires = now.add(const Duration(hours: 1));
      _key = _load();
    }
    final pending = _key!;
    try {
      final key = await pending;
      return sign(params, key, _clock().millisecondsSinceEpoch ~/ 1000);
    } catch (_) {
      if (identical(pending, _key)) invalidate();
      rethrow;
    }
  }
}

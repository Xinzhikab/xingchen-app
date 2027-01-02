import 'dart:async';

import 'package:flutter/foundation.dart';

import 'bilibili/bili_auth.dart';
import 'bilibili/bili_models.dart';
import 'douyin/douyin_auth.dart';
import 'live/live_site.dart';
import 'party_source.dart';

/// Only public CDN image paths can leave the metadata layer. Never retain
/// query parameters, fragments, playback headers or the room detail itself.
String publicCover(String raw) {
  if (raw.length > 1024 || RegExp(r'[\s\\\x00-\x1f]').hasMatch(raw)) return '';
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  if (uri == null ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !const {'http', 'https'}.contains(uri.scheme)) {
    return '';
  }
  if (uri.host.endsWith('.hdslb.com')) return biliCover(raw);
  final douyu = uri.host.endsWith('.douyucdn.cn');
  final path = douyu
      ? uri.path.replaceFirst(RegExp(r'/dy[0-9]+$'), '')
      : uri.path;
  if (!RegExp(
        r'^(?:[a-z0-9-]+\.)+(?:huyagame|huya|msstatic|douyucdn|douyu|douyinpic|byteimg|pstatp|douyincdn|douyinstatic|bytedance)\.(?:com|cn)$',
      ).hasMatch(uri.host) ||
      !RegExp(
        r'^/[\w./@~-]+\.(?:jpg|jpeg|png|webp|avif|image)$',
        caseSensitive: false,
      ).hasMatch(path)) {
    return '';
  }
  return 'https://${uri.host}${uri.path}';
}

Map<String, String>? publicCoverHeaders(String url) =>
    Uri.parse(url).host.endsWith('.hdslb.com')
    ? const {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': biliUserAgent,
      }
    : null;

class PartyCovers {
  PartyCovers({this._load});
  static final shared = PartyCovers();
  final Future<String> Function(PartySource)? _load;
  final _entries = <String, ValueNotifier<String>>{};

  static Future<String> _fetch(
    PartySource source,
    BiliAuth? auth,
    DouyinAuth? douyinAuth,
  ) async {
    if (source.isNetwork) return '';
    if (source.video case final video?) {
      if (auth == null) return '';
      final generation = auth.accountGeneration;
      try {
        await auth.ready;
      } on BiliException {
        // A local vault failure must not block public artwork.
      }
      if (auth.accountGeneration != generation) return '';
      final client = auth.service();
      try {
        final detail = await client.detail(bvid: video.bvid);
        return auth.accountGeneration == generation ? detail.cover : '';
      } finally {
        client.close();
      }
    }
    final site = LiveSiteRegistry.defaults(
      douyinLocalHeaders: douyinAuth?.apiHeaders,
    )[source.platform!];
    final room = await site.getRoomDetail(source.roomId!);
    return firstSafe([room.cover, room.userAvatar]);
  }

  static String firstSafe(Iterable<String> urls) =>
      urls.map(publicCover).firstWhere((s) => s.isNotEmpty, orElse: () => '');

  // Multiple parts of one BV share the same /view response and pending fetch.
  ValueNotifier<String> _entry(
    PartySource source, {
    required bool fetch,
    BiliAuth? auth,
    DouyinAuth? douyinAuth,
  }) {
    final key = source.descriptor;
    final existing = _entries[key];
    if (existing != null) return existing;
    final video = source.video;
    final other = video == null
        ? null
        : _entries.entries
              .where((e) => e.key.startsWith('bili://${video.bvid}/'))
              .firstOrNull
              ?.value;
    if (_entries.length >= 48) _entries.remove(_entries.keys.first);
    final entry = _entries[key] = other ?? ValueNotifier('');
    if (other == null && fetch) {
      unawaited(_resolve(source, entry, auth, douyinAuth));
    }
    return entry;
  }

  Future<void> _resolve(
    PartySource source,
    ValueNotifier<String> entry,
    BiliAuth? auth,
    DouyinAuth? douyinAuth,
  ) async {
    try {
      final url = publicCover(
        await (_load?.call(source) ?? _fetch(source, auth, douyinAuth)),
      );
      if (entry.value.isEmpty && _entries.containsValue(entry)) {
        entry.value = url;
      }
    } catch (_) {
      // Leave the default background in place for unavailable artwork.
    }
  }

  void seed(PartySource source, Iterable<String> urls) {
    final url = firstSafe(urls);
    if (url.isNotEmpty) _entry(source, fetch: false).value = url;
  }

  ValueListenable<String> watch(
    PartySource source, {
    BiliAuth? auth,
    DouyinAuth? douyinAuth,
  }) => _entry(source, fetch: true, auth: auth, douyinAuth: douyinAuth);
  String cached(PartySource source) => _entries[source.descriptor]?.value ?? '';
  void clear() => _entries.clear();
}

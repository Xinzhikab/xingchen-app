import 'package:dio/dio.dart';

import 'bilibili_live_site.dart';
import 'douyin_live_site.dart';
import 'douyu_live_site.dart';
import 'huya_live_site.dart';
import 'live_site.dart';

class LiveSiteRegistry {
  LiveSiteRegistry(Iterable<LiveSite> sites)
    : _sites = {for (final site in sites) site.platform: site};
  factory LiveSiteRegistry.defaults({
    Dio? dio,
    Map<String, String> Function(Uri)? localHeaders,
    Map<String, String> Function(Uri)? douyinLocalHeaders,
  }) => LiveSiteRegistry([
    BilibiliLiveSite(dio: dio, localHeaders: localHeaders),
    HuyaLiveSite(dio: dio),
    DouyuLiveSite(dio: dio),
    DouyinLiveSite(dio: dio, localHeaders: douyinLocalHeaders),
  ]);
  final Map<LivePlatform, LiveSite> _sites;
  Iterable<LivePlatform> get platforms => _sites.keys;
  LiveSite operator [](LivePlatform platform) => _sites[platform]!;
}

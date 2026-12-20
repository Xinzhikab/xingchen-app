import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'source_provider.dart';
import 'room_artwork_cache.dart';

typedef SourceV2Post = Future<Map<String, dynamic>> Function(
  String action,
  Map<String, dynamic> body,
);
typedef SourceV2Propose = Future<Map<String, dynamic>> Function(
  String candidateId,
  int selectionVersion,
);

class SourceResource {
  const SourceResource({
    required this.id,
    required this.provider,
    required this.title,
    required this.directory,
    required this.isLive,
    required this.syncOnly,
    this.work,
    this.workTitle,
    this.episodeId,
    this.season,
    this.episode,
    this.priority = 0,
    this.delayMs = 0,
    this.versionTags = '',
    this.unavailable = false,
  });
  final String id;
  final String provider;
  final String title;
  final bool directory;
  final bool isLive;
  final bool syncOnly;
  final String? work, workTitle;
  final String? episodeId, season;
  final int? episode;
  final int priority, delayMs;
  final String versionTags;
  String get sourceLabel => switch (provider) {
    'openlist' => '网盘',
    'kazumi' => 'Kazumi',
    'tvbox' => 'TVBox',
    _ => provider,
  };
  final bool unavailable;
  String get identity => work ?? id;

  factory SourceResource.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    // 本房合成文件由鉴权会话/票据层校验房间归属；这里只放行其ID形状。
    final localSmokeFile =
        json['provider'] == 'local-smoke' &&
        json['directory'] == false &&
        json['isLive'] == false &&
        json['syncOnly'] == false;
    if (id is! String ||
        !(RegExp(
              r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
            ).hasMatch(id) ||
            localSmokeFile && RegExp(r'^[0-9a-f]{64}$').hasMatch(id)) ||
        json['provider'] is! String ||
        json['title'] is! String ||
        json['directory'] is! bool ||
        json['isLive'] is! bool ||
        json['syncOnly'] is! bool) {
      throw const FormatException('Invalid resource');
    }
    // 只保留公开字段，不缓存响应内的路径、URL 或凭据。
    return SourceResource(
      id: id,
      work: json['work'] as String?,
      workTitle: json['workTitle'] as String?,
      episodeId: json['episodeId'] as String?,
      season: json['season'] as String?,
      episode: json['episode'] as int?,
      priority: json['priority'] as int? ?? 0,
      delayMs: json['delayMs'] as int? ?? 0,
      versionTags: json['versionTags'] as String? ?? '',
      provider: json['provider'],
      title: json['title'],
      directory: json['directory'],
      isLive: json['isLive'],
      syncOnly: json['syncOnly'],
    );
  }
}

sealed class SourcePlaybackAuthorization {
  const SourcePlaybackAuthorization();
  factory SourcePlaybackAuthorization.fromJson(
    Map<String, dynamic> json,
    DateTime now,
  ) {
    if (json['mode'] == 'provider-direct') {
      final url = Uri.tryParse(json['url'] is String ? json['url'] : '');
      final refreshAt = json['refreshAt'];
      if (url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          url.fragment.isNotEmpty ||
          refreshAt is! int ||
          refreshAt <= now.millisecondsSinceEpoch ||
          refreshAt > now.millisecondsSinceEpoch + 120000 ||
          refreshAt > 8640000000000000 ||
          !json.containsKey('expiresAt') ||
          json['expiresAt'] != null ||
          json['revocable'] != false) {
        throw const FormatException('Invalid provider authorization');
      }
      return SourceDirectAuthorization.providerDirect(
        url,
        DateTime.fromMillisecondsSinceEpoch(refreshAt),
      );
    }
    if (json['mode'] == 'licensed-public-direct') {
      final url = Uri.tryParse(json['url'] is String ? json['url'] : '');
      if (url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          url.fragment.isNotEmpty ||
          !json.containsKey('expiresAt') ||
          json['expiresAt'] != null ||
          json['revocable'] != false) {
        throw const FormatException('Invalid public authorization');
      }
      return SourcePublicAuthorization(url);
    }
    if (json['mode'] == 'authorized-direct') {
      final url = Uri.tryParse(json['url'] is String ? json['url'] : '');
      final rawExpiry = json['expiresAt'];
      final expiry =
          rawExpiry is int && rawExpiry > 0 && rawExpiry <= 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(rawExpiry)
          : null;
      if (url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          expiry == null ||
          !expiry.isAfter(now) ||
          expiry.difference(now) > const Duration(seconds: 120)) {
        throw const FormatException('Invalid authorization');
      }
      return SourceDirectAuthorization(url, expiry);
    }
    final mode = json['mode'];
    final provider = json['provider'];
    final contentId = json['contentId'];
    if ((mode != 'app-sync' && mode != 'feed-sync') ||
        provider is! String ||
        provider.isEmpty ||
        contentId is! String ||
        contentId.isEmpty ||
        contentId.contains('://')) {
      throw const FormatException('Invalid synchronization');
    }
    return SourceAppAuthorization(provider, contentId, mode == 'feed-sync');
  }
}

/// 仅供当前设备即时播放，禁止序列化、写入片库或传入投票。
class SourceDirectAuthorization extends SourcePlaybackAuthorization {
  const SourceDirectAuthorization(this.url, DateTime this.expiresAt)
    : refreshAt = null,
      revocable = true;

  /// 原始网盘直链：重取时间不代表上游URL到期或服务端可撤回。
  const SourceDirectAuthorization.providerDirect(
    this.url,
    DateTime this.refreshAt,
  ) : expiresAt = null,
      revocable = false;
  final Uri url;
  final DateTime? expiresAt;
  final DateTime? refreshAt;
  final bool revocable;
}

/// 仅由会话层验证绝对同源媒体票据后构造，供当前设备即时播放。
/// 不从通用resolve JSON构造，不携带Bearer，不序列化或持久保存票据URL。
class SourceRoomFileAuthorization extends SourcePlaybackAuthorization {
  const SourceRoomFileAuthorization(this.url, this.expiresAt);
  final Uri url;
  final DateTime expiresAt;
}

/// 已获分发许可的公开资源，不冒充短期私有授权，不宣称可撤回。
class SourcePublicAuthorization extends SourcePlaybackAuthorization {
  const SourcePublicAuthorization(this.url);
  final Uri url;
  bool get revocable => false;
}

class SourceAppAuthorization extends SourcePlaybackAuthorization {
  const SourceAppAuthorization(this.provider, this.contentId, this.feed);
  final String provider;
  final String contentId;
  final bool feed;
}

class SourceV2Controller extends ChangeNotifier {
  SourceV2Controller({
    required this.post,
    this.artworkCache,
    this.artworkAccount,
    this.propose,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;
  final SourceV2Post post;
  final RoomArtworkCache? artworkCache;
  final List<String>? Function()? artworkAccount;
  final SourceV2Propose? propose;
  int? selectionVersion;
  bool _selectionVoteEnabled = false;
  bool _canControl = false;
  int _voteCapabilityEpoch = 0;
  bool get canPropose =>
      enabled &&
      _selectionVoteEnabled &&
      _canControl &&
      propose != null &&
      selectionVersion != null;
  final DateTime Function() now;
  Object? _scope;
  Object? get scopeIdentity => _scope;
  int _epoch = 0;
  bool _disposed = false;
  bool enabled = false;
  bool owner = false;
  bool get manager => owner;
  bool get libraryActivity => false;
  bool get drivePairing => false;
  bool busy = false;
  String code = '';
  String status = '';
  List<SourceResource> _entries = const [];
  Map<String, Map<String, dynamic>> _works = const {};
  Map<String, dynamic>? workInfo(String? uid) =>
      enabled && code.isEmpty && entries.isNotEmpty ? _works[uid] : null;

  // Image.memory keys include the byte buffer identity. Reuse the very same
  // bytes across routes, never across an authorization or catalogue change.
  final _images = <(String, String), Uint8List>{};
  final _reading = <(String, String), Future<Uint8List?>>{};
  int _imageBytes = 0;
  int _artworkRevision = 0;
  int get artworkRevision => _artworkRevision;

  void _resetArtwork() {
    _artworkRevision++;
    _reading.clear();
    _images.clear();
    _imageBytes = 0;
  }

  bool hasArtwork(String work, String slot) {
    final slots = workInfo(work)?['artwork'];
    return !_disposed &&
        slots is List &&
        slots.contains(slot) &&
        (slot == 'poster' ||
            slot == 'backdrop' ||
            RegExp(r'^cast[0-9]$').hasMatch(slot));
  }

  Uint8List? cachedArtwork(String work, String slot) {
    if (!hasArtwork(work, slot)) return null;
    final key = (work, slot);
    final bytes = _images.remove(key);
    if (bytes != null) _images[key] = bytes;
    return bytes;
  }

  void discardArtwork(String work, String slot, Uint8List bytes) {
    final key = (work, slot);
    if (!identical(_images[key], bytes)) return;
    _images.remove(key);
    _imageBytes -= bytes.length;
    final diskKey = RoomArtworkCache.key(
      artworkAccount?.call(),
      work,
      slot,
      workInfo(work),
    );
    if (diskKey != null) {
      unawaited(artworkCache?.remove(diskKey).catchError((Object _) {}));
    }
  }

  Future<Uint8List?> loadArtwork(String work, String slot) {
    if (!hasArtwork(work, slot)) return Future.value();
    final cached = cachedArtwork(work, slot);
    if (cached != null) return Future.value(cached);
    final key = (work, slot);
    final revision = _artworkRevision;
    return _reading.putIfAbsent(key, () async {
      try {
        final cache = artworkCache;
        final diskKey = RoomArtworkCache.key(
          artworkAccount?.call(),
          work,
          slot,
          workInfo(work),
        );
        bool current() =>
            revision == _artworkRevision && hasArtwork(work, slot);
        Uint8List? bytes;
        if (cache != null && diskKey != null) {
          try {
            bytes = await cache.read(diskKey);
          } catch (_) {}
          if (!current()) return null;
        }
        if (bytes == null) {
          final result = await Future.sync(
            () => post('metadata', {'op': 'image', 'work': work, 'slot': slot}),
          );
          final data = result['data'];
          if (!current() ||
              result['success'] != true ||
              data is! String ||
              data.isEmpty ||
              data.length > 2800000) {
            return null;
          }
          bytes = base64Decode(data);
          if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) return null;
          if (cache != null && diskKey != null) {
            try {
              await cache.write(diskKey, bytes);
            } catch (_) {}
            if (!current()) return null;
          }
        }
        _images[key] = bytes;
        _imageBytes += bytes.length;
        while (_imageBytes > 12 * 1024 * 1024 || _images.length > 64) {
          _imageBytes -= _images.remove(_images.keys.first)!.length;
        }
        return bytes;
      } catch (_) {
        return null;
      } finally {
        if (revision == _artworkRevision) _reading.remove(key);
      }
    });
  }

  List<SourceProvider> providers = const [];
  bool providersLoaded = false;
  DateTime? providersUpdatedAt;
  DateTime? _discoveredAt;
  Timer? _expiryTimer;
  int page = 1;
  int total = 0;
  double? latencyMs;

  List<SourceResource> get entries {
    if (_discoveredAt != null &&
        now().difference(_discoveredAt!) >= const Duration(minutes: 10)) {
      return const [];
    }
    return _entries;
  }

  void bind({
    required Object scope,
    required bool enabled,
    required bool owner,
    bool selectionVoteEnabled = false,
    bool canControl = false,
    int? selectionVersion,
  }) {
    final version = selectionVersion != null && selectionVersion >= 0
        ? selectionVersion
        : null;
    final voteChanged =
        _selectionVoteEnabled != selectionVoteEnabled ||
        _canControl != canControl;
    if (voteChanged) {
      _selectionVoteEnabled = selectionVoteEnabled;
      _canControl = canControl;
      _voteCapabilityEpoch++;
      status = '';
    }
    if (_scope == scope && this.enabled == enabled && this.owner == owner) {
      if (this.selectionVersion != version || voteChanged) {
        this.selectionVersion = version;
        notifyListeners();
      }
      return;
    }
    _scope = scope;
    this.enabled = enabled;
    this.owner = owner;
    this.selectionVersion = version;
    _epoch++;
    _clear();
    notifyListeners();
  }

  void _clear() {
    _resetArtwork();
    providersLoaded = false;
    providersUpdatedAt = null;
    providers = const [];
    _expiryTimer?.cancel();
    _works = const {};
    _entries = const [];
    _discoveredAt = null;
    page = 1;
    total = 0;
    latencyMs = null;
    busy = false;
    code = '';
    status = '';
  }

  void _fail(String value) {
    _resetArtwork();
    _expiryTimer?.cancel();
    code =
        const {
          'FORBIDDEN',
          'STALE_REQUEST',
          'STALE_SOURCE',
          'NOT_FOUND',
          'SOURCE_CREDENTIALS_REQUIRED',
          'SOURCE_NOT_CONFIGURED',
          'OPENLIST_NOT_CONFIGURED',
          'SOURCE_UPSTREAM_FAILED',
          'DIRECT_PLAYBACK_UNAVAILABLE',
          'OPENLIST_DIRECT_UNAVAILABLE',
          'OPENLIST_DIRECT_UNVERIFIED',
          'LIMIT_REACHED',
          'INVALID_INPUT',
        }.contains(value)
        ? value
        : 'SOURCE_UPSTREAM_FAILED';
    _entries = const [];
    _discoveredAt = null;
    latencyMs = null;
    total = 0;
    status = '';
  }

  Future<T?> _request<T>(
    String action,
    Map<String, dynamic> body,
    T Function(Map<String, dynamic>) decode,
  ) async {
    if (_disposed || busy) return null;
    if (!enabled ||
        (const {
              'configure',
              'browse',
              'catalog',
              'probe',
              'content',
              'import',
            }.contains(action) &&
            !owner)) {
      _fail(enabled ? 'FORBIDDEN' : 'SOURCE_NOT_CONFIGURED');
      notifyListeners();
      return null;
    }
    final epoch = _epoch;
    busy = true;
    code = '';
    status = '';
    notifyListeners();
    try {
      final response = await post(action, body);
      if (_disposed || epoch != _epoch) return null;
      if (response['success'] != true) {
        _fail(
          response['code'] is String
              ? response['code']
              : 'SOURCE_UPSTREAM_FAILED',
        );
        return null;
      }
      return decode(response);
    } catch (_) {
      if (!_disposed && epoch == _epoch) _fail('SOURCE_UPSTREAM_FAILED');
      return null;
    } finally {
      if (!_disposed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> browse({String? entryId, int page = 1}) async {
    await _request('browse', {
      'entryId': ?entryId,
      'page': page,
      'perPage': 30,
    }, _readEntries);
  }

  Future<void> catalog(String providerId, {String query = ''}) async {
    if (providerId.trim().isEmpty) return;
    await _request('catalog', {
      'providerId': providerId.trim(),
      if (query.trim().isNotEmpty) 'query': query.trim(),
    }, _readEntries);
  }

  Future<void> list() async {
    await _request('list', {}, _readEntries);
  }

  Future<void> loadProviders() async {
    if (busy || _disposed) return;
    providersLoaded = false;
    providersUpdatedAt = null;
    providers = const [];
    await _request('providers', {}, (response) {
      final raw = response['providers'];
      if (raw is! List) throw const FormatException('Invalid providers');
      final next = raw
          .map(
            (item) =>
                SourceProvider.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList(growable: false);
      if (next.map((p) => p.id).toSet().length != next.length) {
        throw const FormatException('Duplicate providers');
      }
      providers = List.unmodifiable(next);
      providersLoaded = true;
      providersUpdatedAt = now();
      return true;
    });
  }

  bool acceptsProvider(SourceProvider provider, String action) =>
      enabled &&
      owner &&
      providers.contains(provider) &&
      provider.permits(action);

  bool allowsProviderAction(String kind, String action) =>
      providers.any((p) => p.kind == kind && acceptsProvider(p, action));

  Future<void> importResource(SourceResource resource) async {
    if (!allowsProviderAction('openlist', 'import') ||
        resource.directory ||
        resource.provider != 'openlist' ||
        !entries.contains(resource)) {
      return;
    }
    await _request('import', {
      'entryIds': [resource.id],
    }, _readEntries);
  }

  Future<bool> configureProvider(
    SourceProvider provider,
    Map<String, String> values,
  ) async {
    if (!acceptsProvider(provider, 'configure')) return false;
    final secrets = <String, String>{
      for (final field in provider.credentialFields)
        if (values[field]?.isNotEmpty == true) field: values[field]!,
    };
    try {
      return await _request(
            'configure',
            {'providerId': provider.id, 'credentials': secrets},
            (response) {
              if (response['configured'] != true ||
                  response['providerId'] != provider.id) {
                throw const FormatException('Invalid configuration');
              }
              status = '配置已提交，请刷新来源状态；尚未探测连通性';
              _entries = const [];
              _expiryTimer?.cancel();
              _discoveredAt = null;
              latencyMs = null;
              total = 0;
              return true;
            },
          ) ??
          false;
    } finally {
      secrets.clear();
    }
  }

  Future<void> providerCatalog(
    SourceProvider provider, {
    String query = '',
  }) async {
    if (!acceptsProvider(provider, 'catalog')) return;
    await catalog(provider.id, query: query);
  }

  Future<void> createContent(SourceProvider provider, String contentId) async {
    if (!acceptsProvider(provider, 'content') ||
        provider.features['contentSync'] != true ||
        contentId.trim().isEmpty) {
      return;
    }
    await _request(
      'content',
      {'providerId': provider.id, 'contentId': contentId.trim()},
      (response) {
        _readEntries({
          'entries': [response['resource']],
        });
        status = '已登记公共内容ID；尚未投票，平台授权由各设备官方App确认';
        return true;
      },
    );
  }

  bool _readEntries(Map<String, dynamic> response) {
    final raw = response['entries'];
    if (raw is! List) throw const FormatException('Invalid entries');
    final parsed = raw
        .map(
          (item) =>
              SourceResource.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList(growable: false);
    final observed = parsed.map((e) => e.work).toSet();
    final missing = <SourceResource>[];
    final works = <String, Map<String, dynamic>>{};
    for (final work in response['works'] ?? []) {
      if (work is! Map || work['uid'] is! String || work['title'] is! String) {
        continue;
      }
      works[work['uid']] = Map.unmodifiable(Map<String, dynamic>.from(work));
      if (!observed.contains(work['uid']) &&
          work['uid'] is String &&
          work['title'] is String) {
        missing.add(
          SourceResource(
            id: work['uid'],
            work: work['uid'],
            title: work['title'],
            provider: 'unavailable',
            directory: false,
            isLive: false,
            syncOnly: false,
            unavailable: true,
          ),
        );
      }
    }
    _resetArtwork();
    _works = Map.unmodifiable(works);
    _entries = List.unmodifiable([...parsed, ...missing]);
    _discoveredAt = now();
    _expiryTimer?.cancel();
    _expiryTimer = Timer(const Duration(minutes: 10), () {
      if (_disposed) return;
      _fail('STALE_SOURCE');
      notifyListeners();
    });
    page = response['page'] is int ? response['page'] : 1;
    total = response['total'] is int ? response['total'] : parsed.length;
    return true;
  }

  Future<void> probe() async {
    if (busy) return;
    latencyMs = null;
    await _request('probe', {}, (response) {
      final latency = response['latencyMs'];
      if (response['reachable'] != true ||
          response['measurement'] != 'openlist-metadata' ||
          latency is! num ||
          !latency.isFinite ||
          latency < 0) {
        throw const FormatException('Invalid measurement');
      }
      latencyMs = latency.toDouble();
      return true;
    });
  }

  Future<bool> configure(
    String platform,
    Map<String, String> credentials,
  ) async {
    final secrets = <String, String>{
      for (final key in ['token', 'cookie', 'grant'])
        if (credentials[key]?.isNotEmpty == true) key: credentials[key]!,
    };
    if (platform.trim().isEmpty || secrets.isEmpty) {
      secrets.clear();
      _fail('INVALID_INPUT');
      notifyListeners();
      return false;
    }
    try {
      return await _request(
            'configure',
            {'platform': platform.trim(), 'credentials': secrets},
            (response) {
              if (response['configured'] != true ||
                  response['platform'] != platform.trim()) {
                throw const FormatException('Invalid configuration');
              }
              _entries = const [];
              _discoveredAt = null;
              _expiryTimer?.cancel();
              page = 1;
              total = 0;
              latencyMs = null;
              status = '配置已提交，尚未探测连通性';
              return true;
            },
          ) ??
          false;
    } finally {
      secrets.clear();
    }
  }

  Future<SourcePlaybackAuthorization?> resolve(String resourceId) => _request(
    'resolve',
    {'resourceId': resourceId},
    (response) => SourcePlaybackAuthorization.fromJson(response, now()),
  );

  /// 只发送不透明资源ID；不resolve、不改观看历史、不启动本机播放器。
  Future<bool> proposeResource(SourceResource resource) async {
    if (_disposed ||
        busy ||
        !canPropose ||
        resource.directory ||
        resource.unavailable ||
        !entries.any((entry) => identical(entry, resource))) {
      return false;
    }
    final epoch = _epoch;
    final voteCapabilityEpoch = _voteCapabilityEpoch;
    busy = true;
    code = '';
    status = '';
    notifyListeners();
    try {
      final result = await propose!(resource.id, selectionVersion!);
      if (_disposed ||
          epoch != _epoch ||
          voteCapabilityEpoch != _voteCapabilityEpoch) {
        return false;
      }
      if (result['success'] != true) {
        _fail(
          result['code'] is String ? result['code'] : 'SOURCE_UPSTREAM_FAILED',
        );
        return false;
      }
      status = '已提交一起看提案，等待房间投票';
      return true;
    } catch (_) {
      if (!_disposed &&
          epoch == _epoch &&
          voteCapabilityEpoch == _voteCapabilityEpoch) {
        _fail('SOURCE_UPSTREAM_FAILED');
      }
      return false;
    } finally {
      if (!_disposed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _clear();
    super.dispose();
  }
}

String sourceV2Message(String code) => switch (code) {
  'FORBIDDEN' => '当前身份无权操作片源',
  'STALE_REQUEST' || 'STALE_SOURCE' || 'NOT_FOUND' => '资源或房间已变化，请重新浏览',
  'SOURCE_CREDENTIALS_REQUIRED' => '请房主在配置页重新提交授权',
  'OPENLIST_NOT_CONFIGURED' => '服务端尚未配置房间网盘',
  'SOURCE_NOT_CONFIGURED' => '当前服务端尚未开放片源能力',
  'DIRECT_PLAYBACK_UNAVAILABLE' => '来源尚不能签发短期播放授权',
  'OPENLIST_DIRECT_UNAVAILABLE' => '网盘暂未提供原始直链，请稍后重试',
  'OPENLIST_DIRECT_UNVERIFIED' => '网盘原始直链未通过服务器验证，请稍后重试',
  'LIMIT_REACHED' => '已达来源限制，请稍后重试',
  'INVALID_INPUT' => '请填写平台标识和至少一项授权凭据',
  _ => '片源请求失败，请重试',
};

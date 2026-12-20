import '../source_v2.dart';

// Only display known categories, never raw responses, filenames or signed URLs.
String _resolveFailure(Object? code) => switch (code) {
  'OPENLIST_SIGNING_NOT_CONFIGURED' ||
  'OPENLIST_PLAYBACK_NOT_CONFIGURED' ||
  'OPENLIST_NOT_CONFIGURED' => '服务器尚未配置网盘播放，请联系管理员',
  'OPENLIST_DIRECT_UNAVAILABLE' => '网盘暂未提供原始直链，请稍后重试',
  'OPENLIST_DIRECT_UNVERIFIED' => '网盘原始直链未通过服务器验证，请稍后重试',
  'OPENLIST_MEDIA_UNSUPPORTED' => '网盘暂不支持此文件格式',
  'OPENLIST_SIGN_INVALID' || 'OPENLIST_SIGN_EXPIRED' => '网盘播放签名无效或已过期',
  'SOURCE_CREDENTIALS_REQUIRED' => '片源需要重新授权，请联系房主',
  'QUARK_DEVICE_LIMIT' => '夸克登录设备数已达上限',
  'STALE_REQUEST' || 'STALE_SOURCE' => '房间或片源已变化，请重新同步',
  'FORBIDDEN' => '当前会话没有播放权限',
  'NOT_FOUND' => '当前片源已不可用',
  'DIRECT_PLAYBACK_UNAVAILABLE' => '片源未提供可用的播放地址',
  _ => '未能获取播放地址，请检查网络或片源',
};

typedef SourceOpen = Future<bool> Function(
  SourcePlaybackAuthorization authorization,
  bool isLive,
  double position,
  bool Function() isCurrent,
);

enum PlaybackRecovery { renew, fallback }

/// Owns authorization attempts, never serializes private URLs or stores history.
class PlayerSourcePlayback {
  PlayerSourcePlayback({
    required this.resolve,
    required this.open,
    required this.stop,
    required this.invalidate,
    this.now = DateTime.now,
    this.roomFileTicket,
    this.suspend,
  });

  final Future<Map<String, dynamic>> Function(String id) resolve;
  final SourceOpen open;
  final void Function() stop;

  /// Detach/pause an already authorized same-room media instance while a new
  /// selectionVersion is independently authorized. Failure must still stop it.
  final void Function()? suspend;
  final void Function() invalidate;
  final DateTime Function() now;
  final Future<SourceRoomFileAuthorization?> Function(String fileId)?
  roomFileTicket;
  Object? _scope;
  String _media = '';
  int? _version;
  int _epoch = 0;
  bool _disposed = false;
  bool _opening = false;
  bool _loaded = false;
  DateTime? _retryAt;
  DateTime? _expiresAt;
  DateTime? _progressSinceRenewal;
  bool _renewed = false;
  bool _manualOnly = false;
  String status = '';
  SourceAppAuthorization? appContent;

  /// 播放页沿用此入口判断拖动时是否应重新取址；provider-direct 使用
  /// refreshAt，并不宣称原始URL届时过期。正常播放不因此中断或定时重开。
  DateTime? get expiresAt => _expiresAt;
  bool get failed => !_opening && !_loaded && (_retryAt != null || _manualOnly);
  bool get canFallback => failed && !_manualOnly;
  bool get ready => _loaded && !_opening;
  bool matchesSelection(Object scope, int? version) =>
      ready && _scope == scope && _version == version;

  PlaybackRecovery recovery() {
    if (_renewed) return PlaybackRecovery.fallback;
    _renewed = true;
    _progressSinceRenewal = null;
    return PlaybackRecovery.renew;
  }

  void noteProgress() {
    if (!ready || !_renewed) return;
    final at = now();
    _progressSinceRenewal ??= at;
    if (at.difference(_progressSinceRenewal!) >= const Duration(seconds: 30)) {
      _renewed = false;
    }
  }

  void interrupted() => _progressSinceRenewal = null;

  void failPlayback() {
    if (_disposed || !ready) return;
    _epoch++;
    _loaded = false;
    _manualOnly = true;
    _expiresAt = null;
    status = '播放中断，点同步重试或切换片源';
    invalidate();
    stop();
  }

  void clear() {
    if (_disposed) return;
    _epoch++;
    invalidate();
    stop();
    _scope = null;
    _media = '';
    _version = null;
    _opening = false;
    _loaded = false;
    _retryAt = null;
    _expiresAt = null;
    _renewed = false;
    _manualOnly = false;
    status = '';
    appContent = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch++;
    invalidate();
  }

  Future<void> sync({
    required Object scope,
    required String mediaId,
    required int? selectionVersion,
    required bool enabled,
    required bool isLive,
    double position = 0,
    double? recoveryPosition,
    bool recover = false,
    bool retry = false,
    Map<String, dynamic>? resolvedVersion,
  }) async {
    if (_disposed) return;
    final valid = enabled && mediaId.isNotEmpty && selectionVersion != null;
    final changed =
        scope != _scope || mediaId != _media || selectionVersion != _version;
    final openingPosition = recover && !changed
        ? recoveryPosition ?? position
        : position;
    final retaining =
        valid &&
        changed &&
        _loaded &&
        scope == _scope &&
        mediaId == _media &&
        suspend != null;
    if (!valid || changed) {
      if (_media.isNotEmpty || _opening || _loaded) {
        _epoch++;
        invalidate();
        if (retaining) {
          suspend!();
        } else {
          stop();
        }
      }
      _scope = scope;
      _media = valid ? mediaId : '';
      _version = valid ? selectionVersion : null;
      _opening = false;
      _loaded = false;
      _retryAt = null;
      _expiresAt = null;
      _renewed = false;
      _manualOnly = false;
      appContent = null;
      status = valid ? '' : '播放授权能力尚未就绪或片源已清除';
    }
    if (!valid ||
        _opening ||
        (_loaded && !recover) ||
        (!retry &&
            (_manualOnly || (_retryAt != null && now().isBefore(_retryAt!))))) {
      return;
    }
    if (_manualOnly && retry) {
      _manualOnly = false;
      _renewed = false;
    }
    final replacing = _loaded || retaining;
    interrupted();
    _opening = true;
    status = '';
    var failure = _resolveFailure(null);
    final attempt = ++_epoch;
    invalidate();
    bool current() => !_disposed && attempt == _epoch;
    try {
      final result =
          resolvedVersion != null && resolvedVersion['resourceId'] == mediaId
          ? resolvedVersion
          : await resolve(mediaId);
      if (!current()) return;
      if (result['success'] != true) {
        failure = _resolveFailure(result['code']);
        _manualOnly = const {
          'FORBIDDEN',
          'STALE_REQUEST',
          'STALE_SOURCE',
          'SOURCE_CREDENTIALS_REQUIRED',
        }.contains(result['code']);
        throw const FormatException('resolve failed');
      }
      failure = '播放授权信息无效或已过期，请重试';
      if (result['mode'] == 'app-sync' || result['mode'] == 'feed-sync') {
        final content = SourcePlaybackAuthorization.fromJson(result, now());
        if (content is! SourceAppAuthorization) {
          throw const FormatException('invalid content');
        }
        appContent = content;
        if (replacing) stop();
        _loaded = true;
        _expiresAt = null;
        _retryAt = null;
        status = '';
        return;
      }
      if (result['mode'] == 'same-origin') {
        if (result['source'] != 'room-file' ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(mediaId) ||
            roomFileTicket == null) {
          throw const FormatException('Room file ticket unavailable');
        }
        final ticket = await roomFileTicket!(mediaId);
        if (!current()) return;
        if (ticket == null) {
          throw const FormatException('Room file ticket rejected');
        }
        if (!ticket.expiresAt.isAfter(now()) ||
            ticket.expiresAt.difference(now()) > const Duration(seconds: 120)) {
          throw const FormatException('Room file ticket expired');
        }
        failure = '已取得播放授权，但播放器未能打开文件';
        final opened = await open(
          ticket,
          isLive,
          !isLive && openingPosition.isFinite
              ? openingPosition.clamp(0, double.infinity)
              : 0,
          current,
        );
        if (!current()) return;
        if (!opened) throw const FormatException('Room file open failed');
        _loaded = true;
        _expiresAt = ticket.expiresAt;
        _retryAt = null;
        status = '';
        return;
      }
      final public = result['mode'] == 'licensed-public-direct';
      if (result['mode'] != 'authorized-direct' &&
          result['mode'] != 'provider-direct' &&
          !public) {
        throw const FormatException('App synchronization adapter unavailable');
      }
      final authorization = SourcePlaybackAuthorization.fromJson(result, now());
      if (authorization is! SourceDirectAuthorization &&
          authorization is! SourcePublicAuthorization) {
        throw const FormatException('invalid mode');
      }
      failure = '已取得播放授权，但播放器未能打开视频';
      final opened = await open(
        authorization,
        isLive,
        !isLive && openingPosition.isFinite
            ? openingPosition.clamp(0, double.infinity)
            : 0,
        current,
      );
      if (!current()) return;
      if (!opened) throw const FormatException('open failed');
      _loaded = true;
      _expiresAt = authorization is SourceDirectAuthorization
          ? authorization.refreshAt ?? authorization.expiresAt
          : null;
      _retryAt = null;
      status = '';
    } catch (_) {
      if (!current()) return;
      if (replacing) stop();
      _loaded = false;
      _expiresAt = null;
      _retryAt = now().add(const Duration(seconds: 5));
      status = failure;
    } finally {
      if (current()) _opening = false;
    }
  }
}

/// Reuse only the same source identity after the caller obtained a fresh grant.
/// URLs/tickets and selection versions are deliberately not reused as grants.
bool canReuseSourcePlayer(String previousKey, String nextKey) {
  if (!previousKey.startsWith('source-v2:') ||
      !nextKey.startsWith('source-v2:')) {
    return false;
  }
  final previousVersion = previousKey.lastIndexOf(':');
  final nextVersion = nextKey.lastIndexOf(':');
  return previousVersion > 'source-v2:'.length &&
      nextVersion > 'source-v2:'.length &&
      previousKey.substring(0, previousVersion) ==
          nextKey.substring(0, nextVersion);
}

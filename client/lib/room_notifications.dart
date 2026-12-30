import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'background_keepalive.dart';

enum RoomNotificationType { member, playback, chat, vote }

@immutable
class RoomNotification {
  const RoomNotification(this.type, this.title, this.body, this.time);

  final RoomNotificationType type;
  final String title;
  final String body;
  final DateTime time;
}

// Never use a raw event, media descriptor or acknowledgement as display text.
final _privateText = RegExp(
  r'//|%2f%2f|www\.|[?&]\w+=|[a-f0-9]{64}|cookie|sessdata|bili_jct|dedeuserid|bearer\s|authorization|password|token\s*[:=]|口令|密码',
  caseSensitive: false,
);

String _display(Object? value, {int limit = 80}) {
  if (value is! String) return '';
  final text = value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), ' ')
      .trim();
  if (_privateText.hasMatch(text)) return '';
  final chars = text.characters;
  return chars.length <= limit ? text : '${chars.take(limit - 1)}…';
}

class RoomNotificationCenter extends ChangeNotifier {
  RoomNotificationCenter({
    required AuthService auth,
    BackgroundKeepAlive? keepAlive,
    MethodChannel? channel,
  }) : _auth = auth,
       _keepAlive = keepAlive ?? BackgroundKeepAlive.platform(),
       _channel =
           channel ?? const MethodChannel('xingchen/background_keepalive') {
    _changes = Listenable.merge([
      auth.signedIn,
      auth.recovering,
      auth.room,
      auth.danmaku,
    ])..addListener(_sync);
    _keepAlive.status.addListener(_statusChanged);
    _foreground = _keepAlive.foreground;
    _sync();
    if (_foreground && _scope == null) _clearSystem();
    unawaited(_loadPreference());
    unawaited(refreshPermission());
  }

  static final instance = RoomNotificationCenter(auth: AuthService.instance);
  static const _preference = 'roomAlertsEnabled';
  final AuthService _auth;
  final BackgroundKeepAlive _keepAlive;
  final MethodChannel _channel;
  late final Listenable _changes;
  final _items = <RoomNotification>[];
  List<RoomNotification> get items => UnmodifiableListView(_items);
  int _unread = 0;
  int get unreadCount => _unread;
  bool? _enabled;
  bool get alertsEnabled => _enabled ?? true;
  bool get supported => _keepAlive.supported;
  bool _permission = false;
  bool get systemEnabled =>
      _permission && _keepAlive.status.value.notificationsEnabled != false;
  bool _disposed = false;
  late bool _foreground;
  int _permissionRevision = 0;
  int _alertId = 0;

  Future<void> _loadPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _enabled != null) return;
      _enabled = prefs.getBool(_preference) ?? true;
      notifyListeners();
    } on Exception {
      // Fail closed for background alerts when preferences are unavailable.
    }
  }

  Future<void> setAlertsEnabled(bool value) async {
    _enabled = value;
    if (!value) _clearSystem();
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setBool(_preference, value);
    } on Exception {
      // The in-memory switch still applies for this session.
    }
  }

  Future<bool> _invoke(String method, [Map<String, Object>? args]) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void _statusChanged() {
    notifyListeners();
    unawaited(refreshPermission());
  }

  Future<void> refreshPermission() async {
    final revision = ++_permissionRevision;
    final allowed = await _invoke('roomAlertsEnabled');
    if (_disposed ||
        revision != _permissionRevision ||
        allowed == _permission) {
      return;
    }
    _permission = allowed;
    notifyListeners();
  }

  Future<void> requestPermission() async {
    await _invoke('requestNotificationPermission');
    if (_disposed) return;
    await _keepAlive.refresh();
    if (!_disposed) await refreshPermission();
  }

  void onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _clearSystem();
      unawaited(refreshPermission());
    } else if (state != AppLifecycleState.inactive) {
      _foreground = false;
    }
  }

  void _clearSystem() => unawaited(_invoke('clearRoomAlerts'));

  void markAllRead() {
    _clearSystem();
    if (_unread == 0) return;
    _unread = 0;
    notifyListeners();
  }

  void clear() {
    _clearSystem();
    _items.clear();
    _unread = 0;
    notifyListeners();
  }

  (String, String, String, Object?)? _scope;
  Set<String>? _members;
  String _title = '';
  bool _playing = false;
  Object? _vote;
  int _sequence = 0;

  void _sync() {
    final room = _auth.room.value;
    final account = _auth.accountScope;
    final me = _auth.username;
    final scope =
        !_auth.signedIn.value || room == null || account == null || me == null
        ? null
        // Primary and backup servers share account storage, but not alerts.
        : (
            account,
            _auth.adminPage?.origin ?? account,
            room.id,
            room.data['generation'],
          );
    if (_scope != scope) {
      _scope = scope;
      _members = null;
      _sequence = 0;
      _title = '';
      _playing = false;
      _vote = null;
      clear();
    }
    if (scope == null || room == null) return;
    if (_auth.recovering.value) {
      _members = null;
      return;
    }

    final members = room.members
        .map((m) => m['username'])
        .whereType<String>()
        .where((name) => name.isNotEmpty && name != me)
        .toSet();
    final previous = _members;
    final p = room.playback;
    final title =
        p['fileId'] == null &&
            p['remote'] == null &&
            p['title'] == null &&
            p['fileName'] == null
        ? ''
        : _display(room.title);
    final vote = room.data['activeVote'];
    final voteId =
        vote is Map && (vote['status'] == null || vote['status'] == 'pending')
        ? vote['voteId'] ?? vote['id'] ?? vote['deadline'] ?? true
        : null;
    final before = _items.firstOrNull;
    if (previous != null) {
      for (final name in members.difference(previous)) {
        _member(name, '加入了房间');
      }
      for (final name in previous.difference(members)) {
        _member(name, '离开了房间');
      }
      final actor =
          p['updatedBy'] ??
          p['selectedBy'] ??
          p['username'] ??
          room.data['ownerUsername'];
      if (actor != me && title.isNotEmpty && title != '房间 ${room.id}') {
        if (_title != title) {
          final label = switch (room.party?.isLive) {
            true => '切换了直播',
            false => '切换了 B 站视频',
            null => p['isLive'] == true ? '切换了直播' : '切换了影片',
          };
          _add(RoomNotificationType.playback, label, title);
        } else if (!_playing && room.isPlaying) {
          _add(RoomNotificationType.playback, '开始播放', title);
        }
      }
      if (voteId != null &&
          voteId != _vote &&
          (vote['initiator'] ?? vote['requestedBy'] ?? vote['username']) !=
              me) {
        _add(RoomNotificationType.vote, '选片投票', '房间发起了新的选片投票');
      }
    }
    _members = members;
    _title = title;
    _playing = room.isPlaying;
    _vote = voteId;

    // AuthService sequences local echoes too. Advance past every message, even
    // filtered ones, and never replay the ring buffer after a clear or rebind.
    for (final message in _auth.danmaku.value) {
      final seq = message['_clientSequence'];
      if (seq is! int || seq <= _sequence) continue;
      _sequence = seq;
      final from = message['username'] ?? message['from'];
      final destination = message['destination'] ?? message['channel'];
      if (previous == null ||
          (message['roomId'] ?? room.id).toString().toUpperCase() != room.id ||
          (destination != null && destination != 'chat') ||
          message['_localEcho'] == true ||
          message['_mine'] == true ||
          from is! String ||
          from == me ||
          from.isEmpty) {
        continue;
      }
      final name = _display(from, limit: 24);
      final text = _display(message['text']);
      _add(
        RoomNotificationType.chat,
        name.isEmpty ? '房间聊天' : '$name 发来消息',
        text.isEmpty ? '收到一条房间消息' : text,
      );
    }
    if (before != _items.firstOrNull) notifyListeners();
  }

  void _member(String raw, String action) {
    final name = _display(raw, limit: 24);
    _add(
      RoomNotificationType.member,
      '成员动态',
      '${name.isEmpty ? "有成员" : name}$action',
    );
  }

  void _add(RoomNotificationType type, String title, String body) {
    _items.insert(0, RoomNotification(type, title, body, DateTime.now()));
    if (_items.length > 50) _items.removeLast();
    if (_unread < _items.length) _unread++;
    if (!_foreground &&
        !_keepAlive.foreground &&
        _enabled == true &&
        systemEnabled) {
      unawaited(
        _invoke('postRoomAlert', {
          'id': _alertId++ % 50,
          'title': title,
          'body': body,
        }),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _changes.removeListener(_sync);
    _keepAlive.status.removeListener(_statusChanged);
    _clearSystem();
    super.dispose();
  }
}

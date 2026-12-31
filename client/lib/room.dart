import 'party_source.dart';

typedef RoomAutoNext = ({String seriesKey, int leadSeconds, String updatedBy});

enum MemberActivity { home, library, source, mine, settings, watching }

String memberActivityLabel(Object? activity) => switch (activity) {
  'home' => '在放映厅',
  'library' => '在逛片库',
  'source' => '在挑片源',
  'mine' => '在看主页',
  'settings' => '在调设置',
  'watching' => '正在观影',
  _ => '在线',
};

String memberLastSeenLabel(Object? lastSeenAt, {required DateTime now}) {
  final seen = lastSeenAt is String ? DateTime.tryParse(lastSeenAt) : null;
  return seen == null ? '离线' : '离线 · ${roomRelativeTime(seen, now)}';
}

String roomRelativeTime(DateTime time, DateTime now) {
  final age = now.difference(time);
  if (age.inMinutes < 1) return '刚刚';
  if (age.inHours < 1) return '${age.inMinutes} 分钟前';
  if (age.inDays < 1) return '${age.inHours} 小时前';
  DateTime day(DateTime t) => DateTime.utc(t.year, t.month, t.day);
  final days = day(now.toLocal()).difference(day(time.toLocal())).inDays;
  return days <= 1 ? '昨天' : '$days 天前';
}

class Room {
  Room._(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String? get name {
    final value = data['name'] ?? data['roomName'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  static Room? parse(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? raw['roomId'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (id.isEmpty) return null;
    return Room._(id, {
      ...Map<String, dynamic>.from(raw),
      if (raw['members'] is List) 'users': raw['members'],
    });
  }

  List<Map> get members {
    final list = data['users'] ?? data['members'];
    return list is List ? list.whereType<Map>().toList() : [];
  }

  List<Map> get offlineMembers {
    final list = data['offlineMembers'];
    if (list is! List || list.isEmpty) return const [];
    final seen = members.map((m) => m['username']).toSet();
    return list.whereType<Map>().where((m) {
      final username = m['username'];
      return username is String &&
          username.trim().isNotEmpty &&
          seen.add(username);
    }).toList();
  }

  String memberRole(Map member) {
    final raw = member['role'];
    final role = raw is String ? raw.toLowerCase() : null;
    if (member['isHost'] == true ||
        member['isOwner'] == true ||
        (member['username'] != null &&
            member['username'] == data['ownerUsername']) ||
        const {'owner', 'host', '房主'}.contains(role)) {
      return '房主';
    }
    if (member['isRoomAdmin'] == true ||
        member['isAdmin'] == true ||
        const {'admin', 'moderator', '管理员'}.contains(role)) {
      return '管理员';
    }
    return '成员';
  }

  // The legacy online array may arrive after the richer roster. Only keep
  // optional metadata for users who are still present in that same room.
  List<Map> _legacyMembers(List incoming) {
    final previous = {
      for (final m in members)
        if (m['username'] is String) m['username']: m,
    };
    return [
      for (final m in incoming.whereType<Map>())
        if (previous[m['username']] case final old?)
          {
            for (final key in [
              'activity',
              'role',
              'isHost',
              'isAdmin',
              'isRoomAdmin',
              'isOwner',
              'name',
              'nickname',
              'avatarUrl',
              'avatarPalette',
              'avatarGlyph',
              'avatarFrameId',
              'chatBubbleId',
            ])
              if (old.containsKey(key)) key: old[key],
            ...m,
          }
        else
          m,
    ];
  }

  bool managesSource(String? user, String capability) {
    final caps = data['capabilities'];
    return user != null &&
        user.isNotEmpty &&
        caps is Map &&
        caps[capability] == true &&
        (data['ownerUsername'] == user ||
            members.any(
              (m) =>
                  m['username'] == user &&
                  (m['isRoomAdmin'] == true || m['isOwner'] == true),
            ));
  }

  Map get playback {
    final p = data['playback'] ?? data['player'];
    return p is Map ? p : const {};
  }

  int get selection =>
      playback['selectionVersion'] ?? data['selectionVersion'] ?? 0;
  late final PartySource? party = PartySource.parse(playback);
  List<Map> get files {
    final target = party;
    if (target != null)
      return [
        ..._catalog.where((f) => !isCurrent(f)),
        {
          'id': playback['fileId'],
          'title': target.title,
          'isLive': target.isLive,
          'party': true,
        },
      ];
    return _catalog;
  }

  List<Map> get _catalog => data['files'] is List
      ? (data['files'] as List).whereType<Map>().toList()
      : [];
  bool isCurrent(Map file) {
    final id = playback['fileId']?.toString();
    return id != null && id.isNotEmpty && file['id']?.toString() == id;
  }

  Map? get currentFile => files.where(isCurrent).firstOrNull;
  String get title {
    if (party case final source?) return source.title;
    final remote = playback['remote'];
    final files = data['files'] ?? data['media'] ?? data['fileList'];
    if (remote is Map && remote['name'] != null) {
      return remote['name'].toString();
    }
    if (files is List && playback['fileId'] != null) {
      for (final file in files.whereType<Map>()) {
        if (isCurrent(file)) {
          return (file['title'] ??
                  file['name'] ??
                  file['originalName'] ??
                  '房间 $id')
              .toString();
        }
      }
    }
    return (playback['title'] ?? playback['fileName'] ?? name ?? '房间 $id')
        .toString();
  }

  bool get isPlaying => (playback['isPlaying'] ?? playback['playing']) == true;

  RoomAutoNext? get autoNext {
    final setting = data['autoNext'];
    if (setting is! Map) return null;
    final key = setting['seriesKey'];
    final seconds = setting['leadSeconds'];
    if (key is! String ||
        key.trim().isEmpty ||
        seconds is! int ||
        seconds < 0 ||
        seconds > 600) {
      return null;
    }
    final by = setting['updatedBy'];
    return (
      seriesKey: key,
      leadSeconds: seconds,
      updatedBy: by is String ? by.trim() : '',
    );
  }

  String get status => isPlaying
      ? '房间正在播放'
      : playback['fileId'] != null || playback['remote'] != null
      ? '已暂停'
      : '已加入房间';

  Room apply(String event, dynamic raw, {required bool envelope}) {
    dynamic value = raw;
    if (envelope) {
      if (raw is! Map ||
          raw['roomId']?.toString().toUpperCase() != id ||
          raw['generation'] != data['generation']) {
        return this;
      }
      value = raw['payload'];
    }
    if (value is Map) {
      final source =
          value['roomId'] ?? (event == 'room-state' ? value['id'] : null);
      if (source != null && source.toString().toUpperCase() != id) return this;
      if (value['generation'] != null &&
          value['generation'] != data['generation']) {
        return this;
      }
    }
    if (event == 'room-state' && value is Map) {
      return Room._(id, {
        ...data,
        ...Map<String, dynamic>.from(value),
        if ((value['users'] is List || value['members'] is List) &&
            !value.containsKey('offlineMembers'))
          'offlineMembers': const [],
        if (value['members'] is List) 'users': value['members'],
        if (value['users'] is List && value['members'] is! List)
          'members': value['users'],
        if (value['player'] is Map && value['playback'] == null)
          'playback': value['player'],
      });
    }
    if (event == 'room-renamed') {
      final name = value is Map ? value['name'] : value;
      if (name is String) return Room._(id, {...data, 'name': name});
    }
    if (event == 'auto-next-updated') {
      final setting = value is Map && value.containsKey('autoNext')
          ? value['autoNext']
          : value;
      if (setting == null || setting is Map) {
        return Room._(id, {...data, 'autoNext': setting});
      }
    }
    if (event == 'users' || event == 'users-list') {
      final users = value is Map ? value['members'] ?? value['users'] : value;
      final offline = value is Map ? value['offlineMembers'] : null;
      if (users is List || offline is List) {
        final online = users is! List
            ? null
            : event == 'users-list'
            ? _legacyMembers(users)
            : users;
        return Room._(id, {
          ...data,
          if (online != null) ...{'users': online, 'members': online},
          if (offline is List) 'offlineMembers': offline,
        });
      }
    }
    if (event == 'selection-vote' && value is Map) {
      return Room._(id, {
        ...data,
        'activeVote': value['type'] == 'vote-decided' ? null : value,
      });
    }
    if (event == 'queue-state' && value is List) {
      return Room._(id, {...data, 'queue': value});
    }
    if ([
          'playback-state',
          'playback-sync',
          'playback-command',
        ].contains(event) &&
        value is Map) {
      if ((value['selectionVersion'] ?? selection) < selection ||
          (value['revision'] ?? 0) < (playback['revision'] ?? 0)) {
        return this;
      }
      if (value['revision'] == playback['revision'] &&
          (value['serverTime'] ?? 0) < (playback['serverTime'] ?? 0)) {
        return this;
      }
      if (party != null &&
          value['fileId'] == playback['fileId'] &&
          value['remote'] == null &&
          (value['selectionVersion'] ?? selection) == selection) {
        value = {
          ...value,
          'selectionVersion': selection,
          'remote': playback['remote'],
        };
      }
      return Room._(id, {...data, 'playback': value});
    }
    return this;
  }
}

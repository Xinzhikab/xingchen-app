typedef Entry = Map<String, dynamic>;
typedef LibraryCall = Future<Entry> Function(Entry);

Entry? parseLibraryEntry(Entry parent, String name, bool directory) {
  final video = RegExp(
    r'\.(mp4|mkv|avi|mov|m4v|webm|ts|flv)$',
    caseSensitive: false,
  );
  if (name.trim() != name ||
      name.isEmpty ||
      name.length > 255 ||
      RegExp(r'[\\/%\x00-\x1f]').hasMatch(name) ||
      (!directory && !video.hasMatch(name))) {
    return null;
  }
  final stem = directory ? name : name.replaceFirst(video, '');
  final type = parent['kind'];
  if (type == 'category' || type == 'MC') {
    if (type == 'category' &&
        directory &&
        RegExp(r'^\[分类\] \S').hasMatch(name)) {
      return {'kind': 'category'};
    }
    final m = RegExp(
      r'^\[(M|MC|TV|TVS|A|AS|V|D)\]\[([1-9]\d{0,14})\](?: [^\s].*)?$',
    ).firstMatch(stem);
    if (m == null || (m[1] != 'M' && (!directory || type == 'MC'))) return null;
    return {'kind': m[1], 'id': m[2]};
  }
  if (type == 'M') return directory ? null : parent;
  if ((type == 'TVS' || type == 'AS') && parent['season'] == null) {
    return directory && RegExp(r'^S\d{2}$').hasMatch(name)
        ? {...parent, 'season': name.substring(1)}
        : null;
  }
  final m = RegExp(r'^S(\d{2})E(\d{2,4})(?:\[[^\[\]]+\])*$').firstMatch(stem);
  if (directory ||
      m == null ||
      int.parse(m[2]!) == 0 ||
      (parent['season'] != null
          ? parent['season'] != m[1]
          : !{'00', '01'}.contains(m[1]))) {
    return null;
  }
  return {...parent, 'season': m[1], 'episode': int.parse(m[2]!)};
}

Future<Entry> scanOnDevice(
  String drive,
  LibraryCall call,
  bool Function() valid,
  void Function(int, int) onProgress,
) async {
  String? token;
  Future<Entry> send(String action, [Entry args = const {}]) async {
    if (!valid()) throw StateError('STALE_REQUEST');
    final data = await call({
      'drive': drive,
      'action': action,
      'scan': ?token,
      ...args,
    });
    if (!valid() || data['success'] != true) {
      throw StateError('SCAN_INTERRUPTED');
    }
    return data;
  }

  final start = await send('scan');
  token = start['scan'] as String;
  final queue = <(String, Entry)>[
    (start['root'] as String, {'kind': 'category'}),
  ];
  var count = 0;
  try {
    for (var i = 0; i < queue.length; i++) {
      final (ref, parent) = queue[i];
      for (var page = 1; ; page++) {
        final result = await send('page', {'folder': ref, 'page': page});
        final uploads = <Entry>[];
        for (final raw in result['items'] as List) {
          final item = raw as Map;
          final child = parseLibraryEntry(parent, item['name'], item['dir']);
          uploads.add({'ref': item['ref'], 'kind': null, ...?child});
          if (child == null) continue;
          if (item['dir'] == true) {
            queue.add((item['ref'] as String, child));
          } else {
            count++;
          }
        }
        await send('stage', {'items': uploads});
        onProgress(i + 1, count);
        if (result['more'] != true) break;
      }
    }
    return await send('commit');
  } catch (_) {
    if (valid()) {
      try {
        await send('abort');
      } catch (_) {}
    }
    rethrow;
  }
}

// 只传递错误类别，原始异常可能包含请求地址、Key 或请求头。
enum TmdbFailure implements Exception {
  upload('已查到 TMDB 资料，上传到房间失败，请重试'),
  denied('TMDB 拒绝当前访问，请检查服务器节点及访问权限'),
  credentials('TMDB 未接受凭据，请核对 Key 或 Token'),
  missing('TMDB 未找到作品，请核对电影或剧集类型和编号'),
  limited('TMDB 请求过于频繁，请稍后重试'),
  unavailable('TMDB 暂时不可用，请稍后重试'),
  network('服务器无法通过代理连接 TMDB，请稍后重试'),
  invalid('TMDB 返回的资料无法读取，请稍后重试'),
  requiredKey('请先在本房保存 TMDB Key 或 Token'),
  unsaved('请先保存新凭据，或清空输入框使用已保存的凭据'),
  stale('房间或凭据已变化，请重新打开页面'),
  unsupported('当前服务器尚未支持 TMDB 查询');

  const TmdbFailure(this.message);
  final String message;
}

Future<List<Entry>> lookupTmdb(
  LibraryCall? call,
  String type, {
  String? id,
  String? query,
}) async {
  if (call == null) throw TmdbFailure.unsupported;
  final result = await call({
    'op': 'lookup',
    'type': type,
    if (id != null) 'id': id else 'query': query,
  });
  if (result['success'] != true) {
    throw switch (result['code']) {
      'SOURCE_CREDENTIALS_REQUIRED' => TmdbFailure.requiredKey,
      'TMDB_ACCESS_DENIED' => TmdbFailure.denied,
      'TMDB_CREDENTIALS' => TmdbFailure.credentials,
      'TMDB_MISSING' => TmdbFailure.missing,
      'TMDB_BUSY' || 'TMDB_LIMITED' => TmdbFailure.limited,
      'TMDB_INVALID' => TmdbFailure.invalid,
      'TMDB_NETWORK' => TmdbFailure.network,
      'FORBIDDEN' || 'STALE_REQUEST' => TmdbFailure.stale,
      'INVALID_INPUT' || 'SOURCE_NOT_CONFIGURED' => TmdbFailure.unsupported,
      _ => TmdbFailure.unavailable,
    };
  }
  if (result['items'] is! List) throw TmdbFailure.invalid;
  return (result['items'] as List).whereType<Entry>().toList();
}

import 'dart:convert';
import 'dart:io';

/// Received messages only. Callers provide an Android no-backup directory;
/// a missing native bridge deliberately leaves history in memory.
class LocalRoomChat {
  LocalRoomChat(this.directory);
  final Future<String?> Function() directory;
  final Map<String, List<Map<String, dynamic>>> _memory = {};
  Future<void> _pending = Future.value();

  static String identity(String server, String account, [String room = '']) =>
      jsonEncode([server, account, room.toUpperCase()]);

  // Opaque file names, never usernames/room IDs or path components from input.
  static String _name(String key) {
    var a = 0x811c9dc5;
    var b = 0x15051505;
    for (final byte in utf8.encode(key)) {
      a = ((a ^ byte) * 0x01000193) & 0xffffffff;
      b = ((b ^ byte) * 33) & 0xffffffff;
    }
    return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}';
  }

  static Map<String, dynamic> safeMessage(Map<String, dynamic> message) {
    final result = <String, dynamic>{};
    for (final key in ['id', 'messageId', 'text', 'from', 'username',
      'displayName', 'timestamp', 'createdAt', 'color', 'channel', 'type']) {
      final value = message[key];
      if (value is! String || value.length > 12000) continue;
      // Never cache URLs (including relative signed media URLs) or credentials.
      if (RegExp(r'https?://|(?:token|password|authorization|cookie|signature|auth_key|secret)\s*[:=]|bearer\s',
          caseSensitive: false).hasMatch(value)) {
        continue;
      }
      result[key] = value;
    }
    if ((message['imageUrl'] ?? '').toString().isNotEmpty &&
        (result['text'] ?? '').toString().isEmpty) {
      result['type'] = 'image';
      result['text'] = '[图片]';
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> read(String key) async {
    await _pending;
    if (_memory.containsKey(key)) return _copy(_memory[key]!);
    try {
      final dir = await directory();
      if (dir != null && dir.isNotEmpty) {
        final raw = jsonDecode(await File('$dir/${_name(key)}.json').readAsString());
        if (raw is Map && raw['scope'] == key && raw['messages'] is List) {
          _memory[key] = (raw['messages'] as List).whereType<Map>().map((m) =>
              safeMessage(Map<String, dynamic>.from(m))).toList();
        }
      }
    } catch (_) { /* Absent/corrupt cache is never a session failure. */ }
    return _copy(_memory[key] ?? []);
  }

  Future<void> write(String key, List<Map<String, dynamic>> messages) {
    final safe = messages.map(safeMessage).where((m) =>
        (m['text'] ?? '').toString().isNotEmpty).toList();
    _memory[key] = _copy(safe.length > 500 ? safe.sublist(safe.length - 500) : safe);
    final encoded = jsonEncode({'scope': key, 'messages': _memory[key]});
    _pending = _pending.then((_) async {
      try {
        final dir = await directory();
        if (dir == null || dir.isEmpty) return;
        await Directory(dir).create(recursive: true);
        final file = File('$dir/${_name(key)}.json');
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(encoded, flush: true);
        if (await file.exists()) await file.delete();
        await temporary.rename(file.path);
      } catch (_) { /* Retain in-memory history on storage/bridge failure. */ }
    });
    return _pending;
  }

  static List<Map<String, dynamic>> _copy(List<Map<String, dynamic>> list) =>
      list.map((m) => Map<String, dynamic>.from(m)).toList();
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;

import 'live_models.dart';
import 'live_socket.dart';

/// Read Tars/JCE fields, including optional fields between the ones we need.
/// All byte slices share the bounded input. Cap nesting and field count too.
class _Tars {
  _Tars(Uint8List input) : data = ByteData.sublistView(input);
  final ByteData data;
  int offset = 0, remaining = 8192;

  int _take(int count) {
    if (count < 0 || count > data.lengthInBytes - offset)
      throw const FormatException();
    final start = offset;
    offset += count;
    return start;
  }

  int _byte() => data.getUint8(_take(1));
  (int, int) _head() {
    if (--remaining < 0) throw const FormatException();
    final b = _byte();
    return (b < 240 ? b >> 4 : _byte(), b & 15);
  }

  int _length() {
    final (tag, type) = _head();
    if (tag != 0 || (type > 2 && type != 12)) throw const FormatException();
    final size = _read(type, 0) as int;
    if (size < 0 || size > data.lengthInBytes - offset)
      throw const FormatException();
    return size;
  }

  Uint8List _bytes(int n) => Uint8List.sublistView(data, _take(n), offset);

  Object? _read(int type, int depth) {
    if (depth > 12) throw const FormatException();
    switch (type) {
      case 0:
        return data.getInt8(_take(1));
      case 1:
        return data.getInt16(_take(2));
      case 2:
        return data.getInt32(_take(4));
      case 3:
        return data.getInt64(_take(8));
      case 4:
        _take(4);
        return null;
      case 5:
        _take(8);
        return null;
      case 6:
        return utf8.decode(_bytes(_byte()));
      case 7:
        return utf8.decode(_bytes(data.getUint32(_take(4))));
      case 8:
      case 9:
        final count = _length() * (type == 8 ? 2 : 1);
        for (var i = 0; i < count; i++) {
          _read(_head().$2, depth + 1);
        }
        return null;
      case 10:
        return fields(depth + 1);
      case 12:
        return 0;
      case 13:
        if (_head() != (0, 0)) throw const FormatException();
        return _bytes(_length());
      default:
        throw const FormatException();
    }
  }

  Map<int, Object?> fields([int depth = 0]) {
    final values = <int, Object?>{};
    while (offset < data.lengthInBytes) {
      final (tag, type) = _head();
      if (type == 11) {
        if (depth == 0) throw const FormatException();
        return values;
      }
      values[tag] = _read(type, depth);
    }
    if (depth != 0) throw const FormatException();
    return values;
  }
}

abstract final class HuyaFrames {
  static const limit = 512 * 1024;
  static Uint8List register(int tid, int sid, int uid) {
    if (tid <= 0 || sid <= 0 || uid <= 0)
      throw const LiveException(LiveError.format);
    // WSUserInfo: lUid, bAnonymous, empty guid/token, lTid, lSid, group defaults.
    List<int> long(int tag, int value) => [
      tag << 4 | 3,
      ...(ByteData(8)..setInt64(0, value)).buffer.asUint8List(),
    ];
    final user = [
      ...long(0, uid),
      0x10,
      1,
      0x26,
      0,
      0x36,
      0,
      ...long(4, tid),
      ...long(5, sid),
      0x6c,
      0x7c,
    ];
    return Uint8List.fromList([0, 1, 0x1d, 0, 0, user.length, ...user]);
  }

  static const heartbeat = [0, 20, 0x1d, 0, 0x0c, 0x2c, 0x36, 0, 0x4c];

  static Iterable<LiveDanmakuMessage> decode(
    List<int> bytes, {
    void Function()? registered,
    void Function()? rejected,
    void Function()? active,
  }) sync* {
    if (bytes.length > limit) return;
    try {
      final command = _Tars(
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      ).fields();
      final body = command[1];
      if (command[0] == 21 || command[0] == 6) {
        active?.call();
        return;
      }
      if (body is! Uint8List) return;
      final push = _Tars(body).fields();
      if (command[0] == 2) {
        if (push[0] == 0) {
          registered?.call();
        } else {
          rejected?.call();
        }
        return;
      }
      if (command[0] != 7 || push[1] is! int) return;
      final message = push[2];
      if (message is! Uint8List) return;
      active?.call();
      if (push[1] != 1400) return;
      final notice = _Tars(message).fields();
      final text = notice[3];
      if (text is! String || text.trim().isEmpty || text.length > 2048) return;
      final format = notice[6];
      final color = format is Map ? format[0] : null;
      final rgb = color is int && color > 0 && color <= 0xffffff
          ? color
          : 0xffffff;
      yield LiveDanmakuMessage(text, color: 0xff000000 | rgb);
    } on FormatException {
      return;
    }
  }
}

class HuyaLiveDanmaku extends LiveSocket {
  HuyaLiveDanmaku(this.resolve, {super.socketFactory});
  final Future<(int, int, int)> Function(CancelToken) resolve;
  @override
  String get origin => 'https://www.huya.com';
  @override
  int get maxFrame => HuyaFrames.limit;
  @override
  Duration get heartbeatInterval => const Duration(seconds: 60);
  @override
  List<int> heartbeat() => HuyaFrames.heartbeat;
  @override
  Future<LiveHandshake> prepare() async {
    final (tid, sid, uid) = await resolve(cancelToken);
    return (
      uri: Uri.parse('wss://cdnws.api.huya.com/'),
      registration: HuyaFrames.register(tid, sid, uid),
    );
  }

  @override
  Iterable<LiveDanmakuMessage> decode(List<int> data) => HuyaFrames.decode(
    data,
    registered: acknowledge,
    rejected: reject,
    active: activity,
  );
}

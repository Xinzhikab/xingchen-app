import 'dart:convert';
import 'dart:typed_data';

import 'live_http.dart';
import 'live_models.dart';
import 'live_socket.dart';

abstract final class DouyuFrames {
  static const limit = 512 * 1024;
  static const _colors = [
    0xffffff,
    0xff0000,
    0x1e87f0,
    0x7ac84b,
    0xff7f00,
    0x9b39f4,
    0xff69b4,
  ];

  static Uint8List packet(String stt) {
    final body = utf8.encode(stt);
    final data = Uint8List(13 + body.length);
    ByteData.sublistView(data)
      ..setUint32(0, data.length - 4, Endian.little)
      ..setUint32(4, data.length - 4, Endian.little)
      ..setUint16(8, 689, Endian.little);
    return data..setAll(12, body);
  }

  static Iterable<LiveDanmakuMessage> decode(
    List<int> bytes, {
    void Function()? login,
    void Function()? rejected,
    void Function()? active,
  }) sync* {
    if (bytes.length > limit) return;
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final view = ByteData.sublistView(data);
    var offset = 0;
    while (data.length - offset >= 13) {
      final size = view.getUint32(offset, Endian.little);
      final end = offset + size + 4;
      if (size < 9 ||
          end > data.length ||
          view.getUint32(offset + 4, Endian.little) != size ||
          view.getUint16(offset + 8, Endian.little) != 690 ||
          view.getUint16(offset + 10, Endian.little) != 0 ||
          data[end - 1] != 0)
        return;
      final start = offset + 12;
      offset = end;
      if (end - start > 65536) continue;
      final fields = <String, String>{};
      try {
        for (final pair
            in utf8.decoder.convert(data, start, end - 1).split('/')) {
          final at = pair.indexOf('@=');
          if (at <= 0) continue;
          final name = pair.substring(0, at);
          if (const {'type', 'txt', 'col'}.contains(name)) {
            fields[name] = pair
                .substring(at + 2)
                .replaceAll('@S', '/')
                .replaceAll('@A', '@');
          }
        }
      } on FormatException {
        continue;
      }
      switch (fields['type']) {
        case 'loginres':
          login?.call();
        case 'error':
          rejected?.call();
          return;
        case 'mrkl':
        case 'keeplive':
          active?.call();
        case 'chatmsg':
          final text = fields['txt'] ?? '';
          if (text.trim().isEmpty || text.length > 2048) continue;
          active?.call();
          final code = int.tryParse(fields['col'] ?? '') ?? 0;
          final rgb = code >= 0 && code < _colors.length
              ? _colors[code]
              : 0xffffff;
          yield LiveDanmakuMessage(text, color: 0xff000000 | rgb);
      }
    }
  }
}

class DouyuLiveDanmaku extends LiveSocket {
  DouyuLiveDanmaku(String id, {super.socketFactory}) : roomId = numericId(id);
  final String roomId;
  @override
  String get origin => 'https://www.douyu.com';
  @override
  int get maxFrame => DouyuFrames.limit;
  @override
  Duration get heartbeatInterval => const Duration(seconds: 45);
  @override
  List<int> heartbeat() => DouyuFrames.packet('type@=mrkl/');
  @override
  Future<LiveHandshake> prepare() async => (
    uri: Uri.parse('wss://danmuproxy.douyu.com:8506/'),
    registration: DouyuFrames.packet('type@=loginreq/roomid@=$roomId/'),
  );

  @override
  Iterable<LiveDanmakuMessage> decode(List<int> data) => DouyuFrames.decode(
    data,
    active: activity,
    rejected: reject,
    login: () {
      if (authenticated) return;
      send(DouyuFrames.packet('type@=joingroup/rid@=$roomId/gid@=-9999/'));
      acknowledge();
    },
  );
}

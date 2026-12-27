import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';

/// Owned by one room and episode. Retain identities across socket reconnects.
class RoomDanmaku {
  final _seen = <String>{};

  DanmakuContentItem? accept(
    Map event,
    String room,
    int selection,
    Object? file,
  ) {
    final raw = event['text'];
    if (raw is! String ||
        raw.trim().isEmpty ||
        raw.trim().length > 100 ||
        event['roomId']?.toString().toUpperCase() != room ||
        (event['selectionVersion'] != null &&
            event['selectionVersion'] != selection) ||
        (event['fileId'] != null && event['fileId'] != file))
      return null;
    final id = event['messageId'] ?? event['danmakuId'] ?? event['id'];
    final sequence = event['_clientSequence'];
    if (event['_alreadyDisplayed'] == true) return null;
    final localSequence = event['_localSequence'];
    final key = id != null && id.toString().isNotEmpty
        ? 'server:' + id.toString()
        : localSequence != null
        ? 'local:' + localSequence.toString()
        : sequence == null
        ? null
        : 'local:' + sequence.toString();
    if (key != null && !_seen.add(key)) return null;
    if (_seen.length > 160) _seen.remove(_seen.first);
    final text = raw.trim();
    if (event['destination'] == 'chat') {
      return DanmakuContentItem(
        text,
        color: Colors.orange,
        isColorful: true,
        // Chat messages should remain visible even when the user hides the
        // optional bottom danmaku lane.
        type: DanmakuItemType.scroll,
        extra: sequence,
      );
    }
    final hex = event['color']?.toString().replaceFirst('#', '') ?? '';
    final rgb = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
    return DanmakuContentItem(
      text,
      type: DanmakuItemType.scroll,
      color: Color(0xff000000 | (rgb ?? 0xffffff)),
      isColorful: rgb != null && rgb != 0xffffff,
      extra: sequence,
    );
  }
}

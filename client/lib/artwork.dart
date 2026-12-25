import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';

class Artwork extends StatefulWidget {
  const Artwork({
    super.key,
    required this.room,
    required this.work,
    required this.slot,
    required this.fallback,
  });
  final Room room;
  final String work, slot;
  final Widget fallback;
  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork> {
  late final image = AuthService.instance.provider(widget.room, 'metadata', {
    'op': 'image',
    'work': widget.work,
    'slot': widget.slot,
  });
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: image,
    builder: (_, snapshot) {
      final raw = snapshot.data?['data'];
      if (raw is! String) return widget.fallback;
      try {
        return Image.memory(
          base64Decode(raw),
          fit: BoxFit.cover,
          cacheWidth: widget.slot == 'poster' ? 342 : 780,
          errorBuilder: (_, _, _) => widget.fallback,
        );
      } catch (_) {
        return widget.fallback;
      }
    },
  );
}

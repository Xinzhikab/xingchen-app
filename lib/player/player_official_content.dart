import 'package:flutter/material.dart';

import '../platform_content_open.dart';
import '../source_v2.dart';

class PlayerOfficialContent extends StatefulWidget {
  const PlayerOfficialContent({
    super.key,
    required this.content,
    required this.opener,
  });
  final SourceAppAuthorization content;
  final OfficialContentOpener opener;

  @override
  State<PlayerOfficialContent> createState() => _PlayerOfficialContentState();
}

class _PlayerOfficialContentState extends State<PlayerOfficialContent> {
  String _message = '';
  bool _opening = false;
  int _request = 0;

  @override
  void didUpdateWidget(PlayerOfficialContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content.provider != widget.content.provider ||
        oldWidget.content.contentId != widget.content.contentId ||
        oldWidget.opener != widget.opener) {
      _request++;
      _message = '';
      _opening = false;
    }
  }

  Future<void> _open() async {
    if (_opening) return;
    final request = ++_request;
    setState(() => _opening = true);
    final result = await widget.opener.open(
      widget.content,
      roomGeneration: widget.opener.roomGeneration,
    );
    if (!mounted || request != _request) return;
    setState(() {
      _opening = false;
      _message = result.message;
    });
  }

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF121216),
    borderRadius: BorderRadius.circular(26),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.content.feed ? '官方内容一起刷' : '官方 App 同步',
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 8),
          SelectableText(
            '内容 ID ${widget.content.contentId}',
            style: const TextStyle(color: Colors.white70),
          ),
          if (widget.content.feed)
            const Text(
              '房间同步内容与控制状态，官方应用需自行确认播放',
              style: TextStyle(color: Colors.white70),
            ),
          if (_message.isNotEmpty)
            Text(_message, style: const TextStyle(color: Colors.white70)),
          FilledButton(
            onPressed: _opening ? null : _open,
            child: Text(_opening ? '正在打开…' : '在官方应用中打开'),
          ),
        ],
      ),
    ),
  );
}

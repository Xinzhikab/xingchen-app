import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';

class RoomChatPanel extends StatefulWidget {
  const RoomChatPanel({super.key, required this.room, required this.auth});
  final Room room;
  final AuthService auth;

  @override
  State<RoomChatPanel> createState() => _RoomChatPanelState();
}

class _RoomChatPanelState extends State<RoomChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.auth.sendDanmaku(widget.room, text, destination: 'chat');
      if (mounted) _input.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Map<String, dynamic>>>(
      valueListenable: widget.auth.danmaku,
      builder: (context, messages, _) {
        final visible = messages
            .where((m) => m['roomId']?.toString() == widget.room.id)
            .toList(growable: false);
        return Column(
          children: [
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('还没有聊天室消息'))
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final message = visible[visible.length - 1 - index];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(message['text']?.toString() ?? ''),
                          subtitle: Text(
                            message['username']?.toString() ?? '房间成员',
                          ),
                        );
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                child: TextField(
                  controller: _input,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: '发送聊天室消息',
                    suffixIcon: IconButton(
                      onPressed: _sending ? null : _send,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/decorations/decoration_controller.dart';
import 'package:xingchen/decorations/decoration_widgets.dart';
import 'package:xingchen/profile/profile_components.dart';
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
  final _pending = <Map<String, dynamic>>[];
  int _sendingCount = 0;
  int _nextPendingId = 0;
  bool get _sending => _sendingCount > 0;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    final local = <String, dynamic>{
      'roomId': widget.room.id,
      'text': text,
      'username': widget.auth.username ?? '我',
      '_pending': true,
      '_localPendingId': ++_nextPendingId,
    };
    setState(() {
      _sendingCount++;
      _pending.add(local);
    });
    try {
      await widget.auth.sendDanmaku(
        widget.room,
        text,
        destination: 'chat',
        localPendingId: local['_localPendingId'],
      );
      if (mounted) setState(() => _pending.remove(local));
    } catch (_) {
      if (mounted) {
        setState(() {
          _pending.remove(local);
          if (_input.text.trim().isEmpty) {
            _input.text = text;
            _input.selection = TextSelection.collapsed(offset: text.length);
          }
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('发送失败，草稿已保留')));
      }
    } finally {
      if (mounted) {
        setState(() => _sendingCount = (_sendingCount - 1).clamp(0, 999));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.auth.danmaku, widget.auth.room]),
      builder: (context, _) {
        final messages = widget.auth.danmaku.value;
        final live = widget.auth.room.value;
        final room =
            live != null &&
                live.id == widget.room.id &&
                live.data['generation'] == widget.room.data['generation']
            ? live
            : widget.room;
        final members = {
          for (final member in [...room.offlineMembers, ...room.members])
            if (member['username'] is String) member['username']: member,
        };
        final received = messages
            .where(
              (m) =>
                  m['roomId']?.toString().toUpperCase() ==
                      widget.room.id.toUpperCase() &&
                  m['destination'] == 'chat',
            )
            .toList(growable: false);
        final visible = [
          ...received,
          ..._pending.where(
            (pending) => !received.any(
              (message) =>
                  message['text'] == pending['text'] &&
                  message['username'] == pending['username'] &&
                  message['_localPendingId'] == pending['_localPendingId'],
            ),
          ),
        ];
        return Column(
          children: [
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.forum_outlined,
                            size: 34,
                            color: colors.outline,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '还没有聊天室消息',
                            style: TextStyle(color: colors.outline),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '和房间成员聊两句吧',
                            style: TextStyle(
                              color: colors.outline,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final message = visible[visible.length - 1 - index];
                        final sender =
                            (message['username'] ??
                                    message['from'] ??
                                    message['sender'] ??
                                    '房间成员')
                                .toString()
                                .trim();
                        final member = sender.isEmpty ? null : members[sender];
                        String? field(Object? value) =>
                            value is String && value.trim().isNotEmpty
                            ? value.trim()
                            : null;
                        int option(String key, int count) {
                          for (final value in [message[key], member?[key]]) {
                            if (value is int && value >= 0 && value < count) {
                              return value;
                            }
                          }
                          return 0;
                        }

                        final name =
                            field(message['nickname']) ??
                            field(member?['nickname']) ??
                            field(member?['displayName']) ??
                            field(sender) ??
                            '房间成员';
                        final mine =
                            widget.auth.username == sender ||
                            (widget.auth.username == null &&
                                message['_mine'] == true);
                        final own = mine
                            ? DecorationScope.maybeOf(context)?.equipped
                            : null;
                        // Explicit null means the sender removed the item. Only
                        // legacy messages and pending echoes need a fallback.
                        String? decoration(String key, String? local) {
                          if (message.containsKey(key)) {
                            return field(message[key]);
                          }
                          if (own != null) return local;
                          return field(member?[key]);
                        }

                        return _ChatBubble(
                          key: ValueKey(
                            message['messageId'] ??
                                message['_clientSequence'] ??
                                '${sender}_${message['text']}_$index',
                          ),
                          sender: name,
                          bubbleId: decoration('chatBubbleId', own?.chatBubble),
                          avatar: DecoratedAvatarFrame(
                            radius: 15,
                            frameIdOverride: decoration(
                              'avatarFrameId',
                              own?.avatarFrame,
                            ),
                            useOwnEquipped: false,
                            fallbackToTheme: false,
                            child: UserAvatar(
                              displayName: name,
                              serverOrigin: widget.auth.adminPage,
                              avatarUrl:
                                  field(message['avatarUrl']) ??
                                  field(member?['avatarUrl']),
                              palette: option(
                                'avatarPalette',
                                profilePalettes.length,
                              ),
                              glyph: option(
                                'avatarGlyph',
                                profileGlyphs.length,
                              ),
                              size: 30,
                            ),
                          ),
                          text: message['text']?.toString() ?? '',
                          mine: mine,
                          colors: colors,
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
                    filled: true,
                    fillColor: colors.surfaceContainerHighest,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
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

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    super.key,
    required this.sender,
    required this.avatar,
    required this.bubbleId,
    required this.text,
    required this.mine,
    required this.colors,
  });
  final String sender;
  final Widget avatar;
  final String? bubbleId;
  final String text;
  final bool mine;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    final bubble = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: DecoratedChatBubble(
        bubbleId: bubbleId,
        isMine: mine,
        defaultTextColor: mine ? colors.onPrimaryContainer : colors.onSurface,
        defaultDecoration: BoxDecoration(
          color: mine ? colors.primaryContainer : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
        ),
        child: Text(text),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine) ...[avatar, const SizedBox(width: 8)],
          Flexible(
            child: Column(
              crossAxisAlignment: mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4, bottom: 3),
                  child: Text(
                    sender,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: colors.outline),
                  ),
                ),
                bubble,
              ],
            ),
          ),
          if (mine) ...[const SizedBox(width: 8), avatar],
        ],
      ),
    );
  }
}

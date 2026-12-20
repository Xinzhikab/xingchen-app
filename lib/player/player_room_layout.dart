import 'package:flutter/material.dart';

/// Room composition independent of media and session state.
class PlayerRoomLayout extends StatefulWidget {
  const PlayerRoomLayout({
    super.key,
    required this.video,
    required this.chat,
    this.aspectRatio = 16 / 9,
    this.vote,
  });

  final Widget video;
  final Widget chat;
  final Widget? vote;
  final double aspectRatio;

  @override
  State<PlayerRoomLayout> createState() => _PlayerRoomLayoutState();
}

class _PlayerRoomLayoutState extends State<PlayerRoomLayout> {
  bool _chatExpanded = true;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= constraints.maxHeight) {
          final ratio = widget.aspectRatio > 0 ? widget.aspectRatio : 16 / 9;
          return Column(
            children: [
              SizedBox(
                height: (constraints.maxWidth / ratio).clamp(
                  0,
                  constraints.maxHeight * 0.6,
                ),
                width: double.infinity,
                child: widget.video,
              ),
              if (widget.vote != null) widget.vote!,
              Expanded(child: widget.chat),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: widget.video),
            IconButton(
              tooltip: _chatExpanded ? '收起聊天' : '展开聊天',
              color: Colors.white,
              onPressed: () => setState(() => _chatExpanded = !_chatExpanded),
              icon: Icon(
                _chatExpanded ? Icons.chevron_right : Icons.chevron_left,
              ),
            ),
            Offstage(
              offstage: !_chatExpanded && widget.vote == null,
              child: SizedBox(
                width: (constraints.maxWidth * 0.3).clamp(160, 360),
                child: Column(
                  children: [
                    if (widget.vote != null)
                      Flexible(flex: 2, child: widget.vote!),
                    Expanded(
                      key: const ValueKey('room-chat'),
                      child: Offstage(
                        offstage: !_chatExpanded,
                        child: widget.chat,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

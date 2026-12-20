import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

bool isCoupleHomeRoom(Map<String, dynamic> room) =>
    (room['type'] ?? room['template']) == 'couple';

class HomeRoomPanel extends StatelessWidget {
  const HomeRoomPanel({
    super.key,
    required this.room,
    required this.members,
    required this.onEnter,
    this.roomEventEnvelopeEnabled = false,
    this.showEnter = true,
  });
  final Map<String, dynamic> room;
  final List<Map<String, dynamic>> members;
  final VoidCallback? onEnter;
  final bool roomEventEnvelopeEnabled;
  final bool showEnter;
  @override
  Widget build(BuildContext context) {
    final couple = isCoupleHomeRoom(room);
    final caps = room['capabilities'];
    final enabled =
        roomEventEnvelopeEnabled &&
        caps is Map &&
        caps['selectionVote'] == true;
    final rawVote = enabled ? room['activeVote'] : null;
    final vote = rawVote is Map ? rawVote : null;
    final announcement = room['marqueeEnabled'] == true
        ? (room['marqueeText'] ?? '').toString().trim()
        : '';
    final roomId = (room['id'] ?? room['roomId'] ?? '').toString();
    final users = members
        .where((m) => m['roomId'] == null || m['roomId'].toString() == roomId)
        .toList();
    if (room.isEmpty) {
      return AppSquircleCard(
        padding: const EdgeInsets.all(14),
        child: Text('尚未进入房间，请从上方选择房间', style: T2.caption),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSquircleCard(
          radius: 22,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: users.isEmpty
                    ? 35
                    : (35 + (users.length.clamp(1, 3) - 1) * 24).toDouble(),
                height: 35,
                child: Stack(
                  children: [
                    if (users.isEmpty)
                      const Icon(Icons.people_outline, size: 30),
                    for (var i = 0; i < users.length && i < 3; i++)
                      Positioned(
                        left: i * 24,
                        child: UserAvatar(
                          displayName:
                              (users[i]['displayName'] ??
                                      users[i]['username'] ??
                                      '')
                                  .toString(),
                          size: 35,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      couple
                          ? (users.isEmpty ? '成员状态暂未同步' : '情侣房')
                          : users.isEmpty
                          ? '成员状态暂未同步'
                          : '${users.length} 人在线',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      announcement.isEmpty ? '暂无可显示的公告' : announcement,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: T2.caption.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!couple) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Text('换片投票', style: T2.titleSmall),
              const Spacer(),
              if (onEnter != null)
                TextButton(onPressed: onEnter, child: const Text('查看投票 ›')),
            ],
          ),
          const SizedBox(height: 8),
          AppSquircleCard(
            radius: 22,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  vote == null
                      ? Icons.how_to_vote_outlined
                      : Icons.ballot_outlined,
                  color: P.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    vote != null
                        ? '本房有换片投票，进入房间查看'
                        : enabled
                        ? '去房间参与换片投票'
                        : '进入房间查看换片方式',
                    style: T2.caption,
                  ),
                ),
                if (vote != null && onEnter != null)
                  TextButton(onPressed: onEnter, child: const Text('去投票')),
              ],
            ),
          ),
        ],
        if (showEnter) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onEnter,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('进入房间'),
          ),
        ],
      ],
    );
  }
}

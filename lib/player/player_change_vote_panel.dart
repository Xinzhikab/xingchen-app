import 'dart:async';

import 'package:flutter/material.dart';

enum PlayerChangeVoteStatus { pending, accepted, rejected, cancelled }

/// Displays the server-owned proposal. Expiry never selects media locally.
class PlayerChangeVotePanel extends StatefulWidget {
  const PlayerChangeVotePanel({
    super.key,
    required this.proposalId,
    required this.title,
    required this.deadline,
    required this.onVote,
    this.status = PlayerChangeVoteStatus.pending,
    this.canVote = true,
    this.voted = false,
    this.compact = false,
    this.now = DateTime.now,
  });

  final String proposalId;
  final String title;
  final DateTime deadline;
  final PlayerChangeVoteStatus status;
  final bool canVote;
  final bool voted;
  final bool compact;
  final DateTime Function() now;
  final Future<void> Function(String proposalId, bool agree) onVote;

  @override
  State<PlayerChangeVotePanel> createState() => _PlayerChangeVotePanelState();
}

class _PlayerChangeVotePanelState extends State<PlayerChangeVotePanel> {
  Timer? _timer;
  bool _sending = false;
  bool _submitted = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(PlayerChangeVotePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.proposalId != widget.proposalId) {
      _request++;
      _sending = false;
      _submitted = false;
      _failed = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _vote(bool agree) async {
    if (_sending ||
        _submitted ||
        widget.voted ||
        !widget.canVote ||
        widget.status != PlayerChangeVoteStatus.pending ||
        !widget.deadline.isAfter(widget.now())) {
      return;
    }
    final request = ++_request;
    final id = widget.proposalId;
    setState(() {
      _sending = true;
      _failed = false;
    });
    try {
      await widget.onVote(id, agree);
      if (!mounted || request != _request) return;
      setState(() => _submitted = true);
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.deadline.difference(widget.now()).inMilliseconds;
    final seconds = (remaining / 1000).ceil().clamp(0, 30);
    final pending = widget.status == PlayerChangeVoteStatus.pending;
    final enabled =
        pending &&
        remaining > 0 &&
        widget.canVote &&
        !widget.voted &&
        !_submitted &&
        !_sending;
    final status = switch (widget.status) {
      PlayerChangeVoteStatus.pending =>
        seconds > 0 ? '剩余 $seconds 秒，未投票到期按同意处理' : '投票已截止，等待房间结果',
      PlayerChangeVoteStatus.accepted => '已通过换片',
      PlayerChangeVoteStatus.rejected => '有人反对，换片已取消',
      PlayerChangeVoteStatus.cancelled => '换片已取消',
    };
    if (widget.compact) {
      return Material(
        color: const Color(0xff191a23),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '换片确认 · ${seconds}s',
                style: const TextStyle(color: Colors.white),
              ),
              if (_failed)
                const Text(
                  '发送失败',
                  style: TextStyle(color: Colors.orangeAccent),
                ),
              if (_submitted || widget.voted || _sending || !enabled)
                Text(
                  _sending
                      ? '发送中'
                      : seconds <= 0
                      ? '等待结果'
                      : widget.voted || _submitted
                      ? '已投票'
                      : '等待投票',
                  style: const TextStyle(color: Colors.white70),
                )
              else ...[
                TextButton(
                  onPressed: () => _vote(false),
                  child: const Text('反对'),
                ),
                FilledButton(
                  onPressed: () => _vote(true),
                  child: const Text('同意'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Material(
      color: const Color(0xFF121216),
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '换片确认',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: 8),
            Text(widget.title, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 8),
            Text(status, style: const TextStyle(color: Colors.white70)),
            if (pending) ...[
              const Text('任一人反对即取消', style: TextStyle(color: Colors.white70)),
              if (_failed)
                const Text(
                  '投票未发送，请重试',
                  style: TextStyle(color: Colors.orangeAccent),
                ),
              if (_sending || _submitted || widget.voted)
                Text(
                  _sending ? '正在发送投票…' : '已投票，等待房间结果',
                  style: const TextStyle(color: Colors.white70),
                ),
              Wrap(
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: enabled ? () => _vote(false) : null,
                    child: const Text('反对'),
                  ),
                  FilledButton(
                    onPressed: enabled ? () => _vote(true) : null,
                    child: const Text('同意'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

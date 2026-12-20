import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

typedef RoomModerationAction = Future<Map<String, dynamic>> Function(
  String action, {
  String? username,
  String? text,
});

class RoomManagementPage extends StatefulWidget {
  const RoomManagementPage({
    super.key,
    required this.scope,
    required this.enabled,
    required this.username,
    required this.room,
    required this.users,
    required this.action,
  });
  final Object scope;
  final bool enabled;
  final String username;
  final Map<String, dynamic> room;
  final List<Map<String, dynamic>> users;
  final RoomModerationAction action;
  @override
  State<RoomManagementPage> createState() => _RoomManagementPageState();
}

class _RoomManagementPageState extends State<RoomManagementPage> {
  final _notice = TextEditingController();
  bool _busy = false;
  bool _confirming = false;
  int _request = 0;
  String? _message;
  bool get _owner =>
      widget.username.isNotEmpty &&
      ((widget.room['ownerUsername'] ?? widget.room['owner']) ==
              widget.username ||
          widget.users.any(
            (u) => u['username'] == widget.username && u['isOwner'] == true,
          ));
  bool get _manager =>
      _owner ||
      widget.users.any(
        (u) => u['username'] == widget.username && u['isRoomAdmin'] == true,
      );
  bool get _allowed => widget.enabled && widget.username.isNotEmpty && _manager;
  @override
  void didUpdateWidget(covariant RoomManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _request++;
      _busy = false;
      _notice.clear();
      _message = null;
    }
    if (!_allowed) {
      _notice.clear();
      _message = null;
    }
  }

  @override
  void dispose() {
    _notice.dispose();
    super.dispose();
  }

  bool _can(String action, Map<String, dynamic> target) {
    if (!_allowed) return false;
    if (action == 'announce') return true;
    final name = target['username'];
    final current = widget.users
        .where((u) => u['username'] == name)
        .firstOrNull;
    if (current == null) return false;
    final owner =
        current['isOwner'] == true ||
        name == (widget.room['ownerUsername'] ?? widget.room['owner']);
    if (name == null || name == widget.username || owner) return false;
    if (action == 'grant' || action == 'revoke') return _owner;
    return _owner || current['isRoomAdmin'] != true;
  }

  Future<void> _run(
    String action, [
    Map<String, dynamic> target = const {},
  ]) async {
    if (_busy || _confirming || !_can(action, target)) return;
    final scope = widget.scope;
    if (const ['kick', 'grant', 'revoke'].contains(action)) {
      setState(() => _confirming = true);
      bool? accepted;
      try {
        accepted = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('确认房间管理操作'),
            content: Text(
              '动作：${{'kick': '移出房间', 'grant': '授予房管', 'revoke': '撤销房管'}[action]}\n目标：${target['username']}\n是否继续？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('确认'),
              ),
            ],
          ),
        );
      } finally {
        if (mounted) setState(() => _confirming = false);
      }
      if (!mounted ||
          accepted != true ||
          scope != widget.scope ||
          !_can(action, target)) {
        return;
      }
    }
    final text = action == 'announce' ? _notice.text.trim() : null;
    final request = ++_request;
    _notice.clear();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await widget.action(
        action,
        username: target['username'] as String?,
        text: text,
      );
      if (!mounted ||
          scope != widget.scope ||
          request != _request ||
          !_allowed) {
        return;
      }
      setState(
        () =>
            _message = response['success'] == true ? '操作已确认' : '操作未成功，请核对权限后重试',
      );
    } catch (_) {
      if (mounted && scope == widget.scope && request == _request && _allowed) {
        setState(() => _message = '操作失败，请重试');
      }
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: P.bg,
    appBar: AppBar(title: Text(_allowed ? '房间管理' : '房间信息')),
    body: ListView(
      padding: const EdgeInsets.all(17),
      children: [
        AppSquircleCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('房间公告', style: T2.titleSmall),
              Text(
                widget.room['marqueeEnabled'] == true &&
                        (widget.room['marqueeText'] ?? '').toString().isNotEmpty
                    ? widget.room['marqueeText'].toString()
                    : '暂无公告',
              ),
              if (_allowed) ...[
                TextField(
                  controller: _notice,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: '公告内容（留空清除）'),
                ),
                FilledButton(
                  onPressed: _busy || _confirming
                      ? null
                      : () => _run('announce'),
                  child: const Text('发布公告'),
                ),
              ],
            ],
          ),
        ),
        if (!_allowed)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('仅本房房主及房管可管理；公告对所有成员可见'),
          ),
        if (_message != null) Text(_message!),
        for (final user in widget.users)
          AppSquircleCard(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (user['displayName'] ?? user['username'] ?? '').toString(),
                  style: T2.rowTitle,
                ),
                Text(
                  user['isOwner'] == true
                      ? '房主'
                      : user['isRoomAdmin'] == true
                      ? '房管'
                      : '成员',
                  style: T2.caption,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final item in [
                      (
                        user['muted'] == true ? 'unmute' : 'mute',
                        user['muted'] == true ? '解除禁言' : '禁言',
                      ),
                      ('kick', '移出房间'),
                      (
                        user['isRoomAdmin'] == true ? 'revoke' : 'grant',
                        user['isRoomAdmin'] == true ? '撤销房管' : '授予房管',
                      ),
                    ])
                      if (_can(item.$1, user))
                        TextButton(
                          onPressed: _busy || _confirming
                              ? null
                              : () => _run(item.$1, user),
                          child: Text(item.$2),
                        ),
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

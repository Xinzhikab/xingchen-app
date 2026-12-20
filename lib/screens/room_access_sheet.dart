import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

typedef RoomAccessAction = Future<Map<String, dynamic>> Function(
    Map<String, dynamic> input);

/// 票据只驻留当前浮层；不持久化、不写日志、不回显服务端原始错误。
class RoomAccessSheet extends StatefulWidget {
  const RoomAccessSheet({super.key, required this.rooms,
    required this.onJoin, required this.onCreate, required this.onShare,
    required this.isOwner, required this.supportsCodes, this.scope, this.onManage});

  final List<Map<String, dynamic>> rooms;
  final RoomAccessAction onJoin;
  final RoomAccessAction onCreate;
  final RoomAccessAction onShare;
  final bool isOwner;
  final bool supportsCodes;
  final Object? scope;
  final VoidCallback? onManage;

  @override
  State<RoomAccessSheet> createState() => _RoomAccessSheetState();
}

class _RoomAccessSheetState extends State<RoomAccessSheet> {
  final _room = TextEditingController();
  final _ticket = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  bool _create = false;
  String _type = 'ordinary';
  String? _error;
  String? _share;

  @override
  void didUpdateWidget(covariant RoomAccessSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        (oldWidget.supportsCodes && !widget.supportsCodes)) {
      _ticket.clear();
      _share = null;
      _create = false;
    }
    if (!widget.isOwner) _share = null;
  }

  @override
  void dispose() {
    _room.dispose();
    _ticket.clear();
    _ticket.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(RoomAccessAction action, Map<String, dynamic> input,
      {bool share = false}) async {
    if (_busy) return;
    final scope = widget.scope;
    setState(() { _busy = true; _error = null; _share = null; });
    try {
      final response = await action(input);
      if (!mounted) return;
      if (response['success'] != true) {
        setState(() => _error = '操作未成功，请核对房号、码类别、有效期和访问权限后重试');
      } else if (share) {
        final code = response['code'];
        final expiresAt = response['expiresAt'];
        if (scope == widget.scope && widget.isOwner && widget.supportsCodes &&
            response['kind'] == 'join' &&
            expiresAt is int && expiresAt > DateTime.now().millisecondsSinceEpoch &&
            code is String && code.isNotEmpty) {
          setState(() => _share = code);
        } else {
          setState(() => _error = '未收到有效分享码，请重试');
        }
      } else {
        _ticket.clear();
        Navigator.of(context).pop(true);
      }
    } catch (_) {
      if (mounted) setState(() => _error = '操作失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
    if (_busy) return;
    if (_create) {
      if (_name.text.trim().isEmpty || _ticket.text.trim().isEmpty) {
        setState(() => _error = '请填写房间名称和建房码');
        return;
      }
      _run(widget.onCreate, {'roomName': _name.text.trim(),
        'roomType': _type, 'inviteCode': _ticket.text.trim()});
    } else {
      if (_room.text.trim().isNotEmpty && _ticket.text.trim().isNotEmpty) {
        setState(() => _error = '房间号与进房码请只填写一项');
        return;
      }
      if (_room.text.trim().isEmpty && _ticket.text.trim().isEmpty) {
        setState(() => _error = '请填写房间号或进房码');
        return;
      }
      _run(widget.onJoin, {'roomId': _room.text.trim().toUpperCase(),
        'inviteCode': _ticket.text.trim()});
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: SafeArea(child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20,
        MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('切换房间', style: T2.sheetTitle),
        if (widget.onManage != null) TextButton(onPressed: _busy ? null : widget.onManage, child: const Text('管理当前房间')),
        const SizedBox(height: 8),
        Text('可见房间由服务器提供，进入时仍需访问校验', style: T2.caption),
        if (!_create) for (final room in widget.rooms)
          ListTile(
            title: Text((room['name'] ?? room['id'] ?? room['roomId'] ?? '').toString()),
            subtitle: Text((room['id'] ?? room['roomId'] ?? '').toString()),
            onTap: _busy ? null : () => _run(widget.onJoin, {
              'roomId': (room['id'] ?? room['roomId'] ?? '').toString(),
              'inviteCode': '',
            }),
          ),
        if (widget.supportsCodes) ...[
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('加入房间')),
              ButtonSegment(value: true, label: Text('建房'))],
            selected: {_create},
            onSelectionChanged: _busy ? null : (v) => setState(() {
              _create = v.single; _ticket.clear(); _error = null; _share = null;
            }),
          ),
        ],
        const SizedBox(height: 12),
        if (_create) ...[
          TextField(controller: _name, enabled: !_busy,
            decoration: const InputDecoration(labelText: '房间名称')),
          const SizedBox(height: 12),
          SegmentedButton<String>(segments: const [
            ButtonSegment(value: 'ordinary', label: Text('普通房')),
            ButtonSegment(value: 'couple', label: Text('情侣房')),
          ], selected: {_type},
            onSelectionChanged: _busy ? null : (v) => setState(() => _type = v.single)),
        ] else
          TextField(controller: _room, enabled: !_busy,
            decoration: const InputDecoration(labelText: '房间号'),
            onSubmitted: (_) => _submit()),
        if (widget.supportsCodes)
          TextField(controller: _ticket, enabled: !_busy,
            obscureText: true, enableSuggestions: false, autocorrect: false,
            decoration: InputDecoration(labelText: _create ? '建房码' : '进房码（与房间号任选其一）'),
            onSubmitted: (_) => _submit()),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Text(_error!, style: T2.caption.copyWith(color: P.onErrorContainer))),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _submit,
          child: Text(_busy ? '处理中…' : (_create ? '创建房间' : '切换'))),
        if (widget.isOwner && widget.supportsCodes) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: _busy ? null : () => _run(widget.onShare, {}, share: true),
            icon: const Icon(Icons.share_outlined), label: const Text('生成一次性进房码')),
          if (_share != null) ...[
            SelectableText(_share!),
            Text('仅分享给受邀者，使用一次后失效；有效期以服务器为准', style: T2.caption),
            TextButton(onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _share!));
            }, child: const Text('复制进房码')),
          ],
        ],
      ]),
    )),
  );
}

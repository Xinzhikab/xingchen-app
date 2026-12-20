import 'package:flutter/material.dart';

import '../library_upload.dart';

String _normalizeKey(String text) =>
    text.trim().replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '');

class TmdbKeyField extends StatefulWidget {
  const TmdbKeyField({
    super.key,
    required this.controller,
    required this.call,
    required this.busy,
    required this.valid,
  });
  final TextEditingController controller;
  final LibraryCall? call;
  final bool busy;
  final bool Function() valid;

  @override
  State<TmdbKeyField> createState() => _TmdbKeyFieldState();
}

class _TmdbKeyFieldState extends State<TmdbKeyField> {
  bool saved = false, pending = false;
  String? error;

  @override
  void initState() {
    super.initState();
    if (widget.call != null) _request('status');
  }

  Future<void> _request(String op) async {
    if (pending || !widget.valid()) return;
    final input = _normalizeKey(widget.controller.text);
    if (op == 'save' && !RegExp(r'^[A-Za-z0-9._~-]{1,4096}$').hasMatch(input)) {
      setState(() => error = '请填写有效格式的 TMDB Key 或 Token');
      return;
    }
    setState(() {
      pending = true;
      error = null;
    });
    try {
      final r = await widget.call!({'op': op, if (op == 'save') 'key': input});
      if (!mounted || !widget.valid()) return;
      if (r['success'] != true || r['configured'] is! bool) {
        error = r['code'] == 'INVALID_INPUT' && op == 'status'
            ? '当前服务器尚不支持保存 TMDB 凭据'
            : '操作失败，请检查房主权限和服务器后重试';
        return;
      }
      saved = r['configured'];
      if (op != 'status') widget.controller.clear();
    } catch (_) {
      error = '操作失败，请检查连接后重试';
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除本房 TMDB 凭据？'),
        content: const Text('已入库的作品会保留。补充新资料时需要重新填写凭据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清除'),
          ),
        ],
      ),
    );
    if (mounted && ok == true && !widget.busy) await _request('clear');
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.busy || pending || !widget.valid();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: widget.controller,
          enabled: !disabled,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'TMDB Key 或 Token',
            helperText: saved
                ? '本房已保存，服务器自动查询。更换后请点更新。'
                : '请先保存到本房，由星辰服务器查询 TMDB。',
            helperMaxLines: 3,
          ),
        ),
        if (widget.call != null)
          Wrap(
            children: [
              TextButton(
                onPressed: disabled ? null : () => _request('save'),
                child: Text(saved ? '更新服务器凭据' : '保存到服务器'),
              ),
              if (saved)
                TextButton(
                  onPressed: disabled ? null : _clear,
                  child: const Text('清除'),
                ),
            ],
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

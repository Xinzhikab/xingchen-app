import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';

enum _Mode { id, invite, create }

class RoomDialog extends StatefulWidget {
  const RoomDialog({super.key});
  @override
  State<RoomDialog> createState() => _RoomDialogState();
}

class _RoomDialogState extends State<RoomDialog> {
  final input = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;
  _Mode mode = _Mode.id;
  bool get create => mode == _Mode.create;
  String get label => switch (mode) {
    _Mode.id => '房间号',
    _Mode.invite => '邀请口令',
    _Mode.create => '房间名称',
  };
  @override
  void dispose() {
    input.dispose();
    password.dispose();
    super.dispose();
  }

  int pasteRequest = 0;

  void clearError(String _) {
    pasteRequest++;
    if (error != null) setState(() => error = null);
  }

  Future<void> pasteInvite() async {
    final request = ++pasteRequest;
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    } catch (_) {
      if (mounted && request == pasteRequest) {
        setState(() => error = '无法读取剪贴板，请手动输入口令');
      }
      return;
    }
    if (!mounted || request != pasteRequest) return;
    if (text == null || text.isEmpty) {
      setState(() => error = '剪贴板里没有口令，请先复制');
      return;
    }
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => error = null);
  }

  Future<void> submit() async {
    pasteRequest++;
    final previous = AuthService.instance.room.value?.id;
    if (busy) return;
    if (input.text.trim().isEmpty) {
      setState(() => error = '请输入$label');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final failure = await AuthService.instance.changeRoom(
      input.text,
      password.text,
      create: create,
      invite: mode == _Mode.invite,
    );
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      busy = false;
      final retained =
          previous != null && AuthService.instance.room.value?.id == previous;
      error = retained ? '$failure\n当前房间仍为 $previous' : failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final switching = !create && AuthService.instance.room.value != null;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          create
              ? '创建房间'
              : switching
              ? '切换房间'
              : '加入房间',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              children: [
                for (final option in _Mode.values)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(['房间号', '口令', '创建'][option.index]),
                    selected: mode == option,
                    onSelected: busy
                        ? null
                        : (_) {
                            if (option != mode) {
                              setState(() {
                                pasteRequest++;
                                mode = option;
                                input.clear();
                                password.clear();
                                error = null;
                              });
                            }
                          },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: input,
              enabled: !busy,
              autofocus: true,
              textInputAction: TextInputAction.next,
              onChanged: clearError,
              decoration: InputDecoration(
                labelText: label,
                suffixIcon: mode == _Mode.invite
                    ? TextButton(
                        onPressed: busy ? null : pasteInvite,
                        child: const Text('粘贴'),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: password,
              enabled: !busy,
              obscureText: true,
              onChanged: clearError,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(labelText: '房间密码（可选）'),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: busy ? null : submit,
            child: Text(
              busy
                  ? '连接中…'
                  : create
                  ? '创建'
                  : switching
                  ? '切换'
                  : '加入',
            ),
          ),
        ],
      ),
    );
  }
}

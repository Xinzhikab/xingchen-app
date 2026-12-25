import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';

enum _Mode { id, invite, create }

class RoomDialog extends StatefulWidget {
  const RoomDialog({super.key, this.startCreating = false});
  final bool startCreating;
  @override
  State<RoomDialog> createState() => _RoomDialogState();
}

class _RoomDialogState extends State<RoomDialog> {
  final input = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;
  late _Mode mode = widget.startCreating && !AuthService.instance.ownsRoom
      ? _Mode.create
      : _Mode.id;
  final creationCode = TextEditingController();
  final customId = TextEditingController();
  bool couple = false;
  bool get create => mode == _Mode.create;
  String get label => switch (mode) {
    _Mode.id => '房间号',
    _Mode.invite => '邀请口令',
    _Mode.create => '房间名称',
  };
  @override
  void dispose() {
    creationCode.dispose();
    customId.dispose();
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
      creationCode: creationCode.text,
      customRoomId: customId.text,
      couple: couple,
      invite: mode == _Mode.invite,
    );
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      busy = false;
      if (create && AuthService.instance.ownsRoom) {
        mode = _Mode.id;
        input.clear();
        password.clear();
        creationCode.clear();
        customId.clear();
      }
      final retained =
          previous != null && AuthService.instance.room.value?.id == previous;
      error = retained ? '$failure\n当前房间仍为 $previous' : failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    final ownedId = auth.ownedRoomId;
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
                  if (option != _Mode.create || !auth.ownsRoom)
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
                                  creationCode.clear();
                                  customId.clear();
                                  couple = false;
                                  error = null;
                                });
                              }
                            },
                    ),
              ],
            ),
            if (mode == _Mode.id &&
                ownedId != null &&
                ownedId != auth.room.value?.id)
              TextButton(
                onPressed: busy
                    ? null
                    : () {
                        input.text = ownedId;
                        password.clear();
                        clearError(ownedId);
                      },
                child: Text('填入我的房号 $ownedId'),
              ),
            const SizedBox(height: 14),
            TextField(
              controller: input,
              maxLength: create ? 80 : null,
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
            if (create) ...[
              TextField(
                controller: creationCode,
                enabled: !busy,
                onChanged: clearError,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '建房码',
                  helperText: '由管理员发放，每个账号限建一间',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: customId,
                enabled: !busy,
                onChanged: clearError,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '自定义房号（可选）',
                  helperText: '留空自动生成，或输入 4–32 位字母和数字',
                  helperMaxLines: 2,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('情侣房间'),
                value: couple,
                onChanged: busy ? null : (v) => setState(() => couple = v),
              ),
            ],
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
                  ? '创建并进入'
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

// Extracted from Kazumi player_item_panel.dart (7f32341, GPLv3).
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'danmaku_destination_sheet.dart';
import 'player_panel_hold.dart';

class DanmakuInput extends StatefulWidget {
  const DanmakuInput({
    super.key,
    required this.enabled,
    required this.acquirePlayerPanelHold,
    required this.send,
  });
  final bool enabled;
  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final Future<void> Function(String, DanmakuDestination) send;
  @override
  State<DanmakuInput> createState() => _DanmakuInputState();
}

class _DanmakuInputState extends State<DanmakuInput> {
  final textFieldFocus = FocusNode();
  final textController = TextEditingController();

  @override
  void dispose() {
    textController.dispose();
    textFieldFocus.dispose();
    super.dispose();
  }

  void _toast({required String message}) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => _danmakuEditBarrier(_danmakuTextField);

  bool submitting = false;
  Future<void> _submitDanmakuText(String message) async {
    if (submitting || !widget.enabled) return;
    submitting = true;
    final hold = widget.acquirePlayerPanelHold();
    try {
      await _send(message);
    } finally {
      hold.release();
      submitting = false;
    }
  }

  Future<void> _send(String message) async {
    textFieldFocus.unfocus();

    if (message.trim().isEmpty) {
      _toast(message: '弹幕内容为空');

      return;
    }

    final destination = await showDanmakuDestinationSheet(context);

    if (!mounted) {
      return;
    }

    if (destination == null) {
      return;
    }

    if (message.length > 100) {
      _toast(message: '弹幕内容过长');
      return;
    }

    try {
      await widget.send(message.trim(), destination);
      if (mounted && textController.text == message) textController.clear();
    } catch (error) {
      if (mounted)
        _toast(
          message: error is StateError && error.message == '未连接'
              ? '未连接，请稍后重试'
              : '弹幕发送失败，请重试',
        );
    }
  }

  Widget _danmakuEditBarrier(Widget child) {
    return ListenableBuilder(
      listenable: textFieldFocus,
      builder: (context, _) => TextFieldTapRegion(
        consumeOutsideTaps: textFieldFocus.hasFocus,
        child: child,
      ),
    );
  }

  Widget get _danmakuTextField {
    return Builder(
      builder: (context) {
        return PlayerPanelHoldFocusRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          child: Container(
            constraints: const BoxConstraints(maxHeight: 33),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextField(
              focusNode: textFieldFocus,
              style: TextStyle(fontSize: 13, color: Colors.white),
              controller: textController,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                enabled: widget.enabled,
                filled: true,
                fillColor: Colors.white38,
                floatingLabelBehavior: FloatingLabelBehavior.never,
                hintText: widget.enabled ? '发个友善的弹幕见证当下' : '已关闭弹幕',
                hintStyle: TextStyle(fontSize: 13, color: Colors.white60),
                alignLabelWithHint: true,
                contentPadding: EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: 12,
                ),
                border: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                ),
                suffixIconConstraints: const BoxConstraints(minWidth: 0),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () {
                        unawaited(_submitDanmakuText(textController.text));
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: widget.enabled
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : Colors.white60,
                        backgroundColor: widget.enabled
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context).disabledColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: const Text('发送'),
                    ),
                  ],
                ),
              ),
              onSubmitted: (msg) {
                unawaited(_submitDanmakuText(msg));
              },
              onTapOutside: (event) {
                // Only a primary press dismisses the composer.
                if ((event.buttons & kPrimaryButton) == 0) {
                  ContextMenuController.removeAny();
                  return;
                }
                textFieldFocus.unfocus();
              },
            ),
          ),
        );
      },
    );
  }
}

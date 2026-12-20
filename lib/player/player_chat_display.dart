import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets.dart';

/// Device-local presentation only. Never stores messages or changes session data.
class ChatDisplayPreferences extends ChangeNotifier {
  bool avatars = true;
  bool nicknames = true;
  bool systemMessages = true;
  final Set<String> _edited = {};
  bool _disposed = false;
  Future<void> _writes = Future<void>.value();

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    if (!_edited.contains('avatars')) {
      avatars = prefs.getBool('chat_display.avatars') ?? true;
    }
    if (!_edited.contains('nicknames')) {
      nicknames = prefs.getBool('chat_display.nicknames') ?? true;
    }
    if (!_edited.contains('system')) {
      systemMessages = prefs.getBool('chat_display.system') ?? true;
    }
    notifyListeners();
  }

  Future<void> _set(String name, bool value) {
    if (_disposed) return Future<void>.value();
    _edited.add(name);
    switch (name) {
      case 'avatars':
        avatars = value;
      case 'nicknames':
        nicknames = value;
      case 'system':
        systemMessages = value;
    }
    notifyListeners();
    final write = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool('chat_display.$name', value)) {
        throw StateError('Chat display preference was not saved');
      }
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> setAvatars(bool value) => _set('avatars', value);
  Future<void> setNicknames(bool value) => _set('nicknames', value);
  Future<void> setSystemMessages(bool value) => _set('system', value);

  static bool isSystem(Map<String, dynamic> message) {
    final type = (message['type'] ?? message['channel'] ?? '').toString().toLowerCase();
    final from =
        (message['from'] ?? message['username'] ?? message['sender'] ?? '')
            .toString()
            .toLowerCase();
    if (const ['system', 'notice', 'announcement'].contains(type)) {
      return true;
    }
    final channel = message['channel'];
    if (channel == 'chat-message' || channel == 'danmaku') return false;
    return from == 'system' || from == 'server';
  }

  bool visible(Map<String, dynamic> message) {
    if (systemMessages || !isSystem(message)) return true;
    // Fail open for actionable/safety notices. Ordinary chat text is never
    // classified from its wording, so a user's content cannot be filtered.
    if (const [
      'action',
      'actions',
      'voteId',
      'permission',
      'required',
    ].any((key) => message[key] != null)) {
      return true;
    }
    final text = (message['text'] ?? message['message'] ?? '').toString();
    return RegExp(
      r'禁言|投票|权限|授权|踢出|移出|封禁|管理员|房主|解散|确认|拒绝|mute|vote|permission|kick|ban|owner',
      caseSensitive: false,
    ).hasMatch(text);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Shared by room settings and the in-chat sheet; no network or room mutation.
class ChatDisplaySettings extends StatelessWidget {
  const ChatDisplaySettings({super.key, required this.preferences});
  final ChatDisplayPreferences preferences;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: preferences,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tile(context, '聊天头像', preferences.avatars, preferences.setAvatars),
        _tile(context, '聊天昵称', preferences.nicknames, preferences.setNicknames),
        _tile(
          context,
          '系统消息',
          preferences.systemMessages,
          preferences.setSystemMessages,
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Text(
            '仅影响本机聊天显示，投票、权限等必要提示始终保留。',
            style: TextStyle(fontSize: 12, color: Color(0xFFAEB5D3)),
          ),
        ),
      ],
    ),
  );

  Widget _tile(
    BuildContext context,
    String title,
    bool value,
    Future<void> Function(bool) change,
  ) {
    Future<void> save(bool next) async {
      try {
        await change(next);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(const SnackBar(content: Text('显示设置未保存，请重试')));
        }
      }
    }

    return ListTile(
      title: Text(
        title,
        style: const TextStyle(color: Color(0xFFE6E9FF), fontSize: 14),
      ),
      onTap: () => save(!value),
      trailing: AppSwitch(value: value, onChanged: save),
    );
  }
}

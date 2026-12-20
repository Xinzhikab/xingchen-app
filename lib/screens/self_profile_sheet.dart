import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'avatar_frame.dart';

/// 仅白名单展示当前本人资料，不复制账号对象或保存身份信息。
class SelfProfileSheet extends StatefulWidget {
  const SelfProfileSheet({super.key});

  @override
  State<SelfProfileSheet> createState() => _SelfProfileSheetState();
}

class _SelfProfileSheetState extends State<SelfProfileSheet> {
  final _session = AppSession.I;
  late final String _server;
  late final String _username;
  bool _invalidated = false;

  @override
  void initState() {
    super.initState();
    _server = _session.baseUrl;
    _username = (_session.me['username'] ?? '').toString();
    _session.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      // 一旦换服、换号或退出，即使随后切回也不复用旧浮层。
      _invalidated |= _session.baseUrl != _server ||
          (_session.me['username'] ?? '').toString() != _username;
    });
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    super.dispose();
  }

  Widget _field(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: T2.caption),
        const SizedBox(height: 5),
        SelectableText(value.trim().isEmpty ? '未填写' : value),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final valid = !_invalidated && _username.isNotEmpty &&
        _session.baseUrl == _server &&
        (_session.me['username'] ?? '').toString() == _username;
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(children: [
              Expanded(child: Text('本人资料', style: T2.sheetTitle)),
              IconButton(
                tooltip: '关闭本人资料',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: valid
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(child: FramedAvatar(child: UserAvatar(
                          displayName: (_session.me['displayName'] ?? _username).toString(),
                          avatarUrl: _session.myAvatarUrl,
                          size: 72,
                        ))),
                        _field('昵称', (_session.me['displayName'] ?? '').toString()),
                        _field('账号', _username),
                        _field('个性签名', (_session.me['signature'] ?? '').toString()),
                      ],
                    )
                  : const Text('登录状态已变化，请关闭后重新查看'),
            ),
          ),
        ],
      ),
    );
  }
}

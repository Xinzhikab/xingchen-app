import 'package:flutter/material.dart';
import '../smoke_config.dart';

/// Read-only help. Opening or leaving this page never starts a session or saves
/// a completion flag, so callers can offer it again at any time.
class GettingStartedPage extends StatefulWidget {
  const GettingStartedPage({super.key});

  @override
  State<GettingStartedPage> createState() => _GettingStartedPageState();
}

class _GettingStartedPageState extends State<GettingStartedPage> {
  static const _steps = [
    (
      title: '连接与入房',
      icon: Icons.meeting_room_outlined,
      instructions: [
        if (kRemoteSmoke)
          '点「填入远程小测地址」，再点「连接」。使用移动数据也能连接，无需 USB 转发。'
        else if (kSmokeBuild)
          '确认电脑已开启 USB 端口转发，点「填入本机小测地址」，再点「连接」。'
        else
          '填写服务器地址，点「连接」。如果连接失败，请先核对地址。',
        '输入账号和密码。想直接进房，可以填上房间号和房间密码，再点「进入」。',
        '登录后也能从入房面板加入房间。房间号和进房码只需填一项。',
      ],
    ),
    (
      title: '片库选片与投票',
      icon: Icons.video_library_outlined,
      instructions: [
        '打开「片库」，在「本房授权片目」里选片。点右上角的放大镜可以搜片名。',
        '点开详情，选「一起看」发起换片投票。其他成员可以在房间里点「换片投票」，选择同意或反对。',
      ],
    ),
    (
      title: '调整聊天显示',
      icon: Icons.chat_bubble_outline,
      instructions: [
        '点「房间聊天」右侧的三个点，选「聊天显示」，就能开关头像、昵称和系统消息。',
        '设置只对这台设备生效。隐藏消息会保留聊天记录，投票和权限提示仍会显示。',
      ],
    ),
    (
      title: '收藏的范围',
      icon: Icons.bookmark_border,
      instructions: [
        '点片名下方的书签收藏，再点一次就能取消。打开「我的」里的「我的收藏」可以查看。',
        '收藏保存在这台设备上。换服务器、换账号或切房后，会显示各自的收藏。',
        '这里只显示当前房间仍有权访问的片目。',
      ],
    ),
  ];

  final _scroll = ScrollController();
  int _index = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    setState(() => _index = index);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _leave() {
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final step = _steps[_index];
    final last = _index == _steps.length - 1;

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _leave),
        title: const Text('新手引导'),
        actions: [
          PopupMenuButton<int>(
            tooltip: '引导目录',
            icon: const Icon(Icons.format_list_numbered),
            initialValue: _index,
            onSelected: _goTo,
            itemBuilder: (_) => [
              for (var i = 0; i < _steps.length; i++)
                CheckedPopupMenuItem<int>(
                  value: i,
                  checked: i == _index,
                  child: Text(_steps[i].title),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('和星辰一起开始', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  const Text('按自己的节奏阅读，随时可以退出或重新打开。'),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: _leave,
                      child: const Text('跳过'),
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text('第 ${_index + 1} / ${_steps.length} 步'),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: (_index + 1) / _steps.length),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              step.icon,
                              size: 36,
                              color: colors.primary,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Semantics(
                            header: true,
                            child: Text(
                              step.title,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          for (final text in step.instructions) ...[
                            const SizedBox(height: 16),
                            Text(
                              text,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.6,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      OutlinedButton(
                        onPressed: _index == 0 ? null : () => _goTo(_index - 1),
                        child: const Text('上一步'),
                      ),
                      FilledButton(
                        onPressed: last ? _leave : () => _goTo(_index + 1),
                        child: Text(last ? '完成' : '下一步'),
                      ),
                      if (last)
                        TextButton(
                          onPressed: () => _goTo(0),
                          child: const Text('重新阅读'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

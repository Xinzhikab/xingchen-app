import 'dart:async';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';

import 'admin_console_service.dart';
import 'auth_service.dart';
import 'decorations/decoration_controller.dart';
import 'sensitive_clipboard.dart';
import 'ui/liquid_glass/controls.dart';
import 'ui/liquid_glass/surfaces.dart';

enum _Section {
  accounts('账号', Icons.people_outline),
  rooms('房间', Icons.meeting_room_outlined),
  invites('邀请码', Icons.confirmation_number_outlined),
  site('站点', Icons.tune_rounded);

  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AdminConsolePage extends StatefulWidget {
  const AdminConsolePage({
    super.key,
    required this.account,
    required this.auth,
    this.service = const AdminConsoleService(),
  });

  final AdminAccount account;
  final AuthService auth;
  final AdminConsoleService service;

  @override
  State<AdminConsolePage> createState() => _AdminConsolePageState();
}

class _AdminConsolePageState extends State<AdminConsolePage>
    with WidgetsBindingObserver {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final AdminAccountMonitor _monitor;
  AdminSession? _session;
  Timer? _expiry;
  DialogRoute<dynamic>? _dialogRoute;
  _Section _section = _Section.accounts;
  bool _accountEnded = false;
  bool _suspended = false;
  int _generation = 0;
  bool _connecting = false;
  bool _working = false;
  AdminError? _connectionError;
  Future<List<AdminUser>?>? _accounts;
  Future<List<AdminRoom>?>? _rooms;
  Future<AdminSiteSettings?>? _site;
  Future<List<AdminFeedback>?>? _feedback;
  AdminInvite? _invite;

  bool get _current =>
      mounted && !_accountEnded && _monitor.current == widget.account;

  @override
  void initState() {
    super.initState();
    _monitor = AdminAccountMonitor(widget.auth)..addListener(_checkAccount);
    WidgetsBinding.instance.addObserver(this);
    _suspended = _isBackground(WidgetsBinding.instance.lifecycleState);
    if (!_suspended) unawaited(_connect(verified: true));
  }

  bool _isBackground(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.paused ||
      state == AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isBackground(state) && !_suspended) {
      _suspended = true;
      final dialog = _dialogRoute;
      _dialogRoute = null;
      if (dialog != null && dialog.isActive) {
        dialog.navigator?.removeRoute(dialog);
      }
      _endSession();
    } else if (state == AppLifecycleState.resumed && _suspended) {
      setState(() => _suspended = false);
      _checkAccount();
      unawaited(_connect());
    }
  }

  void _checkAccount() {
    if (_current || _accountEnded) return;
    setState(() => _accountEnded = true);
    _endSession();
  }

  bool _active(int generation) =>
      mounted && generation == _generation && !_suspended && _current;

  Future<void> _connect({bool verified = false}) async {
    if (!_current || _suspended || _connecting || _session != null) return;
    final generation = ++_generation;
    final account = widget.account;
    final service = widget.service;
    setState(() {
      _connecting = true;
      _connectionError = null;
    });
    try {
      // Settings checks eligibility for the initial visit only.
      final eligible = verified || await service.isEligible(account);
      if (!eligible) {
        throw AdminError.forbidden;
      }
      if (!_active(generation)) return;
      final session = await service.open(account);
      if (!_active(generation)) {
        unawaited(session.revoke());
        return;
      }
      final remaining = session.expiresAt.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        unawaited(session.revoke());
        throw AdminError.forbidden;
      }
      setState(() => _session = session);
      _expiry = Timer(remaining, () => _endSession(AdminError.forbidden));
      _refresh();
    } on AdminError catch (error) {
      if (_active(generation)) setState(() => _connectionError = error);
    } finally {
      if (_active(generation)) setState(() => _connecting = false);
    }
  }

  void _endSession([AdminError? error]) {
    _generation++;
    final session = _session;
    _expiry?.cancel();
    _messenger.currentState?.removeCurrentSnackBar();
    final dialog = _dialogRoute;
    if (dialog != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (dialog.isActive) dialog.navigator?.removeRoute(dialog);
      });
    }
    setState(() {
      _session = null;
      _accounts = null;
      _rooms = null;
      _site = null;
      _feedback = null;
      _invite = null;
      _connectionError = error;
      _connecting = false;
      _working = false;
    });
    if (session != null) unawaited(session.revoke());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _monitor.dispose();
    _expiry?.cancel();
    final session = _session;
    _session = null;
    _invite = null;
    if (session != null) unawaited(session.revoke());
    super.dispose();
  }

  bool _owns(AdminSession session) => _current && identical(_session, session);

  Future<T?> _read<T>(
    AdminSession session,
    Future<T> Function() read, {
    bool optional = false,
  }) async {
    try {
      final result = await read();
      return _owns(session) ? result : null;
    } on AdminError catch (error) {
      if (_owns(session) && !optional && error == AdminError.forbidden) {
        _endSession(error);
      }
      return null;
    }
  }

  void _refresh() {
    final session = _session;
    if (session == null || !_owns(session) || _working) return;
    setState(() {
      _accounts = _read(session, session.accounts);
      _rooms = _read(session, session.rooms);
      _site = _read(session, session.siteSettings);
      _feedback = _read(session, session.feedback, optional: true);
    });
  }

  Future<void> _run(
    AdminSession session,
    Future<void> Function() action,
    String success, {
    VoidCallback? reload,
  }) async {
    if (!_owns(session) || _working) return;
    setState(() => _working = true);
    try {
      await action();
      if (!_owns(session)) return;
      if (reload != null) {
        setState(() {
          reload();
        });
      }
      _notice(success);
    } on AdminError catch (error) {
      if (!_owns(session)) return;
      if (error == AdminError.forbidden) {
        _endSession(error);
      } else {
        _notice('操作未完成，请检查网络或稍后重试');
      }
    } finally {
      if (_owns(session)) setState(() => _working = false);
    }
  }

  void _notice(String message) {
    final messenger = _messenger.currentState;
    messenger?.removeCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<T?> _showDialog<T>(WidgetBuilder builder) async {
    if (!_current || _dialogRoute != null) return null;
    final navigator = Navigator.of(context);
    final route = DialogRoute<T>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: _monitor,
        builder: (context, _) => _current && _session != null
            ? GlassDialogFrame(child: Builder(builder: builder))
            : const SizedBox(),
      ),
    );
    _dialogRoute = route;
    try {
      return await navigator.push(route);
    } finally {
      if (identical(_dialogRoute, route)) _dialogRoute = null;
    }
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await _showDialog<bool>(
        (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _grant(AdminSession session, AdminUser user) async {
    final delta = await _showDialog<int>((context) => _GrantDialog(user));
    if (delta == null || !_owns(session)) return;
    await _run(
      session,
      () => session.grantStardust(username: user.username, delta: delta),
      '已向 ${user.username} 发放 $delta 星尘',
      reload: () {
        _accounts = _read(session, session.accounts);
        if (user.username == session.username) {
          unawaited(DecorationScope.maybeOf(context)?.refreshWallet());
        }
      },
    );
  }

  Future<void> _ban(AdminSession session, AdminUser user) async {
    if (user.username == session.username ||
        !await _confirm('封禁账号', '确定封禁「${user.username}」吗？', '确认封禁')) {
      return;
    }
    await _run(
      session,
      () => session.ban(user.username),
      '账号已封禁',
      reload: () => _accounts = _read(session, session.accounts),
    );
  }

  Future<void> _delete(AdminSession session, AdminRoom room) async {
    if (room.isLobby ||
        !await _confirm('删除房间', '确定删除房间「${room.id}」吗？此操作无法撤销。', '确认删除')) {
      return;
    }
    await _run(
      session,
      () => session.deleteRoom(room.id),
      '房间已删除',
      reload: () => _rooms = _read(session, session.rooms),
    );
  }

  Future<void> _changeLimit(AdminSession session, AdminRoom room) async {
    final limit = await _showDialog<int>((_) => _RoomLimitDialog(room: room));
    if (limit == null) return;
    await _run(
      session,
      () => session.setRoomLimit(room.id, limit),
      '房间人数上限已更新',
      reload: () => _rooms = _read(session, session.rooms),
    );
  }

  Future<void> _generate(AdminSession session, AdminInviteKind kind) =>
      _run(session, () async {
        final invite = await session.generateInvite(kind);
        if (_owns(session)) setState(() => _invite = invite);
      }, '邀请码已生成');

  Future<void> _copyInvite(AdminSession session, AdminInvite invite) async {
    if (!_owns(session) || !identical(_invite, invite)) return;
    try {
      await copySensitiveText(invite.code);
      if (_owns(session)) _notice('邀请码已复制');
    } catch (_) {
      if (_owns(session)) _notice('复制失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final session = _current ? _session : null;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: colors.surfaceContainerLow,
        appBar: AppBar(
          backgroundColor: colors.surfaceContainerLow,
          title: const Text('服务器管理后台'),
          actions: [
            if (session != null)
              IconButton(
                tooltip: '刷新',
                onPressed: _working ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: _suspended
              ? const SizedBox.shrink()
              : session == null
              ? _sessionStatus()
              : _console(session),
        ),
      ),
    );
  }

  Widget _sessionStatus() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: _AdminCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_connecting && _current) ...[
              const LoadingIndicator(size: 40),
              const SizedBox(height: 16),
              const Text('正在验证管理员会话'),
            ] else if (!_current) ...[
              const Text('登录账号已变化，管理会话已关闭。'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('返回设置'),
              ),
            ] else ...[
              Text(
                _connectionError == AdminError.forbidden
                    ? '管理员权限已失效或会话已过期。'
                    : '无法连接管理后台，请检查网络后重试。',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _connect, child: const Text('重试')),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _console(AdminSession session) => Center(
    key: ObjectKey(session),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: GlassSurface(
              radius: 20,
              child: Material(
                type: MaterialType.transparency,
                child: Row(
                  children: [
                    for (final section in _Section.values)
                      Expanded(
                        child: Tooltip(
                          message: section.label,
                          child: Semantics(
                            selected: _section == section,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 56),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                backgroundColor: _section == section
                                    ? Theme.of(context)
                                          .colorScheme
                                          .secondaryContainer
                                    : Colors.transparent,
                                foregroundColor: _section == section
                                    ? Theme.of(context)
                                          .colorScheme
                                          .onSecondaryContainer
                                    : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: () =>
                                  setState(() => _section = section),
                              child: Column(
                                children: [
                                  Icon(section.icon, size: 19),
                                  const SizedBox(height: 4),
                                  Text(
                                    section.label,
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _section.index,
              children: [
                _sectionList([
                  _heading('账号管理', '待审批账号优先显示'),
                  _data(
                    _accounts,
                    (accounts) => _accountCards(session, accounts),
                  ),
                ]),
                _sectionList([
                  _heading('房间管理', '查看房间在线情况并调整人数上限'),
                  _data(_rooms, (rooms) => _roomCards(session, rooms)),
                ]),
                _sectionList([
                  _heading('邀请码', '一次使用、7 天有效。请仅分享给受邀人。'),
                  ..._inviteCards(session),
                ]),
                _sectionList([
                  _heading('站点设置', '管理全站公告与维护模式'),
                  _data(
                    _site,
                    (settings) => _SiteEditor(
                      key: ObjectKey(settings),
                      settings: settings,
                      enabled: !_working,
                      onSave: (notice, maintenance) => _run(
                        session,
                        () => session.saveSiteSettings(notice, maintenance),
                        '站点设置已保存',
                      ),
                    ),
                  ),
                  _feedbackCard(),
                ]),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _sectionList(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    children: children,
  );

  Widget _heading(String title, String subtitle) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _data<T>(Future<T?>? future, Widget Function(T) builder) =>
      FutureBuilder<T?>(
        future: future,
        builder: (_, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _AdminCard(child: LinearProgressIndicator());
          }
          final data = snapshot.data;
          return data == null
              ? const _AdminCard(child: Text('加载失败，请点击右上角刷新。'))
              : builder(data);
        },
      );

  Color get _green => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF73E7BA)
      : const Color(0xFF006346);
  Color get _amber => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFFFFCE81)
      : const Color(0xFF854200);
  Color get _blue => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFFA7CAFF)
      : const Color(0xFF214FAB);

  Widget _accountCards(AdminSession session, List<AdminUser> users) {
    final pending = users.where((u) => u.status == 'pending').length;
    final active = users.where((u) => u.status == 'active').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _badge('总账号 ${users.length}', _blue),
            _badge('待审批 $pending', _amber),
            _badge('正常 $active', _green),
          ],
        ),
        const SizedBox(height: 12),
        if (users.isEmpty) const _AdminCard(child: Text('暂无账号')),
        for (final user in users) _accountCard(session, user),
      ],
    );
  }

  Widget _accountCard(AdminSession session, AdminUser user) {
    final colors = Theme.of(context).colorScheme;
    final self = user.username == session.username;
    final (label, tone) = switch (user.status) {
      'pending' => ('待审批', _amber),
      'active' => ('正常', _green),
      'banned' => ('已封禁', colors.error),
      _ => ('状态未知', colors.onSurfaceVariant),
    };
    final accent = self ? _blue : tone;
    return _AdminCard(
      key: ValueKey(user.username),
      child: Row(
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 20,
              backgroundColor: accent.withValues(alpha: .13),
              foregroundColor: accent,
              child: Text(
                user.username.characters.first.toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _rowTitle(user.username),
                Text(
                  '${user.stardust} 星尘 · 连签 ${user.checkInStreak} 天',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _badge(label, tone),
                    if (self) _badge('当前管理员', _blue),
                  ],
                ),
              ],
            ),
          ),
          if (user.status == 'pending' || user.status == 'active')
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                children: [
                  if (user.status == 'active')
                    FilledButton.tonal(
                      onPressed: _working ? null : () => _grant(session, user),
                      child: const Text('发星尘'),
                    ),
                  if (user.status == 'pending')
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(52, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: _working
                          ? null
                          : () => _run(
                              session,
                              () => session.approve(user.username),
                              '账号已通过',
                              reload: () =>
                                  _accounts = _read(session, session.accounts),
                            ),
                      child: const Text('通过'),
                    ),
                  if (!self) _danger('封禁', () => _ban(session, user)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _danger(String label, VoidCallback onPressed) {
    final error = Theme.of(context).colorScheme.error;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: error,
        backgroundColor: error.withValues(alpha: .07),
        side: BorderSide(color: error.withValues(alpha: .28)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(52, 36),
      ),
      onPressed: _working ? null : onPressed,
      child: Text(label),
    );
  }

  Widget _roomCards(AdminSession session, List<AdminRoom> rooms) =>
      rooms.isEmpty
      ? const _AdminCard(child: Text('暂无房间'))
      : Column(
          children: [
            for (final room in rooms)
              _AdminCard(
                key: ValueKey(room.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _rowTitle(room.name ?? (room.isLobby ? '大厅' : '未命名房间')),
                        _badge('房号 ${room.id}', _blue, monospace: true),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DefaultTextStyle(
                      style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (room.isLobby)
                            const Text('系统保留大厅')
                          else if (room.owner != null)
                            Text('房主 ${room.owner}'),
                          if (room.occupancy case final text?) Text(text),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      children: [
                        if (!room.isLobby)
                          _danger('删除房间', () => _delete(session, room)),
                        FilledButton(
                          onPressed: _working
                              ? null
                              : () => _changeLimit(session, room),
                          child: const Text('修改上限'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        );

  List<Widget> _inviteCards(AdminSession session) => [
    _AdminCard(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonal(
            onPressed: _working
                ? null
                : () => _generate(session, AdminInviteKind.register),
            child: const Text('生成注册码（免审批开通）'),
          ),
          FilledButton.tonal(
            onPressed: _working
                ? null
                : () => _generate(session, AdminInviteKind.create),
            child: const Text('生成建房码'),
          ),
        ],
      ),
    ),
    if (_invite case final AdminInvite invite)
      _AdminCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _rowTitle(invite.kind == AdminInviteKind.register ? '注册码' : '建房码'),
            const SizedBox(height: 8),
            Text(invite.code, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('过期时间 ${_formatExpiry(context, invite.expiresAt)}'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _copyInvite(session, invite),
              icon: const Icon(Icons.copy_rounded),
              label: const Text('复制邀请码'),
            ),
          ],
        ),
      ),
  ];

  Widget _feedbackCard() => FutureBuilder<List<AdminFeedback>?>(
    future: _feedback,
    builder: (_, snapshot) {
      final items = snapshot.data;
      if (snapshot.connectionState != ConnectionState.done || items == null) {
        return const SizedBox();
      }
      return _AdminCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.forum_outlined, size: 20, color: _blue),
                const SizedBox(width: 8),
                Expanded(child: _rowTitle('用户反馈')),
                _badge('${items.length}', _blue),
              ],
            ),
            const SizedBox(height: 8),
            if (items.isEmpty) const Text('暂无反馈'),
            for (final item in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(item.title),
                subtitle: item.description == null
                    ? null
                    : Text(item.description!),
              ),
          ],
        ),
      );
    },
  );

  Widget _rowTitle(String label) =>
      Text(label, style: Theme.of(context).textTheme.titleMedium);

  Widget _badge(String label, Color tone, {bool monospace = false}) =>
      Container(
        decoration: BoxDecoration(
          color: tone.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: tone,
            fontWeight: FontWeight.w600,
            fontFamily: monospace ? 'monospace' : null,
          ),
        ),
      );

  String _formatExpiry(BuildContext context, DateTime expiry) {
    final local = expiry.toLocal();
    final format = MaterialLocalizations.of(context);
    return '${format.formatCompactDate(local)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
  }
}

class _AdminCard extends StatelessWidget {
  const _AdminCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: GlassSurface(
      radius: 20,
      child: SizedBox(
        width: double.infinity,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _GrantDialog extends StatefulWidget {
  const _GrantDialog(this.user);
  final AdminUser user;
  @override
  State<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends State<_GrantDialog> {
  int? _amount;
  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    return AlertDialog(
      scrollable: true,
      title: Text('给 ${user.username} 发星尘'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('余额 ${user.stardust} 星尘 · 累计签到 ${user.totalCheckIns} 天'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children: [
              for (final n in [100, 500, 1000])
                FilledButton.tonal(
                  onPressed: () => Navigator.pop(context, n),
                  child: Text('+$n'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '自定义数量',
              hintText: '请输入正整数',
            ),
            onChanged: (value) =>
                setState(() => _amount = int.tryParse(value.trim())),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_amount ?? 0) > 0
              ? () => Navigator.pop(context, _amount)
              : null,
          child: const Text('确认发放'),
        ),
      ],
    );
  }
}

class _RoomLimitDialog extends StatefulWidget {
  const _RoomLimitDialog({required this.room});

  final AdminRoom room;

  @override
  State<_RoomLimitDialog> createState() => _RoomLimitDialogState();
}

class _RoomLimitDialogState extends State<_RoomLimitDialog> {
  final _form = GlobalKey<FormState>();
  late String _input = widget.room.maxUsers?.toString() ?? '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('修改房间人数上限'),
    content: Form(
      key: _form,
      child: TextFormField(
        initialValue: _input,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: '人数上限'),
        onChanged: (value) => _input = value,
        validator: (value) =>
            (int.tryParse(value?.trim() ?? '') ?? 0) > 0 ? null : '请输入大于 0 的整数',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.of(context).pop(int.parse(_input.trim()));
          }
        },
        child: const Text('保存上限'),
      ),
    ],
  );
}

class _SiteEditor extends StatefulWidget {
  const _SiteEditor({
    super.key,
    required this.settings,
    required this.enabled,
    required this.onSave,
  });

  final AdminSiteSettings settings;
  final bool enabled;
  final void Function(String, bool) onSave;

  @override
  State<_SiteEditor> createState() => _SiteEditorState();
}

class _SiteEditorState extends State<_SiteEditor> {
  late final _notice = TextEditingController(text: widget.settings.notice);
  late bool _maintenance = widget.settings.maintenance;

  @override
  void dispose() {
    _notice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: colors.outline.withValues(alpha: .28)),
    );
    return _AdminCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('全站公告', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            controller: _notice,
            enabled: widget.enabled,
            minLines: 3,
            maxLines: 6,
            maxLength: TextField.noMaxLength,
            decoration: InputDecoration(
              hintText: '输入要向全站用户展示的公告…',
              filled: true,
              fillColor: colors.primary.withValues(alpha: .045),
              contentPadding: const EdgeInsets.all(16),
              border: border,
              enabledBorder: border,
              disabledBorder: border,
              focusedBorder: border.copyWith(
                borderSide: BorderSide(color: colors.primary, width: 1.5),
              ),
            ),
          ),
          const Divider(height: 24, thickness: .6),
          LiquidSwitchTile(
            title: const Text('维护模式'),
            subtitle: const Text('维护期间可能影响用户访问，建议提前发布公告。'),
            value: _maintenance,
            onChanged: widget.enabled
                ? (value) => setState(() => _maintenance = value)
                : null,
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: widget.enabled
                ? () => widget.onSave(_notice.text, _maintenance)
                : null,
            child: const Text('保存站点设置'),
          ),
        ],
      ),
    );
  }
}

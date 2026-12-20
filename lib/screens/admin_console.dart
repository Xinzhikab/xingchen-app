import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../session_admin.dart';
import '../theme.dart';
import '../widgets.dart';

/// 仅使用独立管理员会话，绝不读取普通账号令牌。
class AdminConsolePage extends StatefulWidget {
  const AdminConsolePage({
    super.key,
    required this.admin,
    required this.server,
  });
  final SessionAdmin admin;
  final String server;
  @override
  State<AdminConsolePage> createState() => _AdminConsolePageState();
}

class _AdminConsolePageState extends State<AdminConsolePage> {
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _notice = TextEditingController();
  final _accountSearch = TextEditingController();
  final _roomSearch = TextEditingController();
  List<Map> _accounts = [], _rooms = [];
  bool? _maintenance;
  bool _busy = false;
  bool _authChanging = false;
  bool _pendingOnly = false;
  bool _bannedOnly = false;
  bool _adjustableOnly = false;
  bool _protectedOnly = false;
  int _accountOrder = 0, _roomOrder = 0;
  late int _identity;
  String? _inviteCode, _inviteKind;
  DateTime? _inviteExpiry;
  Timer? _inviteTimer;
  int _scopeRevision = 0;
  String? _message;
  @override
  void initState() {
    super.initState();
    _identity = widget.admin.identityRevision;
    if (widget.admin.authenticated) _refresh();
  }

  void _clear() {
    _clearInvite();
    _password.clear();
    _notice.clear();
    _accountSearch.clear();
    _roomSearch.clear();
    _pendingOnly = false;
    _bannedOnly = false;
    _adjustableOnly = false;
    _protectedOnly = false;
    _accountOrder = 0;
    _roomOrder = 0;
    _accounts = [];
    _rooms = [];
    _maintenance = null;
  }

  void _clearInvite() {
    _inviteTimer?.cancel();
    _inviteTimer = null;
    _inviteCode = null;
    _inviteKind = null;
    _inviteExpiry = null;
  }

  @override
  void didUpdateWidget(covariant AdminConsolePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final identityChanged = _identity != widget.admin.identityRevision;
    _identity = widget.admin.identityRevision;
    if (oldWidget.server != widget.server ||
        oldWidget.admin != widget.admin ||
        identityChanged && !_authChanging) {
      _scopeRevision++;
      _busy = false;
      _authChanging = false;
      _user.clear();
      _message = null;
      _pendingOnly = false;
      _clear();
    } else if (!widget.admin.authenticated) {
      _clear();
    } else if (identityChanged) {
      _clear();
    }
  }

  @override
  void dispose() {
    _user.dispose();
    _password.clear();
    _password.dispose();
    _notice.dispose();
    _accountSearch.dispose();
    _roomSearch.dispose();
    _clearInvite();
    super.dispose();
  }

  Future<Map<String, dynamic>> _readAll() async {
    final server = widget.server;
    final revision = _scopeRevision;
    final identity = widget.admin.identityRevision;
    final accounts = await widget.admin.accounts();
    if (!_current(server, revision, identity)) {
      return {'success': false};
    }
    if (accounts['success'] != true) return accounts;
    final rooms = await widget.admin.rooms();
    if (!_current(server, revision, identity)) {
      return {'success': false};
    }
    if (rooms['success'] != true) return rooms;
    final site = await widget.admin.siteSettings();
    if (site['success'] != true) return site;
    return {...site, 'accounts': accounts['accounts'], 'rooms': rooms['rooms']};
  }

  bool _current(String server, int revision, int identity) =>
      mounted &&
      server == widget.server &&
      revision == _scopeRevision &&
      identity == widget.admin.identityRevision;

  Future<void> _run(
    Future<Map<String, dynamic>> Function() action, {
    bool refresh = false,
    bool logout = false,
    bool authChanging = false,
    void Function(Map<String, dynamic>)? onSuccess,
    String successMessage = '管理员操作已确认',
  }) async {
    if (_busy) return;
    final server = widget.server;
    final revision = _scopeRevision;
    final identity = widget.admin.identityRevision;
    bool current() =>
        mounted &&
        server == widget.server &&
        revision == _scopeRevision &&
        (authChanging || identity == widget.admin.identityRevision);
    setState(() {
      _busy = true;
      _authChanging = authChanging;
      _message = null;
    });
    try {
      var result = await action();
      if (!current()) {
        return;
      }
      if (result['success'] == true && refresh && widget.admin.authenticated) {
        result = await _readAll();
      }
      if (!current()) {
        return;
      }
      setState(() {
        if (result['success'] == true &&
            logout &&
            !widget.admin.authenticated) {
          _clear();
          _message = '已退出独立管理员';
        } else if (result['success'] == true && widget.admin.authenticated) {
          if (result['accounts'] is List) {
            _accounts = (result['accounts'] as List).whereType<Map>().toList();
          }
          if (result['rooms'] is List) {
            _rooms = (result['rooms'] as List).whereType<Map>().toList();
          }
          if (result['siteNotice'] is String) {
            _notice.text = result['siteNotice'] as String;
          }
          if (result['maintenance'] is bool) {
            _maintenance = result['maintenance'] as bool;
          }
          _message = successMessage;
          onSuccess?.call(result);
        } else {
          if (!widget.admin.authenticated) _clear();
          _message = '请求未成功，请验证独立管理员身份后重试';
        }
      });
    } catch (_) {
      if (current()) {
        setState(() {
          if (!widget.admin.authenticated) _clear();
          _message = '请求失败，请重试';
        });
      }
    } finally {
      if (mounted && revision == _scopeRevision) {
        setState(() {
          _busy = false;
          _authChanging = false;
          if (!authChanging && identity != widget.admin.identityRevision) {
            _clear();
          }
          _identity = widget.admin.identityRevision;
          if (!widget.admin.authenticated) _clear();
        });
      }
    }
  }

  Future<void> _refresh() => _run(_readAll);
  Future<void> _confirm(
    String title,
    String target,
    Future<Map<String, dynamic>> Function() action, {
    bool Function()? allowed,
    String? detail,
  }) async {
    if (_busy ||
        !widget.admin.authenticated ||
        _identity != widget.admin.identityRevision) {
      return;
    }
    final server = widget.server;
    final revision = _scopeRevision;
    final identity = widget.admin.identityRevision;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Text('服务器：$server\n目标：$target。${detail ?? '此操作会立即生效，确认继续？'}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认执行'),
          ),
        ],
      ),
    );
    if (mounted &&
        accepted == true &&
        _current(server, revision, identity) &&
        widget.admin.authenticated &&
        (allowed?.call() ?? true)) {
      await _run(action, refresh: true);
    }
  }

  bool _protected(Map room) =>
      (room['id'] ?? '').toString().toUpperCase() == 'LOBBY' ||
      room['protected'] == true;

  bool _banned(Map account) =>
      account['status'] == 'banned' || account['banned'] == true;

  bool _canAdjustRoom(Map room) =>
      widget.admin.authenticated &&
      _identity == widget.admin.identityRevision &&
      (room['id'] ?? '').toString().isNotEmpty &&
      !_protected(room);

  Future<void> _editLimit(Map room) async {
    if (_busy ||
        !widget.admin.authenticated ||
        _identity != widget.admin.identityRevision ||
        !_canAdjustRoom(room)) {
      return;
    }
    final id = room['id'].toString();
    final server = widget.server;
    final revision = _scopeRevision;
    final identity = widget.admin.identityRevision;
    final limit = await showDialog<int>(
      context: context,
      builder: (_) =>
          _RoomLimitDialog(id: id, initial: room['maxUsers']?.toString() ?? ''),
    );
    if (limit == null ||
        !_current(server, revision, identity) ||
        !widget.admin.authenticated ||
        !_rooms.any((r) => r['id'] == id && _canAdjustRoom(r))) {
      return;
    }
    await _run(
      () => widget.admin.setRoomLimit(id, limit),
      refresh: true,
      onSuccess: (_) {
        _message = _rooms.any((r) => r['id'] == id && r['maxUsers'] == limit)
            ? '房号 $id 人数上限已读回为 $limit 人'
            : '人数上限读回不一致，请刷新后核实';
      },
    );
  }

  Future<void> _generate(String kind) async {
    if (_busy || !widget.admin.authenticated) return;
    setState(_clearInvite);
    await _run(
      () => widget.admin.generateInvite(kind),
      onSuccess: (result) {
        final code = result['code'];
        final expiry = result['expiresAt'];
        DateTime? date;
        if (expiry is int) {
          try {
            date = DateTime.fromMillisecondsSinceEpoch(expiry);
          } catch (_) {
            /* invalid response */
          }
        }
        if (result['kind'] != kind ||
            code is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(code) ||
            date == null ||
            !date.isAfter(DateTime.now())) {
          _message = '生成结果无效或已过期，请重试';
          return;
        }
        _inviteCode = code;
        _inviteKind = kind;
        _inviteExpiry = date;
        final server = widget.server;
        final revision = _scopeRevision;
        final identity = widget.admin.identityRevision;
        _inviteTimer = Timer(date.difference(DateTime.now()), () {
          if (_current(server, revision, identity)) {
            setState(() {
              _clearInvite();
              _message = '邀请码已过期，请重新生成';
            });
          }
        });
      },
    );
  }

  Future<void> _copyInvite() async {
    if (_busy ||
        !widget.admin.authenticated ||
        _identity != widget.admin.identityRevision ||
        _inviteCode == null) {
      return;
    }
    if (!(_inviteExpiry?.isAfter(DateTime.now()) ?? false)) {
      setState(() {
        _clearInvite();
        _message = '邀请码已过期，请重新生成';
      });
      return;
    }
    final server = widget.server, code = _inviteCode!;
    final revision = _scopeRevision, identity = widget.admin.identityRevision;
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (_current(server, revision, identity)) {
        setState(() => _message = '已复制，请仅分享给预期使用者');
      }
    } catch (_) {
      if (_current(server, revision, identity)) {
        setState(() => _message = '复制未成功，请重试');
      }
    }
  }

  Iterable<Map> get _visibleAccounts {
    final query = _accountSearch.text.trim().toLowerCase();
    return _ordered(
      _accounts.where((account) {
        final username = (account['username'] ?? '').toString();
        return username.isNotEmpty &&
            (!_pendingOnly || account['status'] == 'pending') &&
            (!_bannedOnly || _banned(account)) &&
            username.toLowerCase().contains(query);
      }),
      'username',
      _accountOrder,
    );
  }

  Iterable<Map> get _visibleRooms {
    final query = _roomSearch.text.trim().toLowerCase();
    return _ordered(
      _rooms.where((room) {
        final id = (room['id'] ?? '').toString();
        final name = (room['name'] ?? '').toString();
        return id.isNotEmpty &&
            (!_adjustableOnly || _canAdjustRoom(room)) &&
            (!_protectedOnly || _protected(room)) &&
            (id.toLowerCase().contains(query) ||
                name.toLowerCase().contains(query));
      }),
      'id',
      _roomOrder,
    );
  }

  // 只排序筛选结果的副本；同名条目保留已加载顺序。
  Iterable<Map> _ordered(Iterable<Map> rows, String field, int order) {
    if (order == 0) return rows;
    final indexed = rows.indexed.toList();
    indexed.sort((a, b) {
      final compared = (a.$2[field] ?? '').toString().compareTo(
        (b.$2[field] ?? '').toString(),
      );
      return compared == 0
          ? a.$1.compareTo(b.$1)
          : order == 1
          ? compared
          : -compared;
    });
    return indexed.map((row) => row.$2);
  }

  Widget _sortMenu(String kind) {
    final account = kind == 'account';
    final order = account ? _accountOrder : _roomOrder;
    const labels = ['默认原序', '升序', '降序'];
    return PopupMenuButton<int>(
      key: ValueKey('admin-$kind-sort'),
      tooltip: '${account ? '账号名' : '房号'}排序：${labels[order]}',
      enabled: !_busy,
      initialValue: order,
      icon: const Icon(Icons.sort_by_alpha),
      onSelected: (value) => setState(() {
        if (account) {
          _accountOrder = value;
        } else {
          _roomOrder = value;
        }
      }),
      itemBuilder: (_) => [
        for (var i = 0; i < labels.length; i++)
          CheckedPopupMenuItem(
            value: i,
            checked: order == i,
            child: Text(labels[i]),
          ),
      ],
    );
  }

  Widget _searchField(TextEditingController controller, String kind) {
    final account = kind == 'account';
    return TextField(
      key: ValueKey('admin-$kind-search'),
      controller: controller,
      enabled: !_busy,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        labelText: account ? '搜索账号' : '搜索房号或房名',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: account ? '清空账号搜索' : '清空房间搜索',
                onPressed: _busy ? null : () => setState(controller.clear),
                icon: const Icon(Icons.clear),
              ),
      ),
    );
  }

  Widget _resultCount(String kind, int visible, int loaded) => Text(
    '当前筛选 $visible / 已加载 $loaded',
    key: ValueKey('admin-$kind-count'),
    style: T2.caption,
  );

  Widget _emptyResults(String kind, String message) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(message),
      TextButton(
        onPressed: _busy ? null : _refresh,
        child: Text(kind == 'account' ? '刷新账号列表' : '刷新房间列表'),
      ),
    ],
  );

  Widget _accountFilters() => LayoutBuilder(
    builder: (context, constraints) {
      final inline =
          constraints.maxWidth >=
          750 * MediaQuery.textScalerOf(context).scale(1);
      final pending = FilterChip(
        label: const Text('仅看待审'),
        selected: _pendingOnly,
        onSelected: _busy
            ? null
            : (value) => setState(() {
                _pendingOnly = value;
                if (value) _bannedOnly = false;
              }),
      );
      final banned = FilterChip(
        label: const Text('仅看封禁'),
        selected: _bannedOnly,
        onSelected: _busy
            ? null
            : (value) => setState(() {
                _bannedOnly = value;
                if (value) _pendingOnly = false;
              }),
      );
      final reset = TextButton(
        onPressed: _busy
            ? null
            : () => setState(() {
                _accountSearch.clear();
                _pendingOnly = false;
                _bannedOnly = false;
                _accountOrder = 0;
              }),
        child: const Text('重置账号筛选'),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('账号', style: T2.titleSmall),
              _sortMenu('account'),
              const SizedBox(width: 12),
              Expanded(child: _searchField(_accountSearch, 'account')),
              if (inline) ...[
                const SizedBox(width: 12),
                pending,
                banned,
                reset,
              ],
            ],
          ),
          if (!inline) Wrap(children: [pending, banned, reset]),
        ],
      );
    },
  );

  Widget _roomFilters() => LayoutBuilder(
    builder: (context, constraints) {
      final inline =
          constraints.maxWidth >=
          750 * MediaQuery.textScalerOf(context).scale(1);
      final filter = FilterChip(
        label: const Text('仅看可调整人数房间'),
        selected: _adjustableOnly,
        onSelected: _busy
            ? null
            : (value) => setState(() {
                _adjustableOnly = value;
                if (value) _protectedOnly = false;
              }),
      );
      final protected = FilterChip(
        label: const Text('仅看受保护'),
        selected: _protectedOnly,
        onSelected: _busy
            ? null
            : (value) => setState(() {
                _protectedOnly = value;
                if (value) _adjustableOnly = false;
              }),
      );
      final reset = TextButton(
        onPressed: _busy
            ? null
            : () => setState(() {
                _roomSearch.clear();
                _adjustableOnly = false;
                _protectedOnly = false;
                _roomOrder = 0;
              }),
        child: const Text('重置房间筛选'),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('房间', style: T2.titleSmall),
              _sortMenu('room'),
              const SizedBox(width: 12),
              Expanded(child: _searchField(_roomSearch, 'room')),
              if (inline) ...[
                const SizedBox(width: 12),
                filter,
                protected,
                reset,
              ],
            ],
          ),
          if (!inline) Wrap(children: [filter, protected, reset]),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: P.bg,
    appBar: AppBar(title: const Text('独立管理员')),
    body: ListView(
      padding: const EdgeInsets.all(17),
      children: [
        Text('独立认证，普通账号与房主身份不授予站点管理权限', style: T2.caption),
        if (!widget.admin.authenticated)
          AppSquircleCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  controller: _user,
                  decoration: const InputDecoration(labelText: '管理员账号'),
                ),
                TextField(
                  controller: _password,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: '管理员密码'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () {
                          final password = _password.text;
                          _password.clear();
                          if (_user.text.trim().isEmpty || password.isEmpty) {
                            setState(() => _message = '请填写独立管理员账号和密码');
                            return;
                          }
                          _run(
                            () => widget.admin.login(
                              username: _user.text.trim(),
                              password: password,
                            ),
                            refresh: true,
                            authChanging: true,
                          );
                        },
                  child: const Text('管理员登录'),
                ),
              ],
            ),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_message!),
          ),
        if (widget.admin.authenticated) ...[
          Wrap(
            children: [
              TextButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('刷新管理数据'),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        setState(_clearInvite);
                        _run(
                          widget.admin.logout,
                          logout: true,
                          authChanging: true,
                        );
                      },
                child: const Text('退出管理员'),
              ),
            ],
          ),
          Text('站点公告', style: T2.titleSmall),
          TextField(
            controller: _notice,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '站点公告内容'),
          ),
          FilledButton(
            onPressed: _busy
                ? null
                : () {
                    final value = _notice.text.trim();
                    _run(() => widget.admin.siteSettings(siteNotice: value));
                  },
            child: const Text('保存站点公告'),
          ),
          if (_maintenance != null)
            SwitchListTile(
              title: const Text('维护模式'),
              subtitle: const Text('仅限制新的登录和恢复，不踢出现有在线成员'),
              value: _maintenance!,
              onChanged: _busy
                  ? null
                  : (v) => _confirm(
                      v ? '启用维护' : '解除维护',
                      '站点登录',
                      () => widget.admin.siteSettings(maintenance: v),
                    ),
            ),
          _accountFilters(),
          _resultCount('account', _visibleAccounts.length, _accounts.length),
          if (_visibleAccounts.isEmpty)
            _emptyResults(
              'account',
              _accountSearch.text.trim().isNotEmpty
                  ? '无匹配账号'
                  : _pendingOnly
                  ? '暂无待审账号'
                  : _bannedOnly
                  ? '暂无封禁账号'
                  : '暂无已加载账号',
            ),
          for (final account in _visibleAccounts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text((account['username'] ?? '').toString()),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      if (account['status'] == 'pending' &&
                          account['banned'] != true)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () {
                                  final username = account['username']
                                      .toString();
                                  _confirm(
                                    '批准待审账号',
                                    username,
                                    () => widget.admin.approveAccount(username),
                                    allowed: () => _accounts.any(
                                      (a) =>
                                          a['username'] == username &&
                                          a['status'] == 'pending' &&
                                          a['banned'] != true,
                                    ),
                                  );
                                },
                          child: const Text('批准'),
                        ),
                      _banned(account)
                          ? const Text('已封禁')
                          : TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _confirm(
                                      '封禁账号',
                                      (account['username'] ?? '').toString(),
                                      () => widget.admin.banAccount(
                                        (account['username'] ?? '').toString(),
                                      ),
                                    ),
                              child: const Text('封号'),
                            ),
                    ],
                  ),
                ],
              ),
            ),
          _roomFilters(),
          _resultCount('room', _visibleRooms.length, _rooms.length),
          if (_visibleRooms.isEmpty)
            _emptyResults(
              'room',
              _roomSearch.text.trim().isNotEmpty
                  ? '无匹配房间'
                  : _adjustableOnly
                  ? '暂无可调整人数的房间'
                  : _protectedOnly
                  ? '暂无受保护房间'
                  : '暂无已加载房间',
            ),
          for (final room in _visibleRooms)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text((room['name'] ?? room['id'] ?? '').toString()),
                  Text(
                    '房号 ${room['id']} · 上限 ${room['maxUsers'] ?? '—'} 人',
                    style: T2.caption,
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      if (_canAdjustRoom(room))
                        TextButton(
                          onPressed: _busy ? null : () => _editLimit(room),
                          child: const Text('调整人数上限'),
                        ),
                      _protected(room)
                          ? const Text('受保护房间')
                          : TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _confirm(
                                      '删除房间',
                                      (room['id'] ?? '').toString(),
                                      () => widget.admin.deleteRoom(
                                        (room['id'] ?? '').toString(),
                                      ),
                                    ),
                              child: const Text('删房'),
                            ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Text('注册码与建房码', style: T2.titleSmall),
          const Text('注册码用于免审批注册，仍需邮箱验证；建房码仅用于创建房间，两类码不能互用。有效期以生成结果为准。'),
          Wrap(
            children: [
              TextButton(
                onPressed: _busy ? null : () => _generate('register'),
                child: const Text('生成注册码'),
              ),
              TextButton(
                onPressed: _busy ? null : () => _generate('create'),
                child: const Text('生成建房码'),
              ),
            ],
          ),
          if (_inviteCode != null) ...[
            Text(_inviteKind == 'register' ? '注册码 · 仅用于注册' : '建房码 · 仅用于创建房间'),
            Text(
              _inviteCode!,
              key: const ValueKey('invite-code'),
              softWrap: true,
            ),
            Text('有效期至 ${_inviteExpiry!.toLocal()}'),
            const Text('仅在本页临时显示。离开页面、切服或退出后清除；如需分享请主动复制。'),
            TextButton(
              onPressed: _busy ? null : _copyInvite,
              child: Text(_inviteKind == 'register' ? '复制注册码' : '复制建房码'),
            ),
          ],
        ],
      ],
    ),
  );
}

class _RoomLimitDialog extends StatefulWidget {
  const _RoomLimitDialog({required this.id, required this.initial});
  final String id, initial;
  @override
  State<_RoomLimitDialog> createState() => _RoomLimitDialogState();
}

class _RoomLimitDialogState extends State<_RoomLimitDialog> {
  late final _input = TextEditingController(text: widget.initial);
  String? _error;
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('调整人数上限'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('房号：${widget.id}。缩容不主动移出在线成员；达到上限后拒绝新成员加入。'),
        TextField(
          key: const ValueKey('room-limit-input'),
          controller: _input,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: '人数上限（1～10000）',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final text = _input.text.trim();
          final value = RegExp(r'^[0-9]+$').hasMatch(text)
              ? int.tryParse(text)
              : null;
          if (value == null || value < 1 || value > 10000) {
            setState(() => _error = '请输入 1～10000 的整数');
            return;
          }
          Navigator.pop(context, value);
        },
        child: const Text('确认执行'),
      ),
    ],
  );
}

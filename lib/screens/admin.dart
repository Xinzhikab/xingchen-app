import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

/// 房间管理：房间设置 / 上传审核 / 全局公告 / 成员执法
/// 只覆盖手机上真正常用的操作，其余管理项在网页端。
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  late final TextEditingController _name;
  late final TextEditingController _marquee;
  late final TextEditingController _roomPass;
  late final TextEditingController _entryNoticeTitle;
  late final TextEditingController _entryNoticeText;
  double _maxUsers = 8;
  bool _requireApproval = false;
  bool _allowGuests = true;
  bool _marqueeOn = false;
  bool _saving = false;
  bool _savingPass = false;
  bool _savingEntryNotice = false;
  bool _loadingOps = false;
  String _msg = '';
  List<Map<String, dynamic>> _limitRequests = [];
  List<Map<String, dynamic>> _operations = [];

  @override
  void initState() {
    super.initState();
    final rs = AppSession.I.roomState;
    _name = TextEditingController(
      text: (rs['name'] ?? rs['roomName'] ?? '我的房间').toString(),
    );
    _maxUsers = (num.tryParse('${rs['maxUsers'] ?? 8}') ?? 8).toDouble();
    _requireApproval = rs['requireUploadApproval'] == true;
    _allowGuests = rs['allowGuests'] != false;
    _marquee = TextEditingController();
    _roomPass = TextEditingController();
    _entryNoticeTitle = TextEditingController(text: '进房提示');
    _entryNoticeText = TextEditingController();
    _loadApplications();
    _loadOperations();
  }

  Future<void> _loadOperations() async {
    setState(() => _loadingOps = true);
    final r = await AppSession.I.getOperationHistory(limit: 25);
    if (!mounted) return;
    final raw = r['operations'];
    final list = raw is List
        ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    setState(() {
      _loadingOps = false;
      _operations = list;
    });
  }

  Future<void> _rollbackOp(String id) async {
    final r = await AppSession.I.rollbackOperation(id);
    if (!mounted) return;
    setState(() => _msg = r['success'] == true
        ? '已回溯该操作'
        : '回溯失败：${r['error'] ?? ''}');
    await _loadOperations();
  }

  String _fmtOpTime(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$min';
  }

  /// 读取待处理的解除登录限制申请
  Future<void> _loadApplications() async {
    final r = await AppSession.I.adminAction('get-application-requests');
    if (!mounted) return;
    final apps = r['applications'];
    final list = (apps is Map && apps['loginLimitRequests'] is List)
        ? (apps['loginLimitRequests'] as List)
            .map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{})
            .where((e) => e.isNotEmpty && e['status'] == 'pending')
            .toList()
        : <Map<String, dynamic>>[];
    setState(() => _limitRequests = list);
  }

  Future<void> _resolveLimit(String id, bool approved) async {
    final r = await AppSession.I.resolveLoginLimitRequest(id, approved: approved);
    if (!mounted) return;
    setState(() => _msg = r['success'] == true
        ? (approved ? '已解除登录限制' : '已拒绝申请')
        : '处理失败：${r['error'] ?? ''}');
    await _loadApplications();
  }

  @override
  void dispose() {
    _name.dispose();
    _marquee.dispose();
    _roomPass.dispose();
    _entryNoticeTitle.dispose();
    _entryNoticeText.dispose();
    super.dispose();
  }

  Future<void> _saveEntryNotice(bool enabled) async {
    final text = _entryNoticeText.text.trim();
    if (enabled && text.isEmpty) {
      setState(() => _msg = '启用进房公告前请填写欢迎内容');
      return;
    }
    setState(() {
      _savingEntryNotice = true;
      _msg = enabled ? '正在保存进房公告…' : '正在关闭进房公告…';
    });
    final r = await AppSession.I.setRoomEntryNotice(
      enabled: enabled,
      title: _entryNoticeTitle.text,
      text: text,
    );
    if (!mounted) return;
    setState(() {
      _savingEntryNotice = false;
      _msg = r['success'] == true
          ? (r['message'] ?? (enabled ? '进房欢迎公告已保存' : '进房欢迎公告已关闭'))
              .toString()
          : '保存失败：${r['error'] ?? ''}';
    });
  }

  Future<void> _saveRoomPassword(String value) async {
    setState(() {
      _savingPass = true;
      _msg = value.isEmpty ? '正在关闭房间密码…' : '正在设置房间密码…';
    });
    final resp = await AppSession.I.setRoomPassword(value);
    if (!mounted) return;
    setState(() {
      _savingPass = false;
      if (resp['success'] == true) {
        _roomPass.clear();
        _msg = (resp['message'] ?? (value.isEmpty ? '房间密码已关闭' : '房间密码已设置'))
            .toString();
      } else {
        _msg = '密码设置失败：${resp['error'] ?? ''}';
      }
    });
  }

  Future<void> _saveRoom() async {
    setState(() {
      _saving = true;
      _msg = '正在保存…';
    });
    final resp = await AppSession.I.setRoom(
      roomName: _name.text.trim().isEmpty ? '我的房间' : _name.text.trim(),
      maxUsers: _maxUsers.round(),
      requireUploadApproval: _requireApproval,
      allowGuests: _allowGuests,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _msg = resp['success'] == true
          ? '房间设置已保存'
          : '保存失败：${AppSession.I.lastError ?? resp['error']}';
    });
  }

  Future<void> _sendMarquee(bool enabled) async {
    final text = _marquee.text.trim();
    if (enabled && text.isEmpty) {
      setState(() => _msg = '公告内容不能为空');
      return;
    }
    final resp = await AppSession.I.setMarquee(enabled: enabled, text: text);
    if (!mounted) return;
    setState(() {
      _marqueeOn = enabled && resp['success'] == true;
      _msg = resp['success'] == true
          ? (enabled ? '公告已推送到所有在线设备' : '公告已关闭')
          : '公告失败：${resp['error'] ?? ''}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final pending = s.pendingFiles;
    final me = (s.me['username'] ?? '').toString();
    final owner = (s.roomState['ownerUsername'] ?? '').toString();
    final others = s.memberRows.where((m) => (m['username'] ?? '') != me).toList();

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.arrow_back, size: 22, color: P.ink),
        ),
        title: Text('房间管理', style: T2.titleLarge),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 28),
          children: [
            if (_msg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: P.primaryContainer,
                    borderRadius: BorderRadius.circular(P.rCard),
                  ),
                  child: Text(_msg,
                      style: t(12.5,
                          w: FontWeight.w600,
                          color: P.onPrimaryContainer,
                          height: 1.4)),
                ),
              ),

            // ---- 房间设置 ----
            _card(
              title: '房间设置',
              child: Column(
                children: [
                  TicketField(controller: _name, hint: '房间名称'),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text('人数上限',
                          style: t(12.5, w: FontWeight.w700, color: P.ink2)),
                      const Spacer(),
                      Text('${_maxUsers.round()} 人',
                          style: t(13, w: FontWeight.w700, color: P.primary)),
                    ],
                  ),
                  Slider(
                    value: _maxUsers,
                    min: 2,
                    max: 100,
                    divisions: 98,
                    activeColor: P.primary,
                    inactiveColor: P.track,
                    onChanged: (v) => setState(() => _maxUsers = v),
                  ),
                  _switchRow(
                    '上传需要审核',
                    '开启后上传的片要房主批准才能在片库出现',
                    _requireApproval,
                    (v) => setState(() => _requireApproval = v),
                  ),
                  _switchRow(
                    '允许游客进入',
                    '关闭后必须注册账号才能进房',
                    _allowGuests,
                    (v) => setState(() => _allowGuests = v),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: PillButton(
                      label: '保存房间设置',
                      height: 48,
                      fontSize: 15,
                      loading: _saving,
                      onTap: _saving ? null : _saveRoom,
                    ),
                  ),
                ],
              ),
            ),

            // ---- 房间密码 ----
            _card(
              title: '房间密码',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.roomState['passwordRequired'] == true
                        ? '当前状态：已启用密码保护'
                        : '当前状态：未设置密码（凭房间号可直接进入）',
                    style: t(12.5,
                        w: FontWeight.w600,
                        color: s.roomState['passwordRequired'] == true
                            ? P.primary
                            : P.ink2),
                  ),
                  const SizedBox(height: 10),
                  TicketField(
                    controller: _roomPass,
                    hint: '输入新房间密码（最多 72 位）',
                    obscure: true,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: '设置密码',
                          height: 44,
                          fontSize: 14,
                          loading: _savingPass,
                          onTap: _savingPass
                              ? null
                              : () {
                                  final v = _roomPass.text;
                                  if (v.isEmpty) {
                                    setState(() => _msg = '请先输入房间密码');
                                    return;
                                  }
                                  _saveRoomPassword(v);
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PillButton(
                          label: '关闭密码',
                          kind: PillKind.soft,
                          height: 44,
                          fontSize: 14,
                          onTap: _savingPass ? null : () => _saveRoomPassword(''),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // ---- 播放与同步控制 ----
            _card(
              title: '播放与同步控制',
              child: Column(
                children: [
                  _switchRow(
                    '锁定播放控制',
                    '开启后仅房主或已授权成员可暂停和拖进度',
                    s.roomState['controlLocked'] == true,
                    (v) async {
                      final r = await AppSession.I.setControlLocked(v);
                      if (!mounted) return;
                      setState(() => _msg = r['success'] == true
                          ? (v ? '已锁定播放控制' : '已开放播放控制')
                          : '设置失败：${r['error'] ?? ''}');
                    },
                  ),
                  _switchRow(
                    '房间音量同步',
                    '房主调整音量时同步给房间内其他成员',
                    s.roomState['volumeSync'] == true,
                    (v) async {
                      final r = await AppSession.I.setVolumeSync(v);
                      if (!mounted) return;
                      setState(() => _msg = r['success'] == true
                          ? (v ? '已开启房间音量同步' : '已关闭房间音量同步')
                          : '设置失败：${r['error'] ?? ''}');
                    },
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: PillButton(
                      label: '强制同步全员进度',
                      kind: PillKind.soft,
                      height: 44,
                      fontSize: 14,
                      onTap: () async {
                        final r = await AppSession.I.forceSyncRoom();
                        if (!mounted) return;
                        setState(() => _msg = r['success'] == true
                            ? '已向房间全员推送当前进度'
                            : '同步失败：${r['error'] ?? ''}');
                      },
                    ),
                  ),
                ],
              ),
            ),

            // ---- 上传审核 ----
            _card(
              title: '上传审核（${pending.length}）',
              child: pending.isEmpty
                  ? Text('没有待审核的文件', style: T2.caption)
                  : Column(
                      children: [
                        for (final f in pending)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    (f['originalName'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t(13, w: FontWeight.w600, color: P.ink),
                                  ),
                                ),
                                _miniBtn('批准', P.primary, () async {
                                  final r = await s
                                      .reviewUpload((f['id'] ?? '').toString());
                                  if (!mounted) return;
                                  setState(() => _msg = r['success'] == true
                                      ? '已批准'
                                      : '批准失败：${r['error'] ?? ''}');
                                }),
                                const SizedBox(width: 6),
                                _miniBtn('拒绝', P.ink2, () async {
                                  final r = await s.reviewUpload(
                                      (f['id'] ?? '').toString(),
                                      approve: false);
                                  if (!mounted) return;
                                  setState(() => _msg = r['success'] == true
                                      ? '已拒绝'
                                      : '拒绝失败：${r['error'] ?? ''}');
                                }),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),

            // ---- 全局公告 ----
            _card(
              title: '滚动公告',
              child: Column(
                children: [
                  TicketField(
                    controller: _marquee,
                    hint: '推送到所有在线设备的滚动公告',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: '推送公告',
                          height: 44,
                          fontSize: 14,
                          onTap: () => _sendMarquee(true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PillButton(
                          label: '关闭公告',
                          kind: PillKind.soft,
                          height: 44,
                          fontSize: 14,
                          onTap: () => _sendMarquee(false),
                        ),
                      ),
                    ],
                  ),
                  if (_marqueeOn)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('公告正在滚动中', style: T2.caption),
                    ),
                ],
              ),
            ),

            // ---- 进房欢迎公告 ----
            _card(
              title: '进房欢迎公告',
              child: Column(
                children: [
                  TicketField(
                    controller: _entryNoticeTitle,
                    hint: '提示标题，如：欢迎来看片',
                  ),
                  const SizedBox(height: 10),
                  TicketField(
                    controller: _entryNoticeText,
                    hint: '进房时弹窗展示给成员的欢迎内容',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: '启用进房公告',
                          height: 44,
                          fontSize: 14,
                          loading: _savingEntryNotice,
                          onTap: _savingEntryNotice
                              ? null
                              : () => _saveEntryNotice(true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: PillButton(
                          label: '关闭进房公告',
                          kind: PillKind.soft,
                          height: 44,
                          fontSize: 14,
                          onTap: _savingEntryNotice
                              ? null
                              : () => _saveEntryNotice(false),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // ---- 登录限制申请（仅内置 admin 可见）----
            _card(
              title: '登录限制申请',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_limitRequests.isEmpty)
                    Text('没有待处理的解除申请', style: T2.caption)
                  else
                    for (final r in _limitRequests)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${r['username'] ?? '未知账号'}'
                              '${(r['deviceName'] ?? '').toString().isNotEmpty ? ' · ${r['deviceName']}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(13, w: FontWeight.w700, color: P.ink),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'IP ${r['ipAddress'] ?? '--'}'
                              '${(r['reason'] ?? '').toString().isNotEmpty ? ' · ${r['reason']}' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: t(11.5, w: FontWeight.w500, color: P.ink3),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                _miniBtn('同意解除', P.primary, () async {
                                  await _resolveLimit(
                                      (r['id'] ?? '').toString(), true);
                                }),
                                const SizedBox(width: 6),
                                _miniBtn('拒绝', P.ink2, () async {
                                  await _resolveLimit(
                                      (r['id'] ?? '').toString(), false);
                                }),
                              ],
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),

            // ---- 成员执法 ----
            _card(
              title: '成员管理',
              child: others.isEmpty
                  ? Text('房间里没有其他成员', style: T2.caption)
                  : Column(
                      children: [
                        for (final m in others)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    (m['display'] ?? m['username'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t(13, w: FontWeight.w600, color: P.ink),
                                  ),
                                ),
                                _miniBtn('踢出', P.ink2, () async {
                                  final r = await s
                                      .kickUser((m['username'] ?? '').toString());
                                  if (!mounted) return;
                                  setState(() => _msg = r['success'] == true
                                      ? '已踢出'
                                      : '踢出失败：${r['error'] ?? ''}');
                                }),
                                const SizedBox(width: 6),
                                _miniBtn('封禁', P.danger, () async {
                                  final r = await s
                                      .banUser((m['username'] ?? '').toString());
                                  if (!mounted) return;
                                  setState(() => _msg = r['success'] == true
                                      ? '已封禁'
                                      : '封禁失败：${r['error'] ?? ''}');
                                }),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),

            // ---- 操作历史与回溯 ----
            _card(
              title: '操作历史与回溯',
              child: _loadingOps && _operations.isEmpty
                  ? Text('加载中…', style: T2.caption)
                  : _operations.isEmpty
                      ? Text('暂无操作记录', style: T2.caption)
                      : Column(
                          children: [
                            for (final op in _operations.take(15))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            (op['summary'] ?? op['action'] ?? '')
                                                .toString(),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: t(13,
                                                w: FontWeight.w600,
                                                color: P.ink),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${op['actorName'] ?? op['actor'] ?? ''}'
                                            '${_fmtOpTime((op['createdAt'] ?? '').toString()).isNotEmpty ? ' · ${_fmtOpTime((op['createdAt'] ?? '').toString())}' : ''}',
                                            style: t(11, color: P.ink3),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    if (op['undone'] == true)
                                      Text('已回溯',
                                          style: t(11.5, color: P.ink3))
                                    else if (op['reversible'] == true)
                                      _miniBtn('回溯', P.primary, () {
                                        _rollbackOp(
                                            (op['id'] ?? '').toString());
                                      }),
                                  ],
                                ),
                              ),
                          ],
                        ),
            ),

            // ---- 概览 ----
            _card(
              title: '概览',
              child: Column(
                children: [
                  _kv('房间号', (s.roomState['id'] ?? '--').toString()),
                  _kv('房主', owner.isEmpty ? '--' : owner),
                  _kv('在线', '${s.users.length} / ${_maxUsers.round()}'),
                  _kv('片源', '${s.playableFiles.length} 部（云端 ${s.remoteVideos.length}）'),
                  _kv('队列', '${s.queue.length} 项 · ${s.queueMode}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required String title, required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.rCardLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: T2.cardTitle),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _switchRow(String title, String sub, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t(13.5, w: FontWeight.w600, color: P.ink)),
                const SizedBox(height: 2),
                Text(sub, style: t(11.5, w: FontWeight.w500, color: P.ink2, height: 1.3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _miniBtn(String label, Color color, VoidCallback onTap) {
    final Color bg;
    final Color fg;
    if (color == P.primary) {
      bg = P.primaryContainer;
      fg = P.onPrimaryContainer;
    } else if (color == P.danger) {
      bg = P.errorContainer;
      fg = P.onErrorContainer;
    } else {
      bg = P.surfaceHigh;
      fg = P.ink2;
    }
    return Material(
      color: bg,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(label, style: t(12, w: FontWeight.w600, color: fg)),
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(k, style: T2.caption),
          const Spacer(),
          Text(v, style: t(13, w: FontWeight.w600, color: P.ink)),
        ],
      ),
    );
  }
}

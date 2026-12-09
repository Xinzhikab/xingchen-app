import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  late final TextEditingController _logQuickQuery;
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
    _logQuickQuery = TextEditingController();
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
    _logQuickQuery.dispose();
    super.dispose();
  }

  void _openClientLogs({String initialQuery = ''}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdminClientLogsScreen(initialQuery: initialQuery.trim()),
      ),
    );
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

            // ---- 客户端日志 ----
            _card(
              title: '客户端日志',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '按 6 位回执码、用户名或备注关键词排查用户上传的诊断日志，支持在线阅读尾部日志与手动清理旧日志。',
                    style: t(12, w: FontWeight.w500, color: P.ink2, height: 1.45),
                  ),
                  const SizedBox(height: 12),
                  TicketField(
                    controller: _logQuickQuery,
                    hint: '输入 6 位回执码 / 用户名 / 备注（可选）',
                    onSubmitted: (v) => _openClientLogs(initialQuery: v),
                  ),
                  const SizedBox(height: 12),
                  PillButton(
                    label: '查看客户端日志',
                    icon: Icons.receipt_long_rounded,
                    expand: true,
                    height: 46,
                    fontSize: 14,
                    onTap: () => _openClientLogs(initialQuery: _logQuickQuery.text),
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

// ============================================================
//  客户端诊断日志管理（列表 / 清理 / 详情 / 关键词过滤）
// ============================================================

class _ClientLogMeta {
  const _ClientLogMeta({
    required this.id,
    required this.code,
    required this.displayCode,
    required this.idOrCode,
    required this.username,
    required this.deviceVersion,
    required this.note,
    required this.uploadedAt,
    required this.sizeLabel,
    required this.source,
    required this.tags,
    required this.hasPrev,
  });

  final String id;
  final String code;
  final String displayCode;
  final String idOrCode;
  final String username;
  final String deviceVersion;
  final String note;
  final String uploadedAt;
  final String sizeLabel;
  final String source;
  final List<String> tags;
  final bool hasPrev;

  factory _ClientLogMeta.fromMap(Map<String, dynamic> raw) {
    final nestedMeta = raw['meta'] is Map
        ? Map<String, dynamic>.from(raw['meta'] as Map)
        : const <String, dynamic>{};

    String pickStr(List<String> keys) {
      for (final k in keys) {
        final v = raw[k] ?? nestedMeta[k];
        if (v != null && v.toString().trim().isNotEmpty) {
          return v.toString().trim();
        }
      }
      return '';
    }

    int? pickInt(List<String> keys) {
      for (final k in keys) {
        final v = raw[k] ?? nestedMeta[k];
        if (v is int) return v;
        if (v is num) return v.toInt();
        if (v != null) {
          final parsed = int.tryParse(v.toString());
          if (parsed != null) return parsed;
        }
      }
      return null;
    }

    final id = pickStr(const ['id', 'logId', '_id']);
    final code = pickStr(const ['code', 'receiptCode', 'shortCode'])
        .replaceFirst('#', '')
        .toUpperCase();
    final idOrCode = id.isNotEmpty ? id : code;
    final displayCode = code.isNotEmpty
        ? '#$code'
        : (id.isNotEmpty
            ? '#${id.substring(0, id.length > 6 ? 6 : id.length).toUpperCase()}'
            : '#--');

    var username = pickStr(const ['username', 'userName', 'uploader']);
    if (username.isEmpty) {
      final userObj = raw['user'];
      if (userObj is Map) {
        username = (userObj['username'] ?? userObj['name'] ?? '').toString().trim();
      } else if (userObj != null) {
        username = userObj.toString().trim();
      }
    }
    if (username.isEmpty) username = '未知用户';

    final device = pickStr(const ['device', 'deviceModel', 'platform']);
    final appVer = pickStr(const ['appVersion', 'version', 'clientVersion']);
    final verLabel = appVer.isEmpty
        ? ''
        : (appVer.startsWith('v') || appVer.startsWith('V')
            ? appVer
            : 'v$appVer');
    final deviceVersion = [
      if (device.isNotEmpty) device,
      if (verLabel.isNotEmpty) verLabel,
    ].join(' · ');

    final note = pickStr(const ['note', 'remark', 'description']);
    final rawTime = pickStr(const ['uploadedAt', 'createdAt', 'time', 'timestamp']);
    final uploadedAt = _fmtClientLogTime(rawTime);

    final compressed = pickInt(
        const ['compressedBytes', 'gzipBytes', 'sizeBytes', 'size', 'fileSize', 'bytes']);
    final original = pickInt(const ['originalBytes', 'rawBytes', 'uncompressedBytes']);
    final String sizeLabel;
    if (compressed != null && original != null && original != compressed) {
      sizeLabel = '${_fmtClientLogBytes(compressed)} (原 ${_fmtClientLogBytes(original)})';
    } else if (compressed != null) {
      sizeLabel = _fmtClientLogBytes(compressed);
    } else if (original != null) {
      sizeLabel = _fmtClientLogBytes(original);
    } else {
      sizeLabel = '--';
    }

    final source = pickStr(const ['source']);
    final rawTags = raw['tags'] ?? nestedMeta['tags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    final prevBytes = pickInt(const ['prevBytes', 'prevCompressedBytes', 'prevOriginalBytes']);
    final hasPrev = raw['hasPrev'] == true ||
        raw['prevFile'] != null ||
        (prevBytes != null && prevBytes > 0);

    return _ClientLogMeta(
      id: id,
      code: code,
      displayCode: displayCode,
      idOrCode: idOrCode,
      username: username,
      deviceVersion: deviceVersion,
      note: note,
      uploadedAt: uploadedAt,
      sizeLabel: sizeLabel,
      source: source,
      tags: tags,
      hasPrev: hasPrev,
    );
  }
}

String _fmtClientLogTime(String raw) {
  if (raw.isEmpty) return '--';
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return raw;
  final y = dt.year.toString();
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  final ss = dt.second.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm:$ss';
}

String _fmtClientLogBytes(int bytes) {
  if (bytes < 0) return '--';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

List<Map<String, dynamic>> _extractClientLogList(Map<String, dynamic> resp) {
  dynamic raw = resp['logs'] ?? resp['items'] ?? resp['list'];
  if (raw == null && resp['data'] is Map) {
    final data = resp['data'] as Map;
    raw = data['logs'] ?? data['items'] ?? data['list'];
  } else if (raw == null && resp['data'] is List) {
    raw = resp['data'];
  }
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
}

String _extractClientLogStorageSummary(
    Map<String, dynamic> resp, int loadedCount) {
  final statsMap = resp['stats'] is Map
      ? Map<String, dynamic>.from(resp['stats'] as Map)
      : (resp['storage'] is Map
          ? Map<String, dynamic>.from(resp['storage'] as Map)
          : const <String, dynamic>{});

  int? readInt(List<String> keys) {
    for (final k in keys) {
      final v = resp[k] ?? statsMap[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v != null) {
        final p = int.tryParse(v.toString());
        if (p != null) return p;
      }
    }
    return null;
  }

  final total = readInt(const ['total', 'totalCount', 'count']);
  final bytes = readInt(const [
    'totalBytes',
    'totalCompressedBytes',
    'storageBytes',
    'usedBytes',
    'compressedBytes',
    'sizeBytes',
    'bytes',
  ]);
  final parts = <String>[
    if (total != null) '共 $total 条' else '已加载 $loadedCount 条',
    if (bytes != null) '已占 ${_fmtClientLogBytes(bytes)}',
  ];
  return parts.join(' · ');
}

String _extractClientLogText(
  Map<String, dynamic> source, {
  bool prev = false,
}) {
  final keys = prev
      ? const ['prevContent', 'prevText', 'prevTailText', 'prevLogText', 'prevLines']
      : const ['content', 'text', 'tailText', 'logText', 'raw', 'body', 'lines', 'tail'];

  String? fromMap(Map<String, dynamic> m) {
    for (final k in keys) {
      final v = m[k];
      if (v is String) return v;
      if (v is List) return v.map((e) => e.toString()).join('\n');
    }
    return null;
  }

  final direct = fromMap(source);
  if (direct != null) return direct;

  for (final wrapper in const ['log', 'item', 'entry', 'data']) {
    final nested = source[wrapper];
    if (nested is Map) {
      final hit = fromMap(Map<String, dynamic>.from(nested));
      if (hit != null) return hit;
    }
  }
  return '';
}

Future<bool> _showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确认',
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: P.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(P.rCardLg)),
      title: Text(title, style: T2.cardTitle),
      content: Text(message, style: t(13.5, color: P.ink2, height: 1.45)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text('取消', style: t(13.5, w: FontWeight.w600, color: P.ink2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel,
            style: t(
              13.5,
              w: FontWeight.w700,
              color: destructive ? P.danger : P.primary,
            ),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}

void _showAdminSnack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

/// 管理员查看客户端诊断日志列表页
class AdminClientLogsScreen extends StatefulWidget {
  const AdminClientLogsScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  State<AdminClientLogsScreen> createState() => _AdminClientLogsScreenState();
}

class _AdminClientLogsScreenState extends State<AdminClientLogsScreen> {
  static const int _pageSize = 50;

  late final TextEditingController _searchCtrl;
  List<Map<String, dynamic>> _logs = [];
  Map<String, dynamic> _lastResp = const {};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _cleaning = false;
  String _error = '';
  String _activeQuery = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(text: widget.initialQuery);
    _activeQuery = _normalizeQuery(widget.initialQuery);
    _loadLogs(reset: true);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _normalizeQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('#')) return trimmed.substring(1).trim();
    return trimmed;
  }

  Future<void> _loadLogs({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = '';
        _activeQuery = _normalizeQuery(_searchCtrl.text);
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final offset = reset ? 0 : _logs.length;
    final resp = await AppSession.I.fetchAdminClientLogs(
      limit: _pageSize,
      offset: offset,
      q: _activeQuery,
    );
    if (!mounted) return;

    if (resp['success'] != true) {
      final err = (resp['error'] ?? '获取日志列表失败').toString();
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) {
          _error = err;
        } else {
          _showAdminSnack(context, err);
        }
      });
      return;
    }

    final batch = _extractClientLogList(resp);
    final merged = reset ? batch : [..._logs, ...batch];
    final total = resp['total'] is num
        ? (resp['total'] as num).toInt()
        : (resp['totalCount'] is num ? (resp['totalCount'] as num).toInt() : null);

    setState(() {
      _loading = false;
      _loadingMore = false;
      _error = '';
      _lastResp = resp;
      _logs = merged;
      _hasMore = total != null
          ? merged.length < total
          : batch.length >= _pageSize;
    });
  }

  Future<void> _confirmAndDelete(Map<String, dynamic> item) async {
    final meta = _ClientLogMeta.fromMap(item);
    if (meta.idOrCode.isEmpty) {
      _showAdminSnack(context, '缺少日志标识，无法删除');
      return;
    }
    final ok = await _showConfirmDialog(
      context,
      title: '删除诊断日志',
      message: '确认删除 ${meta.displayCode}（${meta.username}）的诊断日志？删除后无法恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;

    final resp = await AppSession.I.deleteAdminClientLog(meta.idOrCode);
    if (!mounted) return;
    if (resp['success'] == true) {
      setState(() {
        _logs = _logs.where((e) {
          final em = _ClientLogMeta.fromMap(e);
          return em.idOrCode != meta.idOrCode;
        }).toList();
      });
      _showAdminSnack(context, '已删除 ${meta.displayCode}');
    } else {
      _showAdminSnack(context, '删除失败：${resp['error'] ?? ''}');
    }
  }

  Future<void> _showCleanupFlow() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: P.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(P.rCardLg)),
        title: Text('清理旧日志', style: T2.cardTitle),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              '选择需要清理的日志范围（下一步将进行二次确认）：',
              style: t(12.5, color: P.ink2, height: 1.4),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('7d'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('清理 7 天前旧日志',
                  style: t(14, w: FontWeight.w600, color: P.ink)),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('30d'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('清理 30 天前旧日志',
                  style: t(14, w: FontWeight.w600, color: P.ink)),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('all'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('清理全部日志',
                  style: t(14, w: FontWeight.w700, color: P.danger)),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 16, top: 4),
              child: TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('取消', style: t(13.5, w: FontWeight.w600, color: P.ink2)),
              ),
            ),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;

    final int? days;
    final bool clearAll;
    final String confirmDesc;
    if (choice == '7d') {
      days = 7;
      clearAll = false;
      confirmDesc = '确认清理 7 天前上传的所有客户端诊断日志？此操作不可恢复。';
    } else if (choice == '30d') {
      days = 30;
      clearAll = false;
      confirmDesc = '确认清理 30 天前上传的所有客户端诊断日志？此操作不可恢复。';
    } else {
      days = null;
      clearAll = true;
      confirmDesc = '确认清空服务器上的全部客户端诊断日志？此操作不可恢复。';
    }

    final confirmed = await _showConfirmDialog(
      context,
      title: '二次确认清理',
      message: confirmDesc,
      confirmLabel: '确认清理',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _cleaning = true);
    final resp = await AppSession.I.cleanupAdminClientLogs(
      olderThanDays: days,
      all: clearAll,
    );
    if (!mounted) return;
    setState(() => _cleaning = false);

    if (resp['success'] == true) {
      final removed = resp['deleted'] ?? resp['deletedCount'] ?? resp['removed'] ?? resp['count'];
      final msg = removed != null
          ? '已清理 $removed 条旧日志'
          : (resp['message'] ?? '旧日志清理完成').toString();
      _showAdminSnack(context, msg);
      await _loadLogs(reset: true);
    } else {
      _showAdminSnack(context, '清理失败：${resp['error'] ?? ''}');
    }
  }

  Future<void> _openDetail(Map<String, dynamic> item) async {
    final meta = _ClientLogMeta.fromMap(item);
    if (meta.idOrCode.isEmpty) {
      _showAdminSnack(context, '缺少日志标识');
      return;
    }
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _AdminClientLogDetailScreen(
          idOrCode: meta.idOrCode,
          initialItem: item,
        ),
      ),
    );
    if (deleted == true && mounted) {
      setState(() {
        _logs = _logs.where((e) {
          final em = _ClientLogMeta.fromMap(e);
          return em.idOrCode != meta.idOrCode;
        }).toList();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final statsText = _extractClientLogStorageSummary(_lastResp, _logs.length);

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
        title: Text('客户端日志', style: T2.titleLarge),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : () => _loadLogs(reset: true),
            icon: Icon(Icons.refresh_rounded, color: P.ink),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // ---- 顶部搜索与清理栏 ----
            Padding(
              padding: EdgeInsets.fromLTRB(P.pageH, 4, P.pageH, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: P.surface,
                            borderRadius: BorderRadius.circular(P.rField),
                          ),
                          child: TextField(
                            controller: _searchCtrl,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) => _loadLogs(reset: true),
                            style: t(13.5, color: P.ink),
                            decoration: InputDecoration(
                              hintText: '搜索 6 位回执码 / 用户名 / 备注',
                              hintStyle: t(13, color: P.ink3),
                              prefixIcon: Icon(Icons.search_rounded, size: 20, color: P.ink3),
                              suffixIcon: _searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: Icon(Icons.close_rounded, size: 18, color: P.ink3),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        _loadLogs(reset: true);
                                      },
                                    )
                                  : null,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(vertical: 11),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _loading ? null : () => _loadLogs(reset: true),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(P.rField),
                          ),
                        ),
                        child: const Text('搜索'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _activeQuery.isEmpty
                              ? statsText
                              : '$statsText · 筛选「$_activeQuery」',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: T2.caption,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: P.errorContainer,
                        shape: const StadiumBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _cleaning ? null : _showCleanupFlow,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.cleaning_services_outlined,
                                    size: 14, color: P.onErrorContainer),
                                const SizedBox(width: 5),
                                Text(
                                  _cleaning ? '清理中…' : '清理旧日志',
                                  style: t(12,
                                      w: FontWeight.w600,
                                      color: P.onErrorContainer),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // ---- 列表主体 ----
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _loadLogs(reset: true),
                child: _loading && _logs.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : _error.isNotEmpty && _logs.isEmpty
                        ? ListView(
                            padding: EdgeInsets.all(P.pageH),
                            children: [
                              Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                  color: P.surface,
                                  borderRadius: BorderRadius.circular(P.rCardLg),
                                ),
                                child: Column(
                                  children: [
                                    Icon(Icons.error_outline_rounded,
                                        size: 32, color: P.danger),
                                    const SizedBox(height: 10),
                                    Text(_error,
                                        textAlign: TextAlign.center,
                                        style: t(13.5, color: P.ink2)),
                                    const SizedBox(height: 14),
                                    PillButton(
                                      label: '重试',
                                      height: 40,
                                      onTap: () => _loadLogs(reset: true),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : _logs.isEmpty
                            ? ListView(
                                padding: EdgeInsets.all(P.pageH),
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 20, vertical: 36),
                                    decoration: BoxDecoration(
                                      color: P.surface,
                                      borderRadius: BorderRadius.circular(P.rCardLg),
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(Icons.description_outlined,
                                            size: 36, color: P.ink3),
                                        const SizedBox(height: 10),
                                        Text(
                                          _activeQuery.isEmpty
                                              ? '暂无客户端诊断日志'
                                              : '未找到匹配「$_activeQuery」的日志',
                                          style: t(14,
                                              w: FontWeight.w600, color: P.ink2),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                padding: EdgeInsets.fromLTRB(
                                    P.pageH, 4, P.pageH, 28),
                                itemCount: _logs.length + (_hasMore ? 1 : 0),
                                itemBuilder: (context, index) {
                                  if (index >= _logs.length) {
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: PillButton(
                                        label: _loadingMore ? '加载中…' : '加载更多',
                                        kind: PillKind.soft,
                                        height: 42,
                                        loading: _loadingMore,
                                        onTap: _loadingMore
                                            ? null
                                            : () => _loadLogs(reset: false),
                                      ),
                                    );
                                  }
                                  final item = _logs[index];
                                  final meta = _ClientLogMeta.fromMap(item);
                                  return _buildLogCard(item, meta);
                                },
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLogCard(Map<String, dynamic> rawItem, _ClientLogMeta meta) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.rCardLg),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(rawItem),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: P.primaryContainer,
                      borderRadius: BorderRadius.circular(P.rChip),
                    ),
                    child: Text(
                      meta.displayCode,
                      style: T2.tabular(t(12,
                          w: FontWeight.w700, color: P.onPrimaryContainer)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      meta.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t(14, w: FontWeight.w700, color: P.ink),
                    ),
                  ),
                  if (meta.hasPrev) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: P.surfaceHigh,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('含上次', style: t(10.5, color: P.ink2)),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    meta.sizeLabel,
                    style: T2.tabular(t(11.5, w: FontWeight.w600, color: P.ink2)),
                  ),
                  IconButton(
                    tooltip: '删除日志',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _confirmAndDelete(rawItem),
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 19, color: P.danger),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      meta.deviceVersion.isNotEmpty
                          ? meta.deviceVersion
                          : '未知设备/版本',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t(12, color: P.ink2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    meta.uploadedAt,
                    style: T2.tabular(t(11.5, color: P.ink3)),
                  ),
                ],
              ),
              if (meta.note.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: P.surfaceAlt,
                    borderRadius: BorderRadius.circular(P.rChip),
                  ),
                  child: Text(
                    '备注：${meta.note}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t(12, color: P.ink2, height: 1.35),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 管理员查看单条客户端日志详情页
class _AdminClientLogDetailScreen extends StatefulWidget {
  const _AdminClientLogDetailScreen({
    required this.idOrCode,
    required this.initialItem,
  });

  final String idOrCode;
  final Map<String, dynamic> initialItem;

  @override
  State<_AdminClientLogDetailScreen> createState() =>
      _AdminClientLogDetailScreenState();
}

class _AdminClientLogDetailScreenState
    extends State<_AdminClientLogDetailScreen> {
  static const List<int> _tailOptions = [200, 500, 1000, 2000];

  late final TextEditingController _filterCtrl;
  late Map<String, dynamic> _metaMap;
  bool _loading = true;
  bool _deleting = false;
  bool _wrapLines = true;
  bool _showPrev = false;
  int _tail = 500;
  String _activeQuery = '';
  String _error = '';
  String _logText = '';
  String _prevText = '';

  @override
  void initState() {
    super.initState();
    _filterCtrl = TextEditingController();
    _metaMap = Map<String, dynamic>.from(widget.initialItem);
    _loadDetail();
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = '';
      _activeQuery = _filterCtrl.text.trim();
    });

    final resp = await AppSession.I.fetchAdminClientLogDetail(
      widget.idOrCode,
      tail: _tail,
      q: _activeQuery,
    );
    if (!mounted) return;

    if (resp['success'] != true) {
      setState(() {
        _loading = false;
        _error = (resp['error'] ?? '读取日志详情失败').toString();
      });
      return;
    }

    final mergedMeta = <String, dynamic>{...widget.initialItem, ...resp};
    for (final wrapper in const ['log', 'item', 'entry', 'data']) {
      if (resp[wrapper] is Map) {
        mergedMeta.addAll(Map<String, dynamic>.from(resp[wrapper] as Map));
      }
    }

    final mainText = _extractClientLogText(resp, prev: false);
    final prevText = _extractClientLogText(resp, prev: true);

    setState(() {
      _loading = false;
      _error = '';
      _metaMap = mergedMeta;
      _logText = mainText;
      _prevText = prevText;
      if (_showPrev && prevText.isEmpty) _showPrev = false;
    });
  }

  String get _displayedText => _showPrev ? _prevText : _logText;

  Future<void> _copyLogText() async {
    final text = _displayedText;
    if (text.trim().isEmpty) {
      _showAdminSnack(context, '当前暂无可复制的日志文本');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showAdminSnack(context, '已复制日志文本（${text.length} 字符）');
  }

  Future<void> _copyCode(String code) async {
    if (code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    _showAdminSnack(context, '已复制回执码 $code');
  }

  Future<void> _deleteThisLog() async {
    final meta = _ClientLogMeta.fromMap(_metaMap);
    final ok = await _showConfirmDialog(
      context,
      title: '删除诊断日志',
      message: '确认删除 ${meta.displayCode}（${meta.username}）的诊断日志？删除后无法恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;

    setState(() => _deleting = true);
    final resp = await AppSession.I.deleteAdminClientLog(widget.idOrCode);
    if (!mounted) return;
    setState(() => _deleting = false);

    if (resp['success'] == true) {
      _showAdminSnack(context, '已删除 ${meta.displayCode}');
      Navigator.of(context).pop(true);
    } else {
      _showAdminSnack(context, '删除失败：${resp['error'] ?? ''}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _ClientLogMeta.fromMap(_metaMap);
    final text = _displayedText;
    final lineCount = text.isEmpty ? 0 : text.split('\n').length;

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
        title: Text('${meta.displayCode} 日志详情', style: T2.titleLarge),
        actions: [
          IconButton(
            tooltip: '一键复制日志',
            onPressed: _loading ? null : _copyLogText,
            icon: Icon(Icons.copy_rounded, color: P.ink),
          ),
          IconButton(
            tooltip: '删除日志',
            onPressed: _deleting ? null : _deleteThisLog,
            icon: Icon(Icons.delete_outline_rounded, color: P.danger),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(P.pageH, 4, P.pageH, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ---- 元信息卡片 ----
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: P.surface,
                  borderRadius: BorderRadius.circular(P.rCardLg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        InkWell(
                          onTap: () => _copyCode(meta.displayCode),
                          borderRadius: BorderRadius.circular(P.rChip),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: P.primaryContainer,
                              borderRadius: BorderRadius.circular(P.rChip),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  meta.displayCode,
                                  style: T2.tabular(t(12,
                                      w: FontWeight.w700,
                                      color: P.onPrimaryContainer)),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.copy_rounded,
                                    size: 12, color: P.onPrimaryContainer),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            meta.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t(14, w: FontWeight.w700, color: P.ink),
                          ),
                        ),
                        Text(meta.sizeLabel, style: T2.caption),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${meta.deviceVersion.isNotEmpty ? meta.deviceVersion : '未知设备/版本'} · ${meta.uploadedAt}',
                      style: t(12, color: P.ink2),
                    ),
                    if (meta.source.isNotEmpty || meta.tags.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (meta.source.isNotEmpty) '来源：${meta.source}',
                          if (meta.tags.isNotEmpty) '标签：${meta.tags.join(', ')}',
                        ].join(' · '),
                        style: t(11.5, color: P.ink3),
                      ),
                    ],
                    if (meta.note.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '备注：${meta.note}',
                        style: t(12.5, color: P.ink, height: 1.4),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // ---- 关键词过滤与工具栏 ----
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 42,
                      decoration: BoxDecoration(
                        color: P.surface,
                        borderRadius: BorderRadius.circular(P.rField),
                      ),
                      child: TextField(
                        controller: _filterCtrl,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _loadDetail(),
                        style: t(13, color: P.ink),
                        decoration: InputDecoration(
                          hintText: '按关键词过滤尾部日志（如 error / mpv）',
                          hintStyle: t(12.5, color: P.ink3),
                          prefixIcon: Icon(Icons.filter_alt_outlined,
                              size: 18, color: P.ink3),
                          suffixIcon: _filterCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: Icon(Icons.close_rounded,
                                      size: 17, color: P.ink3),
                                  onPressed: () {
                                    _filterCtrl.clear();
                                    _loadDetail();
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _loading ? null : _loadDetail,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(58, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(P.rField),
                      ),
                    ),
                    child: const Text('过滤'),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // ---- 控制芯片栏 ----
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    PopupMenuButton<int>(
                      initialValue: _tail,
                      onSelected: (v) {
                        setState(() => _tail = v);
                        _loadDetail();
                      },
                      itemBuilder: (_) => [
                        for (final n in _tailOptions)
                          PopupMenuItem<int>(
                            value: n,
                            child: Text('尾部 $n 行'),
                          ),
                      ],
                      child: _toolChip('尾部 $_tail 行 ▾'),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => setState(() => _wrapLines = !_wrapLines),
                      child: _toolChip(_wrapLines ? '自动换行：开' : '自动换行：关'),
                    ),
                    if (_prevText.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => setState(() => _showPrev = !_showPrev),
                        child: _toolChip(
                          _showPrev ? '正在看：上次会话' : '切换：上次会话',
                          active: _showPrev,
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _copyLogText,
                      child: _toolChip('一键复制', active: true),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _activeQuery.isEmpty
                          ? '$lineCount 行'
                          : '$lineCount 行 · 过滤「$_activeQuery」',
                      style: T2.caption,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),

              // ---- 尾部日志正文（等宽字体可滚动/选中）----
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: P.surfaceAlt,
                    borderRadius: BorderRadius.circular(P.rCard),
                    border: Border.all(color: P.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error.isNotEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(_error,
                                        textAlign: TextAlign.center,
                                        style: t(13, color: P.danger)),
                                    const SizedBox(height: 12),
                                    PillButton(
                                      label: '重试',
                                      height: 38,
                                      onTap: _loadDetail,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : text.isEmpty
                              ? Center(
                                  child: Text(
                                    _activeQuery.isEmpty
                                        ? '暂无日志内容'
                                        : '没有包含「$_activeQuery」的日志行',
                                    style: T2.caption,
                                  ),
                                )
                              : _buildLogTextViewer(text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolChip(String label, {bool active = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active ? P.primaryContainer : P.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: t(
          11.5,
          w: FontWeight.w600,
          color: active ? P.onPrimaryContainer : P.ink2,
        ),
      ),
    );
  }

  Widget _buildLogTextViewer(String text) {
    final monoStyle = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Consolas', 'Courier New', 'Noto Sans Mono', 'monospace'],
      fontSize: 11.5,
      height: 1.45,
      color: P.ink,
    );

    final selectable = SelectableText(
      text,
      style: monoStyle,
    );

    return Scrollbar(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: _wrapLines
            ? selectable
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: selectable,
              ),
      ),
    );
  }
}

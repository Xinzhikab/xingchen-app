import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_theme_color.dart';
import '../library_sources_session.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'couple_stats.dart';
import 'avatar_frame.dart';
import 'home_room_panel.dart';
import 'notifications.dart';
import 'settings.dart';
import 'self_profile_sheet.dart';
import 'watch_history.dart';
import 'quickwin_routes.dart';

/// 「我的」页：账号卡 + 观看历史（续播）+ 管理入口
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.onLogout,
    required this.onChangeServer,
    this.onResume,
    this.onRoomManage,
    this.onFavorites,
  });

  final VoidCallback onLogout;
  final VoidCallback onChangeServer;
  final VoidCallback? onRoomManage;
  final VoidCallback? onFavorites;

  /// 点历史条目续播。由首页注入（它才有切房间 + 开房间页的能力）。
  ///
  /// 以前这里是自己调 s.resumeFromHistory 然后弹个 toast 就完了——
  /// 既不切房间也不写 homeResumeTarget，点了什么都不会发生。
  final Future<void> Function(Map<String, dynamic> item)? onResume;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _uploadingAvatar = false;

  @override
  void initState() {
    super.initState();
    LibrarySourceHub.I.addListener(_favoritesChanged);
    AppSession.I.addListener(_favoritesChanged);
    if (AppSession.I.connected) {
      unawaited(AppSession.I.refreshProfile().then((_) {
        if (mounted) setState(() {});
      }));
    }
  }

  void _favoritesChanged() { if (mounted) setState(() {}); }

  @override
  void dispose() { LibrarySourceHub.I.removeListener(_favoritesChanged); AppSession.I.removeListener(_favoritesChanged); super.dispose(); }

  /// 头像上传前先縮到 384px 宽并转 PNG。
  /// 手机原图动辄几 MB，走公网隧道（cpolar）很容易传到一半超时失败。
  Future<Uint8List?> _shrinkAvatar(Uint8List src) async {
    try {
      final codec = await ui.instantiateImageCodec(src, targetWidth: 384);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      final out = data?.buffer.asUint8List();
      if (out == null || out.isEmpty) return null;
      // 压缩后反而更大（如原图本就是小 PNG）就保留原图
      return out.length < src.length ? out : src;
    } catch (_) {
      return null;
    }
  }

  /// 修改当前账号昵称（displayName）
  Future<void> _editDisplayNameDialog() async {
    final s = AppSession.I;
    final cur = (s.me['displayName'] ?? s.me['username'] ?? '').toString();
    final ctrl = TextEditingController(text: cur);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('修改昵称', style: T2.cardTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('2-24 位中文、字母、数字、下划线或短横线',
                style: t(12, color: P.ink2)),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 24,
              decoration: const InputDecoration(
                hintText: '输入新昵称',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || next.isEmpty || !mounted) return;
    final resp = await s.changeDisplayName(next);
    if (!mounted) return;
    setState(() {});
    showToast(
      context,
      resp['success'] == true
          ? (resp['message'] ?? '昵称已更新').toString()
          : (resp['error'] ?? '修改失败').toString(),
    );
  }

  /// 修改个人个性签名
  Future<void> _editSignatureDialog() async {
    final s = AppSession.I;
    final cur = (s.me['signature'] ?? '').toString();
    final ctrl = TextEditingController(text: cur);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('个性签名', style: T2.cardTitle),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: '写点什么介绍自己（留空可清除）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || !mounted) return;
    final resp = await s.updateSignature(next);
    if (!mounted) return;
    setState(() {});
    showToast(
      context,
      resp['success'] == true
          ? (resp['message'] ?? '签名已更新').toString()
          : (resp['error'] ?? '保存失败').toString(),
    );
  }

  /// 修改当前账号登录密码
  Future<void> _changePasswordDialog() async {
    final curCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var saving = false;
    var err = '';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: P.surface,
          title: Text('修改登录密码', style: T2.cardTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: curCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '当前密码',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: newCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '新密码',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: confirmCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '确认新密码',
                  border: OutlineInputBorder(),
                ),
              ),
              if (err.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(err, style: t(12, color: P.danger)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final cur = curCtrl.text;
                      final nw = newCtrl.text;
                      final cf = confirmCtrl.text;
                      if (cur.isEmpty || nw.isEmpty) {
                        setDlg(() => err = '请填写当前密码和新密码');
                        return;
                      }
                      if (nw != cf) {
                        setDlg(() => err = '两次输入的新密码不一致');
                        return;
                      }
                      setDlg(() {
                        saving = true;
                        err = '';
                      });
                      final resp = await AppSession.I.changePassword(
                        currentPassword: cur,
                        newPassword: nw,
                      );
                      if (!ctx.mounted) return;
                      if (resp['success'] == true) {
                        Navigator.pop(ctx, true);
                      } else {
                        setDlg(() {
                          saving = false;
                          err = (resp['error'] ?? '修改密码失败').toString();
                        });
                      }
                    },
              child: Text(saving ? '提交中…' : '确认修改'),
            ),
          ],
        ),
      ),
    );
    curCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();
    if (ok == true && mounted) {
      showToast(context, '登录密码已修改');
    }
  }

  String _fmtDeviceTime(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$min';
  }

  /// 重命名当前设备（保存后同步刷新服务端设备信息）
  Future<void> _renameDeviceDialog() async {
    final s = AppSession.I;
    final ctrl = TextEditingController(text: s.effectiveDeviceName);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('重命名本机', style: T2.cardTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('例如：林的手机 / 宝的手机，留空可恢复读取本机型号',
                style: t(12, color: P.ink2)),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 30,
              decoration: const InputDecoration(
                hintText: '输入设备名称',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || !mounted) return;
    await s.setCustomDeviceName(next);
    if (!mounted) return;
    setState(() {});
    showToast(context, '设备名称已更新为「${s.effectiveDeviceName}」');
  }

  /// 查看并管理已登录设备
  Future<void> _showDevicesSheet() async {
    var refreshing = true;
    var kickedStarted = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          if (!kickedStarted) {
            kickedStarted = true;
            unawaited(AppSession.I.refreshProfile().then((_) {
              refreshing = false;
              if (ctx.mounted) setSheet(() {});
              if (mounted) setState(() {});
            }));
          }
          final s = AppSession.I;
          final raw = s.me['devices'];
          final devices = raw is List
              ? raw
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
              : <Map<String, dynamic>>[];
          bool isCurDev(Map<String, dynamic> d) {
            final id = (d['id'] ?? '').toString();
            return d['current'] == true ||
                (s.clientDeviceId.isNotEmpty && id == s.clientDeviceId);
          }

          final otherCount = devices.where((d) => !isCurDev(d)).length;
          final hasLegacyDups = otherCount >= 2;

          return Container(
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('登录设备管理', style: T2.sheetTitle),
                              const SizedBox(height: 2),
                              Text(
                                '本机：${s.effectiveDeviceName} · 共 ${devices.length} 台记录',
                                style: T2.caption,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: refreshing
                              ? null
                              : () async {
                                  setSheet(() => refreshing = true);
                                  await s.refreshProfile();
                                  refreshing = false;
                                  if (ctx.mounted) setSheet(() {});
                                  if (mounted) setState(() {});
                                },
                          icon: refreshing
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: P.primary),
                                )
                              : Icon(Icons.refresh_rounded,
                                  size: 20, color: P.ink2),
                          tooltip: '刷新设备列表',
                        ),
                        if (otherCount > 0)
                          TextButton(
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: ctx,
                                builder: (dCtx) => AlertDialog(
                                  backgroundColor: P.surface,
                                  title: Text('踢出其他设备', style: T2.cardTitle),
                                  content: Text(
                                    '将移除并下线其余 $otherCount 台设备记录，当前设备保留登录状态，确认吗？',
                                    style:
                                        t(13, color: P.ink2, height: 1.4),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, false),
                                      child: const Text('取消'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, true),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: P.danger,
                                        foregroundColor: Colors.white,
                                      ),
                                      child: const Text('踢出'),
                                    ),
                                  ],
                                ),
                              );
                              if (ok != true) return;
                              final r = await s.revokeOtherDevices();
                              if (!ctx.mounted) return;
                              setSheet(() {});
                              if (mounted) {
                                setState(() {});
                                showToast(
                                  context,
                                  r['success'] == true
                                      ? (r['message'] ?? '已踢出其他设备')
                                          .toString()
                                      : (r['error'] ?? '操作失败').toString(),
                                );
                              }
                            },
                            child: Text('踢出其他 ($otherCount)',
                                style: t(12.5,
                                    w: FontWeight.w700, color: P.danger)),
                          ),
                      ],
                    ),
                    if (hasLegacyDups) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: P.surfaceHigh,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '提示：升级前重连曾留下多条「浏览器设备」历史记录，点右上角「踢出其他」可一键清理，后续本机只会保留 1 条记录。',
                          style: t(11.5, color: P.ink2, height: 1.4),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (devices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            refreshing ? '正在同步设备列表…' : '暂无已记录设备',
                            style: T2.caption,
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.of(ctx).size.height * 0.55,
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: devices.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: P.line.withValues(alpha: 0.4),
                          ),
                          itemBuilder: (_, i) {
                            final d = devices[i];
                            final id = (d['id'] ?? '').toString();
                            final isCurrent = isCurDev(d);
                            final devNameRaw =
                                (d['name'] ?? '').toString().trim();
                            final devName = isCurrent &&
                                    (devNameRaw.isEmpty ||
                                        devNameRaw == '浏览器设备')
                                ? s.effectiveDeviceName
                                : (devNameRaw.isEmpty ? '未知设备' : devNameRaw);
                            final plat = (d['platform'] ?? '').toString();
                            final brow = (d['browser'] ?? '').toString();
                            final seen = _fmtDeviceTime(
                                (d['lastSeen'] ?? '').toString());
                            final isMobile = plat
                                    .toLowerCase()
                                    .contains('android') ||
                                plat.toLowerCase().contains('ios') ||
                                brow.contains('App');
                            final subParts = [
                              if (plat.isNotEmpty) plat,
                              if (brow.isNotEmpty) brow,
                              if (seen.isNotEmpty) seen,
                            ].join(' · ');
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? P.primaryContainer
                                      : P.surfaceHigh,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  isMobile
                                      ? Icons.smartphone_rounded
                                      : Icons.computer_rounded,
                                  size: 19,
                                  color: isCurrent
                                      ? P.onPrimaryContainer
                                      : P.ink2,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      devName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t(13.5,
                                          w: FontWeight.w600, color: P.ink),
                                    ),
                                  ),
                                  if (isCurrent) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: P.primaryContainer,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text('当前',
                                          style: t(10,
                                              w: FontWeight.w700,
                                              color: P.onPrimaryContainer)),
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                subParts.isEmpty ? id : subParts,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: T2.caption,
                              ),
                              trailing: isCurrent
                                  ? IconButton(
                                      icon: Icon(Icons.edit_outlined,
                                          size: 18, color: P.ink2),
                                      tooltip: '重命名本机',
                                      onPressed: () async {
                                        await _renameDeviceDialog();
                                        if (ctx.mounted) setSheet(() {});
                                      },
                                    )
                                  : IconButton(
                                      icon: Icon(Icons.delete_outline_rounded,
                                          size: 20, color: P.ink2),
                                      tooltip: '移除该设备',
                                      onPressed: id.isEmpty
                                          ? null
                                          : () async {
                                              final r = await s.removeDevice(id);
                                              if (!ctx.mounted) return;
                                              setSheet(() {});
                                              if (mounted) {
                                                setState(() {});
                                                showToast(
                                                  context,
                                                  r['success'] == true
                                                      ? '已移除该设备'
                                                      : (r['error'] ?? '移除失败')
                                                          .toString(),
                                                );
                                              }
                                            },
                                    ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 选本地图片 → 上传为头像；成功后 me 已更新（session 内部同步）
  Future<void> _pickAvatar() async {
    if (_uploadingAvatar) return;
    final s = AppSession.I;
    if (!s.hasServer) return;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.image,
        // Android 相册常返回 content:// 而没有真实 path，
        // 直接用字节上传最稳，头像体积小内存也吃得下。
        withData: true,
        allowMultiple: false,
      );
      final file = res?.files.firstOrNull;
      if (file == null || !mounted) return;
      final raw = file.bytes;
      final path = file.path;
      if ((raw == null || raw.isEmpty) && (path == null || path.isEmpty)) {
        showToast(context, '没有读到这张图片');
        return;
      }
      setState(() => _uploadingAvatar = true);
      // 压缩后再传，慢网络下也能一次成功
      final bytes = raw == null ? null : await _shrinkAvatar(raw);
      final r = await s.uploadAvatar(
        // 压缩成 PNG 时文件名必须也是 .png，否则服务端扩展名校验不过
        bytes != null ? null : path,
        bytes: bytes,
        filename: bytes != null ? 'avatar.png' : file.name,
      );
      if (!mounted) return;
      setState(() => _uploadingAvatar = false);
      showToast(context,
          r['success'] == true ? '头像已更新' : '更新失败：${r['error'] ?? '未知原因'}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingAvatar = false);
      showToast(context, '选择图片失败：$e');
    }
  }

  void _openAccountSettings() {
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (ctx) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        _row('更换头像', Icons.add_a_photo_outlined, () { Navigator.pop(ctx); _pickAvatar(); }),
        _row('修改昵称', Icons.edit_outlined, () { Navigator.pop(ctx); _editDisplayNameDialog(); }),
        _row('个性签名', Icons.notes_outlined, () { Navigator.pop(ctx); _editSignatureDialog(); }),
        _row('修改密码', Icons.lock_outline, () { Navigator.pop(ctx); _changePasswordDialog(); }),
        _row('登录设备管理', Icons.devices_outlined, () { Navigator.pop(ctx); _showDevicesSheet(); }),
        _row('设备名称', Icons.smartphone_outlined, () { Navigator.pop(ctx); _renameDeviceDialog(); }),
        _row('更换服务器', Icons.dns_outlined, () { Navigator.pop(ctx); widget.onChangeServer(); }),
        _row('退出登录', Icons.logout, () { Navigator.pop(ctx); widget.onLogout(); }),
      ])),
    ));
  }

  void _openSelfProfile() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: P.surface,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      builder: (_) => const SelfProfileSheet(),
    );
  }

  Widget _row(String title, IconData icon, VoidCallback? onTap, {String? sub}) =>
    InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      child: Row(children: [Icon(icon, size: 20, color: P.primary), const SizedBox(width: 11),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (sub != null) Text(sub, style: T2.caption.copyWith(fontSize: 11)),
        ])), if (onTap != null) Icon(Icons.chevron_right, size: 18, color: P.ink3),
      ])));

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final name = (s.me['displayName'] ?? s.me['username'] ?? '').toString();
    final couple = isCoupleHomeRoom(s.roomState);
    final roomId = (s.roomState['id'] ?? s.roomState['roomId'] ?? '').toString();
    final hasRelation = couple && roomId.isNotEmpty && s.couplePartner.isNotEmpty &&
      s.partnerRoomId.toUpperCase() == roomId.toUpperCase();
    void history() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WatchHistoryScreen(onResume: widget.onResume)));
    void review() {
      final resume = widget.onResume;
      showPersonalYearReview(context,
        onResume: resume == null ? null : (item) => resume(item.raw));
    }

    Widget counter(String label, String value, VoidCallback? action) => Expanded(
      child: InkWell(
        onTap: action,
        borderRadius: BorderRadius.circular(14),
        child: Column(children: [
          Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: P.ink)),
          Text(label, style: T2.caption.copyWith(fontSize: 11)),
        ]),
      ),
    );
    return ListView(padding: EdgeInsets.fromLTRB(17, 0, 17, CapsuleTabBar.floatingBottomSpace(context)), children: [
      SizedBox(height: 58, child: Row(children: [
        Text('我的', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: P.ink)), const Spacer(),
        AppGlassButton(size: 38, icon: Icons.settings_outlined, tooltip: '设置',
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(
            onAccountSettings: _openAccountSettings)))),
      ])),
      Padding(padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 5), child: Row(children: [
        Tooltip(message: '查看本人资料', child: Semantics(button: true,
          child: InkWell(onTap: (s.me['username'] ?? '').toString().isEmpty ? null : _openSelfProfile,
            customBorder: const CircleBorder(), child: FramedAvatar(child: UserAvatar(displayName: name,
              avatarUrl: s.myAvatarUrl, size: 65))))), const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name.isEmpty ? '未登录' : name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text((s.me['signature'] ?? '个人资料').toString(), maxLines: 1,
            overflow: TextOverflow.ellipsis, style: T2.caption.copyWith(fontSize: 12)),
        ])),
        AppGlassButton(size: 36, icon: Icons.edit_outlined, tooltip: '个人资料', onTap: _openAccountSettings),
      ])),
      AppSquircleCard(radius: 22, padding: const EdgeInsets.symmetric(vertical: 12), child: Row(children: [
        counter('看过', s.history.isEmpty ? '—' : s.history.length.toString(), history),
        counter('收藏', LibrarySourceHub.I.favoriteCount?.toString() ?? '—', widget.onFavorites),
        counter('片单', '—', null),
      ])),
      const SizedBox(height: 14),
      AppGroupedSection(radius: 22, dividerIndent: 12, children: [
        _row('个人观影记录', Icons.history, history),
        _row('年度回顾', Icons.calendar_month_outlined, review),
        _row('我的收藏', Icons.bookmark_outline, widget.onFavorites, sub: LibrarySourceHub.I.notices.isEmpty ? '查看本房已授权收藏' : '${LibrarySourceHub.I.notices.length} 部有更新'),
        if (hasRelation)
          _row('我们的记录', Icons.favorite_border_rounded,
            () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CoupleStatsScreen()))),
      ]),
      const SizedBox(height: 14),
      if (hasRelation) AppCoupleSurface(padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('情侣空间', style: T2.titleSmall), const SizedBox(height: 6),
          Text('相册、日记与心情暂未开放', style: T2.caption.copyWith(fontSize: 11)),
        ])), const CoupleOrbitDecoration()]))
      else if (!couple && (s.roomState['id'] ?? s.roomState['roomId'] ?? '').toString().trim().isNotEmpty) AppSquircleCard(radius: 22,
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10), onTap: widget.onRoomManage ?? () => openRoomManagement(context),
        child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(canManageCurrentRoom(s) ? '房间管理' : '房间信息', style: T2.titleSmall), const SizedBox(height: 6),
          Text((s.roomState['name'] ?? s.roomState['id'] ?? s.roomState['roomId']).toString(), maxLines: 1,
            overflow: TextOverflow.ellipsis, style: T2.caption.copyWith(fontSize: 11)),
        ])), const CoupleOrbitDecoration(couple: false)])),
      const SizedBox(height: 14),
      AppGroupedSection(radius: 22, dividerIndent: 12, children: [
        _row('等级与签到', Icons.workspace_premium_outlined, s.growthEnabled ? () => openGrowth(context) : null, sub: s.growthEnabled ? '每日签到 · 等级 · 本房榜' : '本房暂未支持成长'),
        _row('通知', Icons.notifications_none, () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
      ]),
    ]);
  }
}

/// 无交互、无业务语义的静态装饰；语义色随暖粉偏好回退。
class CoupleOrbitDecoration extends StatelessWidget {
  const CoupleOrbitDecoration({super.key, this.couple = true});
  final bool couple;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AppThemeColor.revision,
    builder: (context, _, _) => ExcludeSemantics(child: IgnorePointer(
      child: SizedBox(width: 96, height: 92,
        child: CustomPaint(painter: CoupleOrbitPainter(
          tint: couple ? P.couple : P.primary, surface: couple ? P.coupleContainer : P.primaryContainer, highlight: couple ? P.onCoupleContainer : P.onPrimaryContainer)),
      ),
    )),
  );
}

class CoupleOrbitPainter extends CustomPainter {
  const CoupleOrbitPainter({required this.tint, required this.surface, required this.highlight});
  final Color tint;
  final Color surface;
  final Color highlight;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width * .5, size.height * .5);
    canvas.rotate(-.42);
    final ring = Rect.fromCenter(center: Offset.zero, width: 91, height: 29);
    final orbit = Paint()..style = PaintingStyle.stroke..strokeWidth = 4
      ..color = highlight.withValues(alpha: .48);
    canvas.drawOval(ring, orbit);
    final sphere = Rect.fromCircle(center: Offset.zero, radius: 28);
    canvas.drawCircle(Offset.zero, 28, Paint()..shader = RadialGradient(
      center: const Alignment(-.5, -.6), radius: 1.3,
      colors: [Color.lerp(Colors.white, tint, .18)!, tint, surface],
    ).createShader(sphere));
    canvas.drawArc(ring, 0, 3.141592653589793, false, orbit..color = highlight.withValues(alpha: .8));
    canvas.drawCircle(const Offset(-39, -18), 2.2, Paint()..color = tint);
    canvas.drawCircle(const Offset(37, 19), 1.2, Paint()..color = highlight);
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant CoupleOrbitPainter oldDelegate) =>
      tint != oldDelegate.tint || surface != oldDelegate.surface || highlight != oldDelegate.highlight;
}

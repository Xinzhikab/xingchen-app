import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../update_service.dart';
import '../widgets.dart';
import 'admin.dart';
import 'couple_stats.dart';
import 'media_archive.dart';
import 'settings.dart';
import 'update.dart';
import 'watch_history.dart';

/// 「我的」页：账号卡 + 观看历史（续播）+ 管理入口
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.onLogout,
    required this.onChangeServer,
    this.onResume,
  });

  final VoidCallback onLogout;
  final VoidCallback onChangeServer;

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
    if (AppSession.I.connected) {
      unawaited(AppSession.I.refreshProfile().then((_) {
        if (mounted) setState(() {});
      }));
    }
  }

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

  /// 删除单条观看历史
  Future<void> _confirmDeleteHistoryItem(Map<String, dynamic> h) async {
    final title = resolveHistoryItem(h).title;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('删除观看记录', style: T2.cardTitle),
        content: Text('确定删除「$title」的观看进度记录？',
            style: t(13, color: P.ink2, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final resp = await AppSession.I.deleteWatchHistory(items: [h]);
    if (!mounted) return;
    showToast(
      context,
      resp['success'] == true
          ? '已删除该记录'
          : (resp['error'] ?? '删除失败').toString(),
    );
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
      if (file == null) return;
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

  /// 「我们的记录」副标题：有数据就显示累计时长，没数据就给引导语。
  ///
  /// 放这里而不是页面里算：用户一进「我的」就能看到一起看了多久，
  /// 不用点进去才知道有没有记录。
  String _coupleSubtitle() {
    final cs = AppSession.I.coupleStats;
    final sec = (cs['togetherSeconds'] as num?)?.toInt() ?? 0;
    if (sec <= 0) return '和 TA 一起看过的都会记在这里';
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    return h > 0 ? '已经一起看了 $h 小时 $m 分' : '已经一起看了 $m 分钟';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final name = (s.me['displayName'] ?? s.me['username'] ?? '').toString();
    final username = (s.me['username'] ?? '').toString();

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: P.primary,
        onRefresh: () => AppSession.I.refreshProfile().then((_) {
          if (mounted) setState(() {});
        }),
        child: ListView(
          padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 0),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('我的', style: T2.pageTitle),
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: P.surfaceHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(username.isEmpty ? '未登录' : username,
                    style: T2.labelSmall.copyWith(color: P.ink2)),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 账号 Hero Tonal Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: P.primaryContainer,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                // 点头像换头像
                Pressable(
                  onTap: _pickAvatar,
                  child: Stack(
                    children: [
                      UserAvatar(
                        displayName: name.isEmpty ? username : name,
                        avatarUrl: s.myAvatarUrl,
                        size: 58,
                        background: P.primary,
                        foreground: P.onPrimary,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: P.primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: P.primaryContainer, width: 2),
                          ),
                          child: Icon(Icons.edit_rounded,
                              size: 11, color: P.onPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: _editDisplayNameDialog,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  name.isEmpty ? username : name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t(18,
                                      w: FontWeight.w800,
                                      color: P.onPrimaryContainer),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.edit_outlined,
                                size: 15,
                                color: P.onPrimaryContainer
                                    .withValues(alpha: 0.72),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      GestureDetector(
                        onTap: _editSignatureDialog,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  (s.me['signature'] ?? '').toString().trim().isEmpty
                                      ? '点击添加个性签名…'
                                      : (s.me['signature'] ?? '').toString().trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t(
                                    12,
                                    w: FontWeight.w500,
                                    color: P.onPrimaryContainer.withValues(
                                      alpha: (s.me['signature'] ?? '')
                                              .toString()
                                              .trim()
                                              .isEmpty
                                          ? 0.55
                                          : 0.82,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: P.onPrimaryContainer
                                  .withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '房间 ${(s.roomState['id'] ?? '--')}',
                              style: T2.labelSmall
                                  .copyWith(color: P.onPrimaryContainer),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: s.connected
                                  ? P.primary
                                  : P.onPrimaryContainer
                                      .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              s.connected ? '已连接' : '重连中',
                              style: T2.labelSmall.copyWith(
                                color: s.connected
                                    ? P.onPrimary
                                    : P.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 设置 + 我们的记录 合并分组卡
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: P.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.settings_outlined,
                              size: 20, color: P.onSecondaryContainer),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('设置', style: T2.rowTitle),
                              const SizedBox(height: 2),
                              Text('主题颜色 · 播放页参数 · 观影提醒',
                                  style: t(11.5,
                                      w: FontWeight.w500, color: P.ink3)),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            size: 20, color: P.ink3),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 64,
                  endIndent: 16,
                  color: P.line.withValues(alpha: 0.45),
                ),
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const CoupleStatsScreen()),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: P.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Icon(Icons.favorite_outline_rounded,
                                size: 20, color: P.onPrimaryContainer),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('我们的记录', style: T2.rowTitle),
                              const SizedBox(height: 2),
                              Text(_coupleSubtitle(),
                                  style: T2.tabular(t(11.5,
                                      w: FontWeight.w500, color: P.ink3))),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            size: 20, color: P.ink3),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 64,
                  endIndent: 16,
                  color: P.line.withValues(alpha: 0.45),
                ),
                InkWell(
                  onTap: _changePasswordDialog,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: P.surfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.lock_outline_rounded,
                              size: 20, color: P.ink2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('修改密码', style: T2.rowTitle),
                              const SizedBox(height: 2),
                              Text('更新当前账号登录密码',
                                  style: t(11.5,
                                      w: FontWeight.w500, color: P.ink3)),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            size: 20, color: P.ink3),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 64,
                  endIndent: 16,
                  color: P.line.withValues(alpha: 0.45),
                ),
                InkWell(
                  onTap: _showDevicesSheet,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: P.surfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.devices_outlined,
                              size: 20, color: P.ink2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('登录设备管理', style: T2.rowTitle),
                              const SizedBox(height: 2),
                              Text(
                                '共 ${(s.me['devices'] is List) ? (s.me['devices'] as List).length : 0} 台已记录设备 · 可查看或踢出',
                                style: T2.tabular(t(11.5,
                                    w: FontWeight.w500, color: P.ink3)),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            size: 20, color: P.ink3),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 64,
                  endIndent: 16,
                  color: P.line.withValues(alpha: 0.45),
                ),
                ListenableBuilder(
                  listenable: UpdateService.I,
                  builder: (context, _) {
                    final u = UpdateService.I;
                    final latest = u.latestRelease;
                    final hasNew = u.hasUpdate && latest != null;
                    return InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const UpdateScreen()),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                        child: Row(
                          children: [
                            Badge(
                              isLabelVisible: hasNew,
                              smallSize: 8,
                              backgroundColor: const Color(0xFFEF4444),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: hasNew
                                      ? P.primary.withValues(alpha: 0.14)
                                      : P.surfaceHigh,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.system_update_rounded,
                                  size: 20,
                                  color: hasNew ? P.primary : P.ink2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text('检查更新', style: T2.rowTitle),
                                      if (hasNew) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEF4444)
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            'NEW v${latest.version}',
                                            style: t(
                                              10.5,
                                              w: FontWeight.w800,
                                              color: const Color(0xFFDC2626),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    hasNew
                                        ? '发现新版本 v${latest.version} · 点击在线下载升级'
                                        : (u.currentVersion.isNotEmpty
                                            ? '当前 v${u.currentVersion} · 查看更新日志与在线升级'
                                            : '查看更新日志与在线下载安装新版本'),
                                    style: t(11.5,
                                        w: FontWeight.w500, color: P.ink3),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded,
                                size: 20, color: P.ink3),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // 观看历史（精选前 5 条，点右上角或底部看完整历史与筛选）
          SectionHeader(
            title: '观看历史',
            trailing: s.history.isEmpty ? '' : '全部 (${s.history.length}) ›',
            onTrailing: s.history.isEmpty
                ? null
                : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            WatchHistoryScreen(onResume: widget.onResume),
                      ),
                    ),
          ),
          const SizedBox(height: 10),
          Builder(builder: (_) {
            final resolved = sortedResolvedHistory();
            final preview = resolved.take(5).toList();
            if (preview.isEmpty) {
              return Container(
                padding: const EdgeInsets.symmetric(vertical: 22),
                decoration: BoxDecoration(
                  color: P.surface,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Center(child: Text('还没有观看记录', style: T2.caption)),
              );
            }
            return Column(
              children: [
                Material(
                  color: P.surface,
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < preview.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            thickness: 1,
                            indent: 76,
                            endIndent: 16,
                            color: P.line.withValues(alpha: 0.45),
                          ),
                        WatchHistoryTile(
                          item: preview[i],
                          onLongPress: () =>
                              _confirmDeleteHistoryItem(preview[i].raw),
                          onDelete: () =>
                              _confirmDeleteHistoryItem(preview[i].raw),
                          onTap: () async {
                            final handler = widget.onResume;
                            if (handler == null) {
                              showToast(context, '当前页面无法续播');
                              return;
                            }
                            await handler(preview[i].raw);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                if (resolved.length > 5) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              WatchHistoryScreen(onResume: widget.onResume),
                        ),
                      ),
                      icon: const Icon(Icons.history_rounded, size: 18),
                      label: Text('查看全部 ${resolved.length} 条历史 · 搜索/批量清理'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ],
              ],
            );
          }),
          const SizedBox(height: 18),

          // 操作
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AdminScreen()),
                  ),
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('房间管理'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const MediaArchiveListScreen()),
                  ),
                  icon: const Icon(Icons.forum_outlined),
                  label: const Text('弹幕与聊天归档'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: widget.onChangeServer,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide(color: P.line),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('更换服务器'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonal(
                  onPressed: widget.onLogout,
                  style: FilledButton.styleFrom(
                    backgroundColor: P.errorContainer,
                    foregroundColor: P.onErrorContainer,
                    minimumSize: const Size(0, 48),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('退出登录'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
      ),
    );
  }
}

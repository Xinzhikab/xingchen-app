import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:qr/qr.dart';

import '../live_service.dart';
import '../log.dart';
import '../player/live_danmaku_client.dart';
import '../player/live_shield_sheet.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'room.dart';

/// 独立「一起看直播」通道（B站 + 抖音）。
///
/// 不混入影视片库与观影记录；既可以从「片源」页进入，也可从房间内点「换台」打开。
class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key, this.inRoom = false});

  /// `true` 时由 `RoomScreen` 内部打开，选台后直接 pop 回播放页即可。
  final bool inRoom;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final _input = TextEditingController();
  LivePlatform _platform = LivePlatform.bilibili;
  LivePlatform? _filterPlatform;
  bool _showOffline = false;
  bool _busy = false;
  bool _refreshingFavs = false;
  bool _starting = false;
  String _startingKey = '';
  String _localFilter = '';
  String _hintMsg = '';
  List<LiveRoomInfo> _results = const [];

  /// 剪贴板里检测到伴侣发来的 `SWLIVE1:` 配置口令时展示一键导入横幅
  String? _clipboardShareCode;
  String _clipboardDesc = '';
  static String _dismissedShareCode = '';

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await LiveService.I.ensureLoaded();
    if (!mounted) return;
    setState(() {});
    unawaited(_checkClipboardShareCode());
    if (LiveService.I.favorites.isNotEmpty) {
      unawaited(_refreshFavs());
    }
  }

  Future<void> _checkClipboardShareCode() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = (clip?.text ?? '').trim();
      if (text.isEmpty || text == _dismissedShareCode) return;
      final preview = LiveService.previewShareCode(text);
      if (preview == null || !mounted) return;
      final parts = <String>[];
      final favs = preview['favorites'];
      if (favs is List && favs.isNotEmpty) parts.add('${favs.length} 位主播');
      if (preview['webdav'] is Map) parts.add('WebDAV 同步配置');
      if (preview['cookies'] is Map && (preview['cookies'] as Map).isNotEmpty) {
        parts.add('平台 Cookie');
      }
      final shields = preview['shieldWords'];
      if (shields is List && shields.isNotEmpty) {
        parts.add('${shields.length} 条屏蔽词');
      }
      if (parts.isEmpty) return;
      setState(() {
        _clipboardShareCode = text;
        _clipboardDesc = parts.join(' + ');
      });
    } catch (_) {}
  }

  Future<void> _refreshFavs() async {
    if (_refreshingFavs) return;
    setState(() => _refreshingFavs = true);
    await LiveService.I.refreshFavoritesStatus();
    if (mounted) setState(() => _refreshingFavs = false);
  }

  Future<void> _submitQuery() async {
    final raw = _input.text.trim();
    if (raw.isEmpty) {
      setState(() => _hintMsg = '输入房间号、B站主播名，或粘贴直播间链接');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _hintMsg = '';
      _results = const [];
    });

    final svc = LiveService.I;
    final parsed = await svc.parseUserInput(raw, preferredPlatform: _platform);
    if (parsed != null) {
      if (_platform != parsed.platform && mounted) {
        setState(() => _platform = parsed.platform);
      }
      final info = await svc.fetchRoomInfo(parsed.platform, parsed.roomId);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (info == null) {
          _results = const [];
          _hintMsg =
              '没查到 ${parsed.platform.label} 房间「${parsed.roomId}」，${parsed.platform == LivePlatform.douyin ? '抖音可尝试粘完整分享链接或在右上角同步配置' : '请确认房间号是否正确'}';
        } else {
          _results = [info];
        }
      });
      return;
    }

    if (_platform == LivePlatform.bilibili) {
      final list = await svc.searchLiveRooms(LivePlatform.bilibili, raw);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _results = list;
        if (list.isEmpty) {
          _hintMsg = '没搜到正在开播的「$raw」，也可以直接输入 B站直播间号';
        }
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _busy = false;
      _hintMsg = '抖音请直接输入房间号（web_rid），或在抖音直播间点「分享 → 复制链接」后整段粘贴进来';
    });
  }

  Future<void> _watchTogether(LiveRoomInfo info) async {
    if (_starting) return;
    final s = AppSession.I;
    if (s.roomState.isEmpty) {
      showToast(context, '请先在「一起看」进入房间后再开启直播');
      return;
    }
    setState(() {
      _starting = true;
      _startingKey = '${info.platform.id}:${info.roomId}';
    });
    try {
      final fakeUrl = LiveService.fakeUrl(info.platform, info.roomId);
      final qDesc = LiveService.quarkDescriptor(info.platform, info.roomId);
      final name = LiveService.formatSyncTitle(info);
      final resp = await s.playRemote(
        url: fakeUrl,
        quarkPath: qDesc,
        name: name,
      );
      if (!mounted) return;
      if (resp['success'] != true) {
        showToast(
          context,
          (resp['error'] ?? resp['message'] ?? '切播失败').toString(),
        );
        return;
      }
      Log.i('live', '发起同步直播 ${info.platform.id}/${info.roomId} name=$name');
      await LiveService.I.upsertFavoriteMeta(info);
      if (!mounted) return;
      if (widget.inRoom) {
        Navigator.of(context).pop(true);
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const RoomScreen(entry: 'live')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _starting = false;
          _startingKey = '';
        });
      }
    }
  }

  // ============================================================
  //  Simple Live WebDAV / 本地文件同步（只导入 B站 + 抖音）
  // ============================================================

  Future<void> _openWebDavSyncSheet() async {
    await LiveService.I.ensureLoaded();
    if (!mounted) return;
    final s = AppSession.I;
    final urlCtrl = TextEditingController(text: LiveService.I.webdavUrl);
    final dirCtrl = TextEditingController(text: LiveService.I.webdavDir);
    final userCtrl = TextEditingController(text: LiveService.I.webdavUser);
    final passCtrl = TextEditingController(text: LiveService.I.webdavPass);
    var syncing = false;
    var statusText = '';
    var isErr = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheet) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx2).viewInsets.bottom,
          ),
          child: Container(
            decoration: ShapeDecoration(
              color: P.surface,
              shape: P.squircleTop(P.rCardLg),
            ),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: P.line,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Simple Live WebDAV 同步',
                          style: T2.cardTitle,
                        ),
                      ),
                      if (s.quarkBase.isNotEmpty)
                        TextButton.icon(
                          onPressed: () {
                            final base = s.quarkBase.replaceAll(
                              RegExp(r'/+$'),
                              '',
                            );
                            urlCtrl.text = '$base/dav';
                            if (userCtrl.text.trim().isEmpty &&
                                s.quarkUser.isNotEmpty) {
                              userCtrl.text = s.quarkUser;
                            }
                            if (passCtrl.text.isEmpty &&
                                s.quarkPass.isNotEmpty) {
                              passCtrl.text = s.quarkPass;
                            }
                            setSheet(() {});
                          },
                          icon: const Icon(Icons.bolt_rounded, size: 16),
                          label: const Text('用当前 OpenList'),
                        ),
                    ],
                  ),
                  Text(
                    '只导入 B站 和 抖音 关注列表（支持 Simple Live 的 backup.zip / simple_live_profile.json / follow.json），其它平台会自动跳过。',
                    style: T2.caption.copyWith(height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  TicketField(
                    controller: urlCtrl,
                    label: 'WebDAV 地址（如坚果云或 OpenList /dav）',
                    hint: 'https://dav.jianguoyun.com/dav',
                    icon: Icons.cloud_outlined,
                    keyboard: TextInputType.url,
                  ),
                  const SizedBox(height: 10),
                  TicketField(
                    controller: dirCtrl,
                    label: '同步目录（Simple Live 默认 /simple_live_app）',
                    hint: '/simple_live_app',
                    icon: Icons.folder_outlined,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TicketField(
                          controller: userCtrl,
                          label: '账号',
                          hint: 'WebDAV 用户名',
                          icon: Icons.person_outline,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TicketField(
                          controller: passCtrl,
                          label: '密码 / 应用密码',
                          hint: 'WebDAV 密码',
                          icon: Icons.lock_outline,
                          obscure: true,
                        ),
                      ),
                    ],
                  ),
                  if (statusText.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      statusText,
                      style: t(
                        12,
                        w: FontWeight.w600,
                        color: isErr ? P.danger : P.primary,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: PillButton(
                          label: syncing ? '同步中…' : '从 WebDAV 拉取关注',
                          loading: syncing,
                          height: 46,
                          onTap: syncing
                              ? null
                              : () async {
                                  setSheet(() {
                                    syncing = true;
                                    statusText = '';
                                    isErr = false;
                                  });
                                  final r = await LiveService.I
                                      .syncFromSimpleLiveWebDav(
                                        url: urlCtrl.text,
                                        dir: dirCtrl.text,
                                        user: userCtrl.text,
                                        pass: passCtrl.text,
                                      );
                                  if (!ctx2.mounted) return;
                                  if (r.summary == null) {
                                    setSheet(() {
                                      syncing = false;
                                      statusText = r.error;
                                      isErr = true;
                                    });
                                    return;
                                  }
                                  final sm = r.summary!;
                                  setSheet(() {
                                    syncing = false;
                                    statusText = _formatImportMsg(sm);
                                    isErr = false;
                                  });
                                  if (mounted) {
                                    setState(() {});
                                    unawaited(_refreshFavs());
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: syncing
                          ? null
                          : () async {
                              final picked = await FilePicker.platform
                                  .pickFiles(
                                    type: FileType.custom,
                                    allowedExtensions: const ['json', 'zip'],
                                    withData: true,
                                  );
                              final f = picked?.files.firstOrNull;
                              if (f == null) return;
                              Uint8List? bytes = f.bytes;
                              if (bytes == null && f.path != null) {
                                bytes = await File(f.path!).readAsBytes();
                              }
                              if (bytes == null) return;
                              final r = await LiveService.I
                                  .importFromSimpleLiveBytes(
                                    bytes,
                                    filename: f.name,
                                  );
                              if (!ctx2.mounted) return;
                              if (r.summary == null) {
                                setSheet(() {
                                  statusText = r.error;
                                  isErr = true;
                                });
                              } else {
                                setSheet(() {
                                  statusText = _formatImportMsg(r.summary!);
                                  isErr = false;
                                });
                                if (mounted) {
                                  setState(() {});
                                  unawaited(_refreshFavs());
                                }
                              }
                            },
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('或选本地 Simple Live 导出文件 (.json / .zip)'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    urlCtrl.dispose();
    dirCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
  }

  static String _formatImportMsg(LiveImportSummary sm) {
    final skipTxt = sm.skippedOther > 0 ? '，跳过其他平台 ${sm.skippedOther} 位' : '';
    final shieldTxt = sm.shieldWordsTotal > 0
        ? '；同步屏蔽词 ${sm.shieldWordsTotal} 条（新增 ${sm.shieldWordsAdded}）'
        : '';
    if (sm.totalImported == 0 &&
        sm.skippedOther == 0 &&
        sm.shieldWordsTotal > 0) {
      return '已同步弹幕屏蔽词 ${sm.shieldWordsTotal} 条（新增 ${sm.shieldWordsAdded}）';
    }
    final ckTxt = sm.cookiesImported
        ? '；同时已从备份恢复 Cookie'
        : '（Simple Live WebDAV 默认不带 Cookie；B站如需原画点右上角扫码登录）';
    return '已导入 B站 ${sm.biliCount} 位、抖音 ${sm.douyinCount} 位主播'
        '（新增 ${sm.added}、更新 ${sm.updated}$skipTxt）$shieldTxt$ckTxt';
  }

  // ============================================================
  //  账号与伴侣零门槛配置：B站扫码 + 分享口令 + 手动 Cookie
  // ============================================================

  Future<void> _openAccountAndShareSheet() async {
    await LiveService.I.ensureLoaded();
    await LiveDanmakuPrefs.I.ensureLoaded();
    if (!mounted) return;
    final biliCtrl = TextEditingController(text: LiveService.I.biliCookie);
    final douyinCtrl = TextEditingController(text: LiveService.I.douyinCookie);
    var showAdvanced = false;
    var incFavs = true;
    var incDav = LiveService.I.webdavUrl.isNotEmpty;
    var incCookie =
        LiveService.I.biliCookie.isNotEmpty ||
        LiveService.I.douyinCookie.isNotEmpty;
    var incShield = LiveDanmakuPrefs.I.shieldCount > 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheet) {
          final hasBiliCookie = LiveService.I.biliCookie.isNotEmpty;
          final hasDouyinCookie = LiveService.I.douyinCookie.isNotEmpty;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx2).viewInsets.bottom,
            ),
            child: Container(
              decoration: ShapeDecoration(
                color: P.surface,
                shape: P.squircleTop(P.rCardLg),
              ),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: P.line,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    Text('直播账号与伴侣一键同步', style: T2.cardTitle),
                    const SizedBox(height: 4),
                    Text(
                      '平时不登录也能看公开直播。若想解锁 B站高画质或遇到抖音风控，点下方「B站扫码登录」或让伴侣发一个口令即可，不用找浏览器 Cookie。',
                      style: T2.caption.copyWith(height: 1.45),
                    ),
                    const SizedBox(height: 14),

                    // 1. B站扫码登录卡片
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFB7299).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFFFB7299)
                              .withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.qr_code_2_rounded,
                            size: 28,
                            color: Color(0xFFFB7299),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  hasBiliCookie
                                      ? 'B站已登录（Cookie 已保存）'
                                      : 'B站 App 扫码登录',
                                  style: t(
                                    13.5,
                                    w: FontWeight.w700,
                                    color: P.ink,
                                  ),
                                ),
                                Text(
                                  '可存图给本机 B站 扫一扫，或另一台手机直接扫',
                                  style: T2.caption,
                                ),
                              ],
                            ),
                          ),
                          FilledButton(
                            onPressed: () async {
                              await _showBiliQrLoginDialog();
                              biliCtrl.text = LiveService.I.biliCookie;
                              incCookie =
                                  LiveService.I.biliCookie.isNotEmpty ||
                                  LiveService.I.douyinCookie.isNotEmpty;
                              if (ctx2.mounted) setSheet(() {});
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFFB7299),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 34),
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              hasBiliCookie ? '重新扫码' : '扫码登录',
                              style: t(
                                12,
                                w: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 2. 伴侣零门槛分享/导入卡片
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: P.secondaryContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '发给伴侣 / 一键导入',
                            style: t(13.5, w: FontWeight.w700, color: P.ink),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '生成一条「SWLIVE1:」口令发微信，对象打开这页就会自动提示导入。',
                            style: T2.caption.copyWith(height: 1.4),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              FilterChip(
                                label: const Text('收藏主播'),
                                selected: incFavs,
                                onSelected: (v) => setSheet(() => incFavs = v),
                              ),
                              FilterChip(
                                label: const Text('WebDAV 配置'),
                                selected: incDav,
                                onSelected: (v) => setSheet(() => incDav = v),
                              ),
                              FilterChip(
                                label: Text(
                                  hasBiliCookie || hasDouyinCookie
                                      ? '携带登录 Cookie'
                                      : '暂无 Cookie',
                                ),
                                selected: incCookie,
                                onSelected: (v) =>
                                    setSheet(() => incCookie = v),
                              ),
                              FilterChip(
                                label: Text(
                                  '屏蔽词 (${LiveDanmakuPrefs.I.shieldCount})',
                                ),
                                selected: incShield,
                                onSelected: (v) =>
                                    setSheet(() => incShield = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  onPressed: () async {
                                    final code = await LiveService.I
                                        .exportShareCode(
                                          includeFavorites: incFavs,
                                          includeWebDav: incDav,
                                          includeCookies: incCookie,
                                          includeShieldWords: incShield,
                                        );
                                    await Clipboard.setData(
                                      ClipboardData(text: code),
                                    );
                                    _dismissedShareCode = code;
                                    if (!mounted) return;
                                    showToast(context, '已复制分享口令，直接微信发给伴侣即可');
                                  },
                                  icon: const Icon(
                                    Icons.ios_share_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('复制配置口令'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () async {
                                    Navigator.pop(ctx2);
                                    await _openImportShareDialog();
                                  },
                                  icon: const Icon(
                                    Icons.download_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('导入口令'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // 3. 高级：手工贴 Cookie（折叠）
                    InkWell(
                      onTap: () => setSheet(() => showAdvanced = !showAdvanced),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Icon(
                              showAdvanced
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 20,
                              color: P.ink2,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '高级：手动粘贴浏览器 Cookie',
                              style: t(12.5, w: FontWeight.w600, color: P.ink2),
                            ),
                            const Spacer(),
                            if (hasDouyinCookie)
                              Text(
                                '抖音已配',
                                style: t(
                                  11,
                                  w: FontWeight.w600,
                                  color: P.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (showAdvanced) ...[
                      const SizedBox(height: 6),
                      Text(
                        'B站 Cookie（可选）',
                        style: t(12, w: FontWeight.w700, color: P.ink),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: biliCtrl,
                        maxLines: 2,
                        style: t(12, color: P.ink),
                        decoration: InputDecoration(
                          hintText: 'SESSDATA=...; buvid3=...',
                          filled: true,
                          fillColor: P.surfaceAlt,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(P.rField),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '抖音 Cookie（可选，默认会自动获取访客 ttwid）',
                        style: t(12, w: FontWeight.w700, color: P.ink),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: douyinCtrl,
                        maxLines: 2,
                        style: t(12, color: P.ink),
                        decoration: InputDecoration(
                          hintText: 'ttwid=...; __ac_nonce=...',
                          filled: true,
                          fillColor: P.surfaceAlt,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(P.rField),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: PillButton(
                          label: '保存手动 Cookie',
                          height: 44,
                          onTap: () async {
                            await LiveService.I.saveCookies(
                              bilibili: biliCtrl.text,
                              douyin: douyinCtrl.text,
                            );
                            if (ctx2.mounted) Navigator.pop(ctx2);
                            if (mounted) showToast(context, '已保存直播 Cookie');
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    biliCtrl.dispose();
    douyinCtrl.dispose();
  }

  Future<void> _showBiliQrLoginDialog() async {
    final init = await LiveService.I.startBiliQrLogin();
    if (!mounted) return;
    if (init.error.isNotEmpty || init.url.isEmpty) {
      showToast(context, init.error.isEmpty ? '无法生成二维码' : init.error);
      return;
    }

    final qrCode = QrCode(payload: QrPayload.fromString(init.url));
    final qrImg = QrImage(qrCode);
    var status = '打开手机 B站 App 扫一扫确认登录';
    var done = false;
    var expired = false;
    Timer? poller;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx2, setDlg) {
          poller ??= Timer.periodic(const Duration(seconds: 2), (t) async {
            if (done || expired) {
              t.cancel();
              return;
            }
            final res = await LiveService.I.pollBiliQrLogin(init.qrcodeKey);
            if (!dctx2.mounted) {
              t.cancel();
              return;
            }
            if (res.done) {
              done = true;
              t.cancel();
              setDlg(() => status = res.message);
              await Future<void>.delayed(const Duration(milliseconds: 600));
              if (dctx2.mounted) Navigator.pop(dctx2);
              if (mounted) showToast(context, 'B站扫码登录成功');
            } else if (res.code == 86090) {
              setDlg(() => status = '已扫码，请在 B站 App 上点「确认登录」');
            } else if (res.code == 86038) {
              expired = true;
              t.cancel();
              setDlg(() => status = '二维码已过期，请关掉重试');
            }
          });

          return AlertDialog(
            shape: P.squircle(P.rCardLg),
            title: const Text('B站 App 扫码登录'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SizedBox(
                    width: 196,
                    height: 196,
                    child: CustomPaint(painter: _QrPainter(qrImg)),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  status,
                  textAlign: TextAlign.center,
                  style: t(12.5, w: FontWeight.w600, color: P.ink2),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => _saveQrToGallery(qrImg),
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: const Text('存图到相册（方便本机 B站 扫一扫）'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  poller?.cancel();
                  Navigator.pop(dctx2);
                },
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    );
    poller?.cancel();
  }

  Future<void> _saveQrToGallery(QrImage qrImg) async {
    try {
      const size = 480.0;
      const pad = 36.0;
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec, const Rect.fromLTWH(0, 0, size, size));
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, size, size),
        Paint()..color = Colors.white,
      );
      canvas.save();
      canvas.translate(pad, pad);
      _QrPainter(qrImg)
          .paint(canvas, const Size(size - pad * 2, size - pad * 2));
      canvas.restore();
      final pic = rec.endRecording();
      final img = await pic.toImage(size.toInt(), size.toInt());
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();
      try {
        await Gal.putImageBytes(bytes, name: 'bili_login_qr.png');
      } on GalException {
        final ok = await Gal.requestPermission();
        if (!ok) {
          if (mounted) showToast(context, '请允许相册权限后再保存');
          return;
        }
        await Gal.putImageBytes(bytes, name: 'bili_login_qr.png');
      }
      if (mounted) showToast(context, '已保存二维码到相册 → 打开 B站 扫一扫选相册图');
    } catch (e) {
      if (mounted) showToast(context, '保存失败：$e');
    }
  }

  Future<void> _openImportShareDialog([String initial = '']) async {
    final ctrl = TextEditingController(text: initial);
    if (initial.isEmpty) {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final clipTxt = (clip?.text ?? '').trim();
      if (LiveService.previewShareCode(clipTxt) != null) {
        ctrl.text = clipTxt;
      }
    }
    if (!mounted) {
      ctrl.dispose();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        shape: P.squircle(P.rCardLg),
        title: const Text('导入伴侣分享口令'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '把伴侣发来的「SWLIVE1:...」口令粘到下面，关注列表、WebDAV 和登录凭据会一步配好：',
              style: T2.caption.copyWith(height: 1.4),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              maxLines: 3,
              style: t(11.5, color: P.ink),
              decoration: InputDecoration(
                hintText: 'SWLIVE1:...',
                filled: true,
                fillColor: P.surfaceAlt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(P.rField),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('一键导入'),
          ),
        ],
      ),
    );
    final raw = ctrl.text;
    ctrl.dispose();
    if (ok != true) return;
    await _applyShareCode(raw);
  }

  Future<void> _applyShareCode(String raw) async {
    final res = await LiveService.I.importShareCode(raw);
    if (!mounted) return;
    if (res.error.isNotEmpty) {
      showToast(context, res.error);
      return;
    }
    _dismissedShareCode = raw;
    setState(() {
      _clipboardShareCode = null;
      _clipboardDesc = '';
    });
    final pieces = <String>[
      if (res.summary != null) _formatImportMsg(res.summary!),
      if (res.hasWebDav) 'WebDAV 已配置',
      if (res.hasCookies) 'Cookie 已导入',
      if (res.summary == null && res.shieldWordsAdded > 0)
        '新增 ${res.shieldWordsAdded} 条屏蔽词',
    ];
    showToast(context, pieces.isEmpty ? '已导入配置' : pieces.join('；'));
    unawaited(_refreshFavs());
  }

  Future<void> _pasteAndQuery() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final txt = (clip?.text ?? '').trim();
    if (!mounted) return;
    if (txt.isEmpty) {
      showToast(context, '剪贴板里还没有链接或房间号');
      return;
    }
    _input.text = txt;
    setState(() => _localFilter = txt);
    await _submitQuery();
  }

  @override
  Widget build(BuildContext context) {
    final allFavs = LiveService.I.favorites;
    final biliCount = allFavs
        .where((e) => e.platform == LivePlatform.bilibili)
        .length;
    final douyinCount = allFavs
        .where((e) => e.platform == LivePlatform.douyin)
        .length;

    final q = _localFilter.trim().toLowerCase();
    final filteredFavs = allFavs.where((e) {
      if (_filterPlatform != null && e.platform != _filterPlatform) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = '${e.anchorName} ${e.title} ${e.roomId} ${e.areaName}'
            .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    final liveList = filteredFavs.where((e) => e.living).toList();
    final offlineList = filteredFavs.where((e) => !e.living).toList();
    final offlineExpanded = _showOffline || liveList.isEmpty || q.isNotEmpty;

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 4,
        title: Text(
          '一起看直播',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: T2.titleLarge,
        ),
        actions: [
          AppGlassButton(
            tooltip: '刷新开播状态',
            onTap: _refreshingFavs ? null : _refreshFavs,
            size: 40,
            child: _refreshingFavs
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: P.primary,
                    ),
                  )
                : Icon(Icons.refresh_rounded, color: P.ink2),
          ),
          AppGlassButton(
            tooltip: '弹幕屏蔽词',
            onTap: () => showLiveShieldWordsSheet(context),
            size: 40,
            icon: Icons.block_rounded,
            foregroundColor: P.ink2,
          ),
          AppGlassButton(
            tooltip: 'Simple Live WebDAV 同步',
            onTap: _openWebDavSyncSheet,
            size: 40,
            icon: Icons.cloud_sync_rounded,
            foregroundColor: P.ink2,
          ),
          AppGlassButton(
            tooltip: '扫码登录与伴侣同步',
            onTap: _openAccountAndShareSheet,
            size: 40,
            icon: Icons.qr_code_scanner_rounded,
            foregroundColor: P.ink2,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refreshFavs,
          color: P.primary,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 600 ? 3 : 2;
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 32),
                children: [
                  if (_clipboardShareCode != null) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                      decoration: BoxDecoration(
                        color: P.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: P.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 20,
                            color: P.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '检测到伴侣发来的直播配置',
                                  style: t(
                                    13,
                                    w: FontWeight.w700,
                                    color: P.ink,
                                  ),
                                ),
                                Text(_clipboardDesc, style: T2.caption),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _dismissedShareCode = _clipboardShareCode!;
                              _clipboardShareCode = null;
                            }),
                            child: const Text('忽略'),
                          ),
                          FilledButton(
                            onPressed: () =>
                                _applyShareCode(_clipboardShareCode!),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              '导入',
                              style: t(
                                12,
                                w: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // ---- 统一搜索 / 过滤 / 粘贴链接栏 ----
                  AppSquircleCard(
                    radius: P.rField,
                    border: BorderSide(color: P.line.withValues(alpha: 0.65)),
                    padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 19, color: P.ink3),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _input,
                            style: t(13.5, color: P.ink),
                            textInputAction: TextInputAction.search,
                            onChanged: (v) => setState(() {
                              _localFilter = v;
                              if (v.trim().isEmpty) {
                                _hintMsg = '';
                              }
                            }),
                            onSubmitted: (_) => _submitQuery(),
                            decoration: InputDecoration(
                              hintText: '筛收藏主播 / 输房号 / 粘 B站·抖音链接',
                              hintStyle: t(13, color: P.ink3),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 11,
                              ),
                            ),
                          ),
                        ),
                        if (_localFilter.isEmpty)
                          TextButton.icon(
                            onPressed: _busy ? null : _pasteAndQuery,
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 15,
                            ),
                            label: const Text('粘贴'),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          )
                        else
                          IconButton(
                            onPressed: () {
                              _input.clear();
                              setState(() {
                                _localFilter = '';
                                _hintMsg = '';
                                _results = const [];
                              });
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: P.ink3,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),

                  // 当用户输入搜索词或链接时，展示紧凑的全网搜/解析操作条
                  if (_localFilter.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final p in LivePlatform.values) ...[
                          _platformPill(p),
                          const SizedBox(width: 6),
                        ],
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: _busy ? null : _submitQuery,
                          icon: _busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.travel_explore_rounded,
                                  size: 15,
                                ),
                          label: Text(
                            _platform == LivePlatform.bilibili
                                ? '搜 B站房间'
                                : '解析抖音房号',
                            style: t(
                              12,
                              w: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ],
                    ),
                  ],

                  if (_hintMsg.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      _hintMsg,
                      style: t(
                        12,
                        w: FontWeight.w500,
                        color: P.ink2,
                        height: 1.45,
                      ),
                    ),
                  ],

                  // ---- 搜索与解析结果 ----
                  if (_results.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    SectionHeader(
                      title: '查找结果 (${_results.length})',
                      trailing: '清除',
                      onTrailing: () => setState(() => _results = const []),
                    ),
                    const SizedBox(height: 10),
                    _liveGrid(_results, cols),
                  ],

                  // ---- 收藏平台筛选栏 ----
                  if (allFavs.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _filterChip(null, '全部 (${allFavs.length})'),
                          const SizedBox(width: 8),
                          _filterChip(LivePlatform.bilibili, 'B站 ($biliCount)'),
                          const SizedBox(width: 8),
                          _filterChip(LivePlatform.douyin, '抖音 ($douyinCount)'),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // ---- 空态 ----
                  if (allFavs.isEmpty)
                    AppSquircleCard(
                      padding: const EdgeInsets.symmetric(
                        vertical: 28,
                        horizontal: 18,
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: P.secondaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.tv_rounded,
                              size: 26,
                              color: P.onSecondaryContainer,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text('还没有收藏主播', style: t(14.5, w: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text(
                            '支持从 Simple Live WebDAV 一键导入 B站/抖音关注，或收伴侣发来的口令直接同步',
                            textAlign: TextAlign.center,
                            style: T2.caption.copyWith(height: 1.45),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _openWebDavSyncSheet,
                                icon: const Icon(
                                  Icons.cloud_sync_rounded,
                                  size: 17,
                                ),
                                label: const Text('WebDAV 同步'),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () => _openImportShareDialog(),
                                icon: const Icon(
                                  Icons.download_rounded,
                                  size: 17,
                                ),
                                label: const Text('收伴侣口令'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else ...[
                    // ---- 正在直播（2列视觉网格） ----
                    if (liveList.isNotEmpty) ...[
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Color(0xFF16A34A),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '正在直播 (${liveList.length})',
                            style: t(15, w: FontWeight.w800, color: P.ink),
                          ),
                          const Spacer(),
                          Text(
                            '点卡片直接一起看',
                            style: t(11.5, w: FontWeight.w500, color: P.ink3),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _liveGrid(liveList, cols),
                    ] else if (q.isEmpty) ...[
                      AppSquircleCard(
                        padding: const EdgeInsets.symmetric(
                          vertical: 18,
                          horizontal: 16,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.bedtime_rounded,
                              size: 20,
                              color: P.ink3,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '当前筛选下暂无正在开播的主播，可下拉刷新或换个平台看看',
                                style: t(12.5, color: P.ink2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (offlineList.isEmpty) ...[
                      AppSquircleCard(
                        padding: const EdgeInsets.symmetric(
                          vertical: 18,
                          horizontal: 16,
                        ),
                        child: Text(
                          '收藏里没找到「$q」，可点上方按钮全网搜索或解析房号',
                          style: t(12.5, color: P.ink2),
                        ),
                      ),
                    ],

                    // ---- 未开播（可折叠紧凑列表） ----
                    if (offlineList.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      InkWell(
                        onTap: () =>
                            setState(() => _showOffline = !offlineExpanded),
                        borderRadius: BorderRadius.circular(P.rField),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: 2,
                          ),
                          child: Row(
                            children: [
                              Text(
                                '未开播 (${offlineList.length})',
                                style: t(
                                  13.5,
                                  w: FontWeight.w700,
                                  color: P.ink2,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                offlineExpanded ? '收起' : '展开',
                                style: t(12, w: FontWeight.w600, color: P.ink3),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                offlineExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: P.ink3,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (offlineExpanded) ...[
                        const SizedBox(height: 8),
                        AppGroupedSection(
                          children: [
                            for (final f in offlineList) _offlineRow(f),
                          ],
                        ),
                      ],
                    ],
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _filterChip(LivePlatform? p, String label) {
    final active = _filterPlatform == p;
    final accent = p == LivePlatform.bilibili
        ? const Color(0xFFFB7299)
        : (p == LivePlatform.douyin ? const Color(0xFF1E88E5) : P.primary);
    return AppGlassPill(
      tintColor: active ? accent.withValues(alpha: 0.14) : null,
      onTap: () => setState(() => _filterPlatform = p),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      child: Text(
        label,
        style: t(12.5, w: FontWeight.w700, color: active ? accent : P.ink2),
      ),
    );
  }

  Widget _liveGrid(List<LiveRoomInfo> items, int cols) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.06,
      ),
      itemBuilder: (_, idx) => _liveGridCard(items[idx]),
    );
  }

  Widget _liveGridCard(LiveRoomInfo info) {
    final fav = LiveService.I.isFavorite(info.platform, info.roomId);
    final isBili = info.platform == LivePlatform.bilibili;
    final tagColor = isBili ? const Color(0xFFFB7299) : const Color(0xFF1E88E5);
    final preview = info.cover.isNotEmpty ? info.cover : info.anchorAvatar;
    final cardKey = '${info.platform.id}:${info.roomId}';
    final busyThis = _starting && _startingKey == cardKey;

    return AppSquircleCard(
      onTap: _starting ? null : () => _watchTogether(info),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NetPoster(
                  url: preview,
                  fallbackText: info.displayAnchor,
                  fallbackSize: 20,
                  memCacheWidth: 360,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x28000000),
                        Color(0x00000000),
                        Color(0xB8000000),
                      ],
                      stops: [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
                Positioned(
                  left: 7,
                  top: 7,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tagColor.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      info.platform.label,
                      style: t(9.5, w: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
                Positioned(
                  right: 5,
                  top: 5,
                  child: GestureDetector(
                    onTap: () async {
                      await LiveService.I.toggleFavorite(info);
                      if (mounted) setState(() {});
                    },
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(
                        color: Color(0x66000000),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        fav
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 14,
                        color: fav ? const Color(0xFFFF4D8D) : Colors.white,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 7,
                  right: 7,
                  bottom: 6,
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: info.living
                              ? const Color(0xFF22C55E)
                              : Colors.white54,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        info.living
                            ? (info.online > 0
                                  ? '${_fmtCount(info.online)} 人气'
                                  : '直播中')
                            : '未开播',
                        style: t(10, w: FontWeight.w700, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                if (busyThis)
                  const ColoredBox(
                    color: Color(0x88000000),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    info.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(12.5, w: FontWeight.w700, color: P.ink),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          info.displayAnchor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(11, w: FontWeight.w500, color: P.ink2),
                        ),
                      ),
                      if (info.areaName.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            info.areaName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t(10, w: FontWeight.w500, color: P.ink3),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _offlineRow(LiveRoomInfo info) {
    final fav = LiveService.I.isFavorite(info.platform, info.roomId);
    final isBili = info.platform == LivePlatform.bilibili;
    final tagColor = isBili ? const Color(0xFFFB7299) : const Color(0xFF1E88E5);
    final preview = info.anchorAvatar.isNotEmpty
        ? info.anchorAvatar
        : info.cover;

    return AppSquircleCard(
      onTap: _starting ? null : () => _watchTogether(info),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
        child: Row(
          children: [
            Opacity(
              opacity: 0.65,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: NetPoster(
                    url: preview,
                    fallbackText: info.displayAnchor,
                    fallbackSize: 14,
                    memCacheWidth: 120,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: tagColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          info.platform.label,
                          style: t(9.5, w: FontWeight.w700, color: tagColor),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          info.displayAnchor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(13, w: FontWeight.w600, color: P.ink2),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '未开播 · 房号 ${info.roomId}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(11, w: FontWeight.w500, color: P.ink3),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: fav ? '取消收藏' : '收藏主播',
              onPressed: () async {
                await LiveService.I.toggleFavorite(info);
                if (mounted) setState(() {});
              },
              icon: Icon(
                fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 18,
                color: fav ? const Color(0xFFE91E63) : P.ink3,
              ),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  Widget _platformPill(LivePlatform p) {
    final active = _platform == p;
    final accent = p == LivePlatform.bilibili
        ? const Color(0xFFFB7299)
        : P.primary;
    return Material(
      color: active ? accent.withValues(alpha: 0.14) : P.surface,
      shape: StadiumBorder(
        side: BorderSide(
          color: active ? accent.withValues(alpha: 0.55) : P.line,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _platform = p),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                p == LivePlatform.bilibili
                    ? Icons.smart_display_rounded
                    : Icons.music_note_rounded,
                size: 14,
                color: active ? accent : P.ink2,
              ),
              const SizedBox(width: 4),
              Text(
                p.label,
                style: t(
                  12,
                  w: FontWeight.w700,
                  color: active ? accent : P.ink2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmtCount(int n) {
    if (n >= 10000) {
      return '${(n / 10000).toStringAsFixed(1)}w';
    }
    return '$n';
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.qr);
  final QrImage qr;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qr.moduleCount;
    if (count <= 0) return;
    final cell = size.width / count;
    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;
    for (var r = 0; r < count; r++) {
      for (var c = 0; c < count; c++) {
        if (qr.isDark(r, c)) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) => oldDelegate.qr != qr;
}

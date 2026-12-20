import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../live_service.dart';
import '../platform_stream.dart';
import '../player/live_shield_sheet.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'room.dart';
import 'source_v2_pages.dart';
import 'live_platforms.dart';

/// 独立「一起看直播」通道（B站 + 抖音）。
///
/// 不混入影视片库与观影记录；既可以从「片源」页进入，也可从房间内点「换台」打开。
class LiveScreen extends StatefulWidget {
  const LiveScreen({
    super.key,
    this.inRoom = false,
    this.streamResolver,
    this.candidateIds = const {},
  });

  /// 由房间持有并在切房、换账号与撤权时失效，未接入时拒绝发起播放。
  final PlatformStreamResolver? streamResolver;

  /// 服务端注册表分配的 platform:roomId 到候选 ID 的映射。
  final Map<String, String> candidateIds;

  /// `true` 时由 `RoomScreen` 内部打开，选台后直接 pop 回播放页即可。
  final bool inRoom;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

/// 异步授权、投票 ACK 和导航共用同一次房间身份快照。
class LiveRoomRequestScope {
  LiveRoomRequestScope(AppSession session, {this.resolver})
      : roomId = session.roomState['id'] ?? session.roomState['roomId'],
        generation = session.roomGeneration,
        token = session.sessionToken,
        username = session.me['username'],
        server = session.baseUrl,
        socket = session.socket,
        socketId = session.socket?.id,
        connected = session.connected,
        resolverGeneration = resolver?.roomGeneration,
        envelope = session.roomEventEnvelopeEnabled,
        sourceV2 = session.sourceV2Enabled;

  final Object? roomId;
  final int? generation;
  final String? token;
  final Object? username;
  final String server;
  final Object? socket;
  final String? socketId;
  final bool connected;
  final PlatformStreamResolver? resolver;
  final int? resolverGeneration;
  final bool envelope;
  final bool sourceV2;

  bool isCurrent(AppSession session, {PlatformStreamResolver? resolver}) =>
      session.roomState.isNotEmpty &&
      roomId == (session.roomState['id'] ?? session.roomState['roomId']) &&
      generation == session.roomGeneration &&
      token == session.sessionToken &&
      username == session.me['username'] &&
      server == session.baseUrl &&
      identical(socket, session.socket) &&
      socketId == session.socket?.id &&
      connected == session.connected &&
      identical(this.resolver, resolver) &&
      resolverGeneration == resolver?.roomGeneration &&
      envelope == session.roomEventEnvelopeEnabled &&
      sourceV2 == session.sourceV2Enabled;
}

class _LiveScreenState extends State<LiveScreen> {
  bool get _authorizedSources => AppSession.I.roomEventEnvelopeEnabled ||
      AppSession.I.roomGeneration != null;
  final _input = TextEditingController();
  LivePlatform _platform = LivePlatform.bilibili;
  LivePlatform? _filterPlatform;
  late final LiveVisibility _visibility;
  void _visibilityChanged(){
    if(!mounted)return;
    setState((){
      if(_visibility.hidden.contains(_filterPlatform))_filterPlatform=null;
    });
  }
  bool _showOffline = false;
  bool _busy = false;
  bool _refreshingFavs = false;
  bool _starting = false;
  String _startingKey = '';
  String _localFilter = '';
  String _hintMsg = '';
  List<LiveRoomInfo> _results = const [];

  @override
  void initState() {
    super.initState();
    _visibility=LiveVisibility(AppSession.I)..addListener(_visibilityChanged);
    unawaited(_init());
  }

  @override
  void dispose() {
    _visibility.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await LiveService.I.ensureLoaded();
    if (!mounted) return;
    setState(() {});
    if (!_authorizedSources && LiveService.I.favorites.isNotEmpty) {
      unawaited(_refreshFavs());
    }
  }

  Future<void> _refreshFavs() async {
    if (_authorizedSources) {
      setState(() => _hintMsg = '请从「房间授权直播」刷新服务器已授权的直播资源');
      return;
    }
    if (_refreshingFavs) return;
    setState(() => _refreshingFavs = true);
    await LiveService.I.refreshFavoritesStatus();
    if (mounted) setState(() => _refreshingFavs = false);
  }

  Future<void> _submitQuery() async {
    if (_authorizedSources) {
      setState(() => _hintMsg = '请从「房间授权直播」选择受信资源，本机关注需由服务器注册后才能播放');
      return;
    }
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
    final resolver = widget.streamResolver;
    final scope = LiveRoomRequestScope(s, resolver: resolver);
    final voteRequired = s.roomEventEnvelopeEnabled || s.sourceV2Enabled ||
        s.roomGeneration != null;
    final candidateId =
        widget.candidateIds['${info.platform.id}:${info.roomId}']?.trim() ?? '';
    final selectionVersion =
        s.playback['selectionVersion'] ?? s.roomState['selectionVersion'];
    if (voteRequired &&
        (!s.sourceV2Enabled || candidateId.isEmpty || selectionVersion is! int)) {
      showToast(context, '直播候选尚未由服务器注册，请等待片源接入后发起换片投票');
      return;
    }
    if (!voteRequired && resolver == null) {
      showToast(context, '平台授权播放适配尚未接入，请先在当前设备完成授权接入');
      return;
    }
    setState(() {
      _starting = true;
      _startingKey = '${info.platform.id}:${info.roomId}';
    });
    try {
      Map<String, dynamic> resp;
      if (voteRequired) {
        resp = await s.proposeSelection(candidateId,
          selectionVersion: selectionVersion as int,
          operationId: s.newOperationId(),
        );
      } else {
        final activeResolver = resolver!;
        final result = await activeResolver.resolve(PlatformStreamRequest(
          type: info.platform == LivePlatform.bilibili
              ? PlatformContentType.bilibiliLive : PlatformContentType.douyinLive,
          contentId: info.roomId,
          roomGeneration: activeResolver.roomGeneration,
        ));
        if (!mounted || !scope.isCurrent(s, resolver: widget.streamResolver)) {
          return;
        }
        if (result.status != PlatformStreamStatus.ready) {
          showToast(context, result.error.isEmpty ? '直播请求已取消，请重试' : result.error);
          return;
        }
        final fakeUrl = LiveService.fakeUrl(info.platform, info.roomId);
        final qDesc = LiveService.quarkDescriptor(info.platform, info.roomId);
        final name = LiveService.formatSyncTitle(info);
        resp = await s.playRemote(
          url: fakeUrl,
          quarkPath: qDesc,
          name: name,
        );
      }
      if (!mounted || !scope.isCurrent(s, resolver: widget.streamResolver)) {
        return;
      }
      if (resp['success'] != true) {
        showToast(
          context,
          voteRequired ? '换片投票未能发起，请刷新后重试' : '直播切换失败，请重试',
        );
        return;
      }
      if (voteRequired) {
        showToast(context, '已发起换片投票，通过后开始播放');
      }
      await LiveService.I.upsertFavoriteMeta(info);
      if (!mounted || !scope.isCurrent(s, resolver: widget.streamResolver)) {
        return;
      }
      if (widget.inRoom) {
        Navigator.of(context).pop(true);
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => RoomScreen(
            entry: 'live',
            streamResolver: resolver,
          )),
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
    return '已导入 B站 ${sm.biliCount} 位、抖音 ${sm.douyinCount} 位主播'
        '（新增 ${sm.added}、更新 ${sm.updated}$skipTxt）$shieldTxt';
  }

  // ============================================================
  //  关注与屏蔽词分享
  // ============================================================

  Future<void> _openAccountAndShareSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('分享关注与屏蔽词'),
              onTap: () async {
                final code = await LiveService.I.exportShareCode();
                if (!ctx.mounted) return;
                await Clipboard.setData(ClipboardData(text: code));
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                if (mounted) showToast(context, '已复制关注与屏蔽词口令');
              },
            ),
            ListTile(
              title: const Text('导入关注与屏蔽词'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_openImportShareDialog());
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openImportShareDialog([String initial = '']) async {
    final ctrl = TextEditingController(text: initial);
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
              '把伴侣发来的「SWLIVE1:...」口令粘到下面，仅导入关注列表与屏蔽词，已有凭据保留在各自设备：',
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
    final pieces = <String>[
      if (res.summary != null) _formatImportMsg(res.summary!),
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
    final allFavs = LiveService.I.favorites.where((e)=>!_visibility.hidden.contains(e.platform)).toList();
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
            tooltip: '直播与弹幕设置',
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
            tooltip: '关注与屏蔽词分享',
            onTap: _openAccountAndShareSheet,
            size: 40,
            icon: Icons.share_outlined,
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
                  if (_authorizedSources)
                    AppSquircleCard(
                      child: Material(color: Colors.transparent, child: ListTile(
                        leading: const Icon(Icons.live_tv_outlined),
                        title: const Text('房间授权直播'),
                        subtitle: const Text('刷新已授权资源，投票通过后由每台设备独立直连'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SourceV2Page(liveOnly: true)),
                        ),
                      )),
                    ),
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
                  if(_visibility.hidden.isNotEmpty)const Text('已按本房偏好隐藏部分平台，可在「片源 → 直播」调整'),
                  if (allFavs.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _filterChip(null, '全部 (${allFavs.length})'),
                          const SizedBox(width: 8),
                          if(!_visibility.hidden.contains(LivePlatform.bilibili))_filterChip(LivePlatform.bilibili, 'B站 ($biliCount)'),
                          const SizedBox(width: 8),
                          if(!_visibility.hidden.contains(LivePlatform.douyin))_filterChip(LivePlatform.douyin, '抖音 ($douyinCount)'),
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

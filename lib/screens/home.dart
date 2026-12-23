import 'dart:async';

import 'package:flutter/material.dart';

import '../home_tab.dart';
import '../log.dart';
import '../library_meta.dart';
import '../library_sources_session.dart';
import '../player/video_call_overlay.dart';
import '../session.dart';
import '../theme.dart';
import '../update_service.dart';
import '../voice.dart';
import '../widgets.dart';
import 'home_room_panel.dart';
import 'home_playback_card.dart';
import 'home_quick_actions.dart';
import 'room_access_sheet.dart';
import 'profile.dart';
import 'notifications.dart';
import 'quickwin_routes.dart';
import 'site_notice.dart';
import 'library.dart';
import 'room.dart';
import 'source.dart';
import 'update.dart';
import 'watch_history.dart';

/// 单条观看历史命中片库后的剧集与分集信息。
typedef ResolvedHistoryHit = ({SeriesMeta series, EpisodeMeta episode});

double _parseFiniteDouble(dynamic v) {
  if (v is num) return v.isFinite ? v.toDouble() : 0.0;
  if (v == null) return 0.0;
  final parsed = num.tryParse(v.toString().trim());
  return (parsed != null && parsed.isFinite) ? parsed.toDouble() : 0.0;
}

String _fmtContinueSec(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '0:00';
  final t = seconds.round().clamp(0, 30 * 24 * 3600);
  final h = t ~/ 3600;
  final m = (t % 3600) ~/ 60;
  final sec = t % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }
  return '$m:${sec.toString().padLeft(2, '0')}';
}

/// 首页「继续看」卡片右上角进度文案：
/// - 进度为 0s（< 1s）且有有效时长：显示「刚开始 · 剩 mm:ss」
/// - 进度 >= 1s 且有有效时长：显示「剩 mm:ss」
/// - 无有效时长（duration <= 0）：0s 显示「刚开始」，否则显示「已看 mm:ss」
/// 所有异常值（负数 / NaN / Infinity）均安全钳制，绝不输出负数或 NaN。
String formatContinueWatchingMeta({
  required double progress,
  required double duration,
}) {
  final dur = duration.isFinite && duration > 0 ? duration : 0.0;
  final rawPos = progress.isFinite && progress > 0 ? progress : 0.0;
  if (dur <= 0) {
    return rawPos < 1.0 ? '刚开始' : '已看 ${_fmtContinueSec(rawPos)}';
  }
  final pos = rawPos.clamp(0.0, dur).toDouble();
  final remain = (dur - pos).clamp(0.0, dur).toDouble();
  if (pos < 1.0) {
    return '刚开始 · 剩 ${_fmtContinueSec(remain)}';
  }
  return '剩 ${_fmtContinueSec(remain)}';
}

/// 首页「继续看」筛选与排序纯函数（方案 A）：
/// 1. 按 `lastWatchTime` / `updatedAt` 倒序排列（时间相同则原列表靠后优先，
///    对齐服务端与本地「旧 → 新」追加顺序）；
/// 2. 跳过 `duration <= 0` 或非有限数的记录，避免除零 / NaN；
/// 3. 跳过已看完（`ratio > finishedRatio`，默认 `0.95`）的记录；
///    不再设 `< 5 秒 && < 0.5%` 门槛——刚打开或刚切到的新集（`pos == 0` / `0~4s`）
///    只要未看完且片库可解析，立刻顶替成为首页「继续看」；
/// 4. 跳过片库无法解析（`resolver(raw) == null`）的记录（如房间本地临时文件）。
Map<String, dynamic>? pickContinueWatchingEntry(
  List<Map<String, dynamic>> history, {
  required ResolvedHistoryHit? Function(Map<String, dynamic> item) resolver,
  String Function(ResolvedHistoryHit hit)? displayTitle,
  double finishedRatio = 0.95,
}) {
  if (history.isEmpty) return null;
  final indexed = <({int idx, int ts, Map<String, dynamic> raw})>[
    for (var i = 0; i < history.length; i++)
      (
        idx: i,
        ts: parseHistoryTime(
                    history[i]['lastWatchTime'] ?? history[i]['updatedAt'])
                ?.millisecondsSinceEpoch ??
            0,
        raw: history[i],
      ),
  ]..sort((a, b) {
      final cmp = b.ts.compareTo(a.ts);
      if (cmp != 0) return cmp;
      return b.idx.compareTo(a.idx);
    });

  for (final entry in indexed) {
    final raw = entry.raw;
    final dur = _parseFiniteDouble(raw['duration']);
    if (dur <= 0) continue;
    final rawPos = _parseFiniteDouble(raw['progress']);
    final pos = rawPos < 0 ? 0.0 : rawPos;
    final ratio = pos / dur;
    if (ratio > finishedRatio) continue;

    final hit = resolver(raw);
    if (hit == null) continue;

    final qp = hit.episode.quarkPath;
    final canonicalFileId = qp.startsWith('hongguo:')
        ? 'hongguo:${hit.episode.vid.isNotEmpty ? hit.episode.vid : qp.split('/').last}'
        : (qp.isNotEmpty ? 'remote:$qp' : (raw['fileId'] ?? '').toString());
    final title = displayTitle != null
        ? displayTitle(hit)
        : (hit.episode.episode > 0
            ? '${hit.series.title} · 第${hit.episode.episode}集'
            : hit.series.title);
    return {
      ...raw,
      'progress': pos,
      'duration': dur,
      'fileId': canonicalFileId,
      if (!qp.startsWith('hongguo:') && qp.isNotEmpty) 'quarkPath': qp,
      'title': title,
      'posterUrl': hit.series.posterUrl,
      'seriesKey': hit.series.id,
    };
  }
  return null;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onLogout, required this.onChangeServer});
  final VoidCallback onLogout;
  final VoidCallback onChangeServer;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  String? _librarySection;
  final Set<int> _visitedTabs = {0};


  /// 顶部刷新中（防重复点击）
  bool _refreshing = false;
  bool _reminding = false;

  Future<void> _remindPartner() async {
    if (_reminding) return;
    setState(() => _reminding = true);
    try {
      final result = await AppSession.I.watchNotifyPartner(partner: AppSession.I.couplePartner);
      if (mounted) showToast(context, result['success'] == true ? '提醒已发送' : '提醒未成功，请重试');
    } catch (_) {
      if (mounted) showToast(context, '提醒未成功，请重试');
    } finally {
      if (mounted) setState(() => _reminding = false);
    }
  }

  /// 顶部刷新：真的去服务端拉一次最新状态。
  ///
  /// 以前这里只调 setState(() {}) —— 纯重绘，数据一个字节都没变，
  /// 对方刚上线/下线都看不出来。现在走 user-login 探活，
  /// 它的响应里带实时计算的 couplePartnerProfile。
  Future<void> _refreshHome(AppSession s) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final ok = await AppSession.I.refreshPartnerPresence();
    if (!mounted) return;
    setState(() => _refreshing = false);
    if (!ok) showToast(context, '刷新失败，检查网络');
  }

  /// 弹窗输入房间密码
  Future<String?> _promptRoomPassword(String roomId) async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('需要房间密码', style: T2.cardTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('房间 $roomId 已设置访问密码',
                style: t(12.5, color: P.ink2)),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '输入房间密码',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('确认进入'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  /// 切换房间并在需要密码时自动弹窗询问重试
  Future<Map<String, dynamic>> _switchRoomHandlingPassword(
    String roomId, {
    String initialPassword = '',
  }) async {
    final resp =
        await AppSession.I.switchRoom(roomId, roomPassword: initialPassword);
    if (resp['success'] == true || !mounted) return resp;
    final needPwd =
        (resp['code'] ?? '').toString() == 'ROOM_PASSWORD_REQUIRED' ||
            (AppSession.I.lastError ?? '').contains('密码');
    if (!needPwd) return resp;
    final pwd = await _promptRoomPassword(roomId);
    if (pwd == null || pwd.isEmpty || !mounted) return resp;
    return AppSession.I.switchRoom(roomId, roomPassword: pwd);
  }

  /// 从历史续播：远端源交给房间页处理。
  Future<void> _resumeLast(Map<String, dynamic> item) async {
    if (_enteringRoom || _roomOpen) return;
    _enteringRoom = true;
    try {
      final s = AppSession.I;

      // 先进记录所属的房间：fileId 只在它原来那个房间里有意义。
      //
      // 顺序很重要：必须**先切房间再写续播意图**。
      // 反过来的话，switchRoom 会让房间页重建，重建后的 initState
      // 抢先消费掉 homeResumeTarget，然后真正打开的那个页面就读不到了。
      //
      // 以前这里一律切到情侣房，于是别的房间的历史记录点进去必然
      // 「这条记录缺少片源路径」——fileId 在那个房间里不存在。
      final want = (item['roomId'] ?? '').toString().toUpperCase();
      final curId = (s.roomState['id'] ?? '').toString().toUpperCase();
      if (want.isNotEmpty && curId != want) {
        final result = await _switchRoomHandlingPassword(want);
        if (!mounted) return;
        if (result['success'] != true) {
          showToast(context, (result['error'] ?? '切换房间失败').toString());
          return;
        }
      } else if (curId.isEmpty) {
        showToast(context, '请先选择房间再续播');
        return;
      }
      if (!mounted || _roomOpen) return;

      // 房间已经就位，现在写续播意图，紧接着打开房间页
      homeResumeTarget.value = item;
      _openRoom();
    } finally {
      _enteringRoom = false;
    }
  }

  /// 伴侣离线时点「提醒」：给对方发一封 QQ 邮件。
  ///
  /// 和设置页的「观影提醒」不是同一件事：
  ///   · 那个是自动的（房间内看片满 3 分钟，服务端自己发）
  ///   · 这个是手动的，点一下立刻发
  /// 房间列表定时刷新：服务端虽然有 room-directory-updated 推送，
  /// 但只在特定条件下发给特定用户（房主/在房内/最近访问过），
  /// 而且客户端之前根本没监听这个事件。加个定时轮询兜底，
  /// 保证别人删房/建房后首页卡片能自己更新，不用手动下拉。
  Timer? _roomsTimer;

  @override
  void initState() {
    super.initState();
    // 语音信令在登录后就要绑上：房间页可能还没打开，
    // 对方加入全麦时要能收到 voice-peer-joined。
    VoiceService.I.bind();
    VoiceService.I.addListener(_onVoiceChanged);
    // 退出房间时 RoomScreen 会发一个 tab 复位请求
    homeTabRequest.addListener(_onHomeTabRequest);
    // 监听会话变化：伴侣在线状态、绑定请求、续播记录都是
    // socket 事件异步推过来的，不监听就不会重建。
    //
    // 以前首页没有这个监听也能用，是因为它的内容（房间列表）靠
    // 15 秒定时器 loadOnlineRooms 顺带触发重建；现在首页主体是
    // 绑定状态和续播卡，靠定时器轮询既慢又不对。
    AppSession.I.addListener(_onSessionChanged);
    LibraryStore.I.addListener(_onLibraryChanged);
    UpdateService.I.addListener(_onUpdateChanged);
    unawaited(_checkAppUpdateOnLaunch());
    // 进首页立刻拉一次，之后每 15 秒刷新房间与伴侣在线状态（防止漏掉推送）
    AppSession.I.loadOnlineRooms();
    _roomsTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      final s = AppSession.I;
      unawaited(s.loadOnlineRooms());
      unawaited(s.maintainConnection());
    });
  }

  String _lastVoiceMsg = VoiceService.I.lastMessage;

  void _onVoiceChanged() {
    if (!mounted) return;
    final msg = VoiceService.I.lastMessage;
    if (_roomOpen) {
      _lastVoiceMsg = msg;
      return;
    }
    maybeShowIncomingVideoCallDialog(context);
    if (msg.isNotEmpty && msg != _lastVoiceMsg) {
      _lastVoiceMsg = msg;
      showToast(context, msg);
    }
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  void _onUpdateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _checkAppUpdateOnLaunch() async {
    await Future<void>.delayed(const Duration(milliseconds: 1800));
    if (!mounted) return;
    final latest = await UpdateService.I.checkSilently();
    if (!mounted || _roomOpen || latest == null) return;
    if (!UpdateService.I.consumeStartupPrompt()) return;
    await showUpdateAvailableDialog(context, latest);
  }

  void _onHomeTabRequest() {
    final want = homeTabRequest.value;
    if (want < 0 || !mounted) return;
    // 用后即焚：处理完立刻复位成 -1，避免下次重建时又跳一次
    homeTabRequest.value = -1;
    setState(() => _tab = want);
  }

  @override
  void dispose() {
    VoiceService.I.removeListener(_onVoiceChanged);
    AppSession.I.removeListener(_onSessionChanged);
    LibraryStore.I.removeListener(_onLibraryChanged);
    UpdateService.I.removeListener(_onUpdateChanged);
    homeTabRequest.removeListener(_onHomeTabRequest);
    _roomsTimer?.cancel();
    super.dispose();
  }




  /// 房间页是否已经在栈上（防止重复 push 叠出两层）。
  bool _roomOpen = false;
  bool _enteringRoom = false;

  void _openRoom() {
    // 已经在房间页时不要再 push。
    //
    // 重复 push 会让栈上出现两个 RoomScreen：
    //   · homeResumeTarget 被**第一个**（底下那个）的 initState 消费掉
    //   · 用户看到的是**第二个**（上面那个），它读到 null，什么都不播
    // 表现就是「点了某部剧，进去还是原来那部 / 什么都没发生」。
    if (_roomOpen) return;
    setState(() => _roomOpen = true);
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const RoomScreen(entry: 'home')))
        .then((_) {
      _roomOpen = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    _visitedTabs.add(_tab);
    final partnerLabel = s.partnerDisplayName.trim().isEmpty
        ? 'TA'
        : s.partnerDisplayName.trim();
    return AppStarfieldBackground(child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            // tab 顺序：0 一起看 / 1 片库 / 2 片源 / 3 我的
            // 保留已访问 tab 的 State，避免切换 tab 后滚动位置和搜索筛选丢失；
            // 全屏铺底让列表内容滚入底部悬浮液态玻璃 Dock 背后产生真实折射。
            child: IndexedStack(
              index: _tab,
              children: [
                _watchTab(s),
                _visitedTabs.contains(1)
                    ? LibraryScreen(initialSection: _librarySection)
                    : const SizedBox.shrink(),
                _visitedTabs.contains(2)
                    ? const SourceScreen()
                    : const SizedBox.shrink(),
                _visitedTabs.contains(3)
                    ? ProfileScreen(
                        onLogout: widget.onLogout,
                        onChangeServer: widget.onChangeServer,
                        // 「我的」页点历史 → 复用首页同一套续播流程
                        // （切房间 → 写 homeResumeTarget → 开房间页）。
                        onResume: _resumeLast,
                        onRoomManage: () => openRoomManagement(context),
                        onFavorites: () => setState(() { _librarySection = 'favorites'; _tab = HomeTab.library; }),
                      )
                    : const SizedBox.shrink(),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: CapsuleTabBar(
              index: _tab,
              showProfileDot: UpdateService.I.hasUpdate,
              onChanged: (i) {
                Log.event(Diag.tab, id: i);
                setState(() { _tab = i; if (i != HomeTab.library) _librarySection = null; });
              },
            ),
          ),
          if (!_roomOpen)
            VideoCallOverlay(
              initialTop: MediaQuery.paddingOf(context).top + 72,
              partnerLabel: partnerLabel,
            ),
        ],
      ),
    ));
  }


  Widget _watchTab(AppSession s) {
    final couple = isCoupleHomeRoom(s.roomState);
    return RefreshIndicator(
      onRefresh: () => _refreshHome(s),
      child: ListView(
        padding: EdgeInsets.fromLTRB(17, 0, 17,
          CapsuleTabBar.floatingBottomSpace(context)),
        children: [
          _roomSelector(s),
          if (s.sessionExpired || s.serverDisconnected)
            ListTile(
              title: Text(s.sessionExpired ? '登录已失效' : '服务器已断开此设备的连接'),
              subtitle: s.sessionExpired ? null : const Text('重新连接可能使其他设备下线。'),
              trailing: TextButton(
                onPressed: s.sessionExpired ? widget.onLogout : s.reconnectManually,
                child: Text(s.sessionExpired ? '重新登录' : '重新连接'),
              ),
            ),
          const SizedBox(height: 4),
          if (s.recoveringRoom)
            AppSquircleCard(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.connected ? '正在恢复原房间' : '连接中断，正在重连', style: T2.titleSmall),
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                TextButton(onPressed: s.ensureConnected, child: const Text('立即重试')),
              ]),
            )
          else if (!s.serverDisconnected && !s.sessionExpired)
          HomePlaybackCard(room: s.roomState, playback: s.playback,
            library: s.sourceV2Enabled ? LibrarySourceHub.I : null,
            files: s.files, onEnter: _openRoom,
            onPick: () => setState(() => _tab = HomeTab.library),
            onJoin: _showRoomSwitcher),
          const SizedBox(height: 18),
          Text('房间快捷入口', style: T2.titleSmall),
          const SizedBox(height: 10),
          HomeQuickActions(actions: [
            HomeQuickAction(
              title: '房间成员',
              subtitle: s.users.isEmpty ? '等待成员加入' : '${s.users.length} 人在线',
              icon: Icons.people_alt_outlined,
              preview: HomeAvatarPreview(count: s.users.length),
              onTap: s.roomState.isEmpty ? null : _openRoom,
            ),
            HomeQuickAction(
              title: '片库预览',
              subtitle: s.files.isEmpty ? '暂无片源' : '${s.files.length} 部可选',
              icon: Icons.movie_outlined,
              preview: const HomePosterPreview(),
              onTap: () => setState(() => _tab = HomeTab.library),
            ),
            HomeQuickAction(
              title: '房间聊天',
              subtitle: '进入共享空间',
              icon: Icons.forum_outlined,
              preview: const HomeWavePreview(),
              onTap: s.roomState.isEmpty ? null : _openRoom,
            ),
            HomeQuickAction(
              title: '观看记录',
              subtitle: '继续上次进度',
              icon: Icons.event_note_outlined,
              preview: const HomeDatePreview(),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => WatchHistoryScreen(onResume: _resumeLast),
              )),
            ),
          ]),
          const SizedBox(height: 16),
          if (couple && s.couplePartner.isNotEmpty &&
              s.partnerRoomId.toUpperCase() == (s.roomState['id'] ?? '').toString().toUpperCase())
            AppCoupleSurface(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: Row(children: [
              UserAvatar(displayName: s.partnerDisplayName, size: 35),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.partnerDisplayName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                Text(s.partnerOnline ? '对方在线' : '对方暂未在线', style: T2.caption),
              ])),
              Icon(Icons.favorite_outline, color: P.couple),
              if (!s.partnerOnline)
                TextButton(onPressed: _reminding ? null : _remindPartner,
                  child: Text(_reminding ? '发送中…' : '提醒对方')),
            ]))
          else if (!s.recoveringRoom && !s.sessionExpired && !s.serverDisconnected)
            HomeRoomPanel(room: s.roomState, members: s.users,
              roomEventEnvelopeEnabled: s.roomEventEnvelopeEnabled,
              showEnter: false, onEnter: s.roomState.isEmpty ? null : _openRoom),
          if (couple && s.roomState.isNotEmpty) ...[
            if (s.couplePartner.isNotEmpty && s.partnerRoomId.toUpperCase() == (s.roomState['id'] ?? '').toString().toUpperCase() &&
                s.roomState['marqueeEnabled'] == true && (s.roomState['marqueeText'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 12), child: AppSquircleCard(
                padding: const EdgeInsets.all(14), child: Text(s.roomState['marqueeText'].toString(), maxLines: 3,
                  overflow: TextOverflow.ellipsis, style: T2.caption))),
            const SizedBox(height: 16),
            Row(children: [Text('房间聊天', style: T2.titleSmall), const Spacer(),
              TextButton(onPressed: _openRoom, child: const Text('去聊天 ›'))]),
            AppSquircleCard(padding: const EdgeInsets.all(14),
              child: Text('进入房间查看本机聊天', style: T2.caption)),
          ],
          if (s.roomState.isNotEmpty &&
              ((s.playback['fileId'] ?? '').toString().isNotEmpty ||
                  s.playback['remote'] is Map && (s.playback['remote'] as Map).isNotEmpty)) ...[
            const SizedBox(height: 14),
            Wrap(spacing: 12, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: () => setState(() => _tab = HomeTab.library),
                icon: const Icon(Icons.video_library_outlined),
                label: const Text('去片库选片')),
              TextButton.icon(onPressed: _openRoom,
                icon: const Icon(Icons.chat_bubble_outline), label: const Text('房间聊天')),
            ]),
          ],
          SiteNoticePanel(server: s.baseUrl, fetch: s.fetchPublicConfig,
            liveNotice: s.siteNotice, liveMaintenance: s.maintenance),
        ],
      ),
    );
  }

  Widget _roomSelector(AppSession s) => SizedBox(height: 54, child: Row(children: [
    Expanded(child: InkWell(onTap: s.recoveringRoom ? null : _showRoomSwitcher, child: Row(children: [
      Flexible(child: Text(s.recoveringRoom ? '恢复连接中' : (s.roomState['name'] ?? s.roomState['id'] ?? '选择房间').toString(),
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: P.ink))),
      const SizedBox(width: 4), Icon(Icons.keyboard_arrow_down, size: 19, color: P.ink2),
    ]))),
    AppGlassButton(size: 38, icon: Icons.notifications_none_rounded, tooltip: '通知',
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
  ]));

  Future<void> _showRoomSwitcher() async {
    if (_enteringRoom) return;
    final s = AppSession.I;
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ListenableBuilder(listenable: s, builder: (_, _) => RoomAccessSheet(
        rooms: s.onlineRooms,
        scope: (s.baseUrl, s.me['username'], s.roomState['id'], s.roomGeneration),
        isOwner: s.isRoomOwner,
        supportsCodes: s.roomAccessEnabled,
        onJoin: (input) async {
          final code = input['inviteCode'] as String;
          if (code.isNotEmpty) return s.joinRoomByCode(code);
          return _switchRoomHandlingPassword(input['roomId'] as String);
        },
        onCreate: (input) => s.createRoom(
          roomName: input['roomName'] as String,
          roomType: input['roomType'] as String,
          inviteCode: input['inviteCode'] as String,
        ),
        onShare: (_) => s.shareRoom(),
        onManage: canManageCurrentRoom(s) ? () { Navigator.of(context).pop(); openRoomManagement(context); } : null,
      )),
    );
    if (mounted) setState(() {});
  }
}

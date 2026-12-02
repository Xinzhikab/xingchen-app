import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../home_tab.dart';
import '../library_meta.dart';
import '../log.dart';
import '../player/video_call_overlay.dart';
import '../session.dart';
import '../theme.dart';
import '../voice.dart';
import '../widgets.dart';
import 'admin.dart';
import 'couple_stats.dart';
import 'profile.dart';
import 'library.dart';
import 'room.dart';
import 'source.dart';
import 'watch_history.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onLogout, required this.onChangeServer});
  final VoidCallback onLogout;
  final VoidCallback onChangeServer;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  final Set<int> _visitedTabs = {0};
  final _code = TextEditingController();
  final _partnerInput = TextEditingController();
  bool _joining = false;
  bool _binding = false;

  /// 「提醒」按钮发送中（防重复点击）
  bool _reminding = false;

  /// 顶部刷新中（防重复点击）
  bool _refreshing = false;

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

  // ------------------------------------------------------------
  //  伴侣 / 续播 辅助
  // ------------------------------------------------------------

  /// 最近一条有进度的观看记录（续播用）。
  ///
  /// 过滤条件：duration > 0 且进度在 1%~95% 之间。
  /// 排除 <1% 是因为刚点开就退出的记录没有续播价值；
  /// 排除 >95% 是因为那基本等于看完了，续播会停在片尾。
  /// 续播目标：最近一条「看了一半」的记录。
  ///
  /// 只考虑有 seriesKey 的（片库/红果/夸克）。本地文件记录一律跳过：
  /// 它们的 fileId 是房间内 UUID，切到情侣房之后文件根本不在那儿，
  /// 点进去只能看到空白——这就是「继续看点进去还是显示没有」。
  /// 把一条历史记录解析成「片库里的那一集」。
  ///
  /// 整个逻辑就一句话：**拿 fileId 去片库查，查到了就用片库的数据。**
  /// 片库是唯一的权威来源——标题、海报、剧 id 全从那儿拿，
  /// 历史记录只提供 fileId 和播放进度。
  ///
  /// 为什么不在上报时就把标题海报存进历史：
  /// 那样同一部剧的数据会在服务端存 N 份，改一次片库就得全量刷新；
  /// 而且旧版本存的是错的（拿目录当 seriesKey，同目录多部电影串在一起），
  /// 想修就得写迁移。显示时现查，永远是最新最准的。
  ///
  /// 返回 null 表示这条记录不该出现在首页（本地文件、片库里没有）。
  ({SeriesMeta series, EpisodeMeta episode})? _resolveHistory(
      Map<String, dynamic> item) {
    final fileId = (item['fileId'] ?? '').toString();
    if (fileId.isEmpty) return null;

    EpisodeMeta? ep;
    if (fileId.startsWith('remote:')) {
      // 夸克：fileId 就是 remote:<完整网盘路径>。
      // 用 episodeByPlayPath 而不是 episodeByPath：播放路径比片库路径多一段
      // OpenList 挂载点前缀（如「夸克自动转存测试/video」），直接查会 miss。
      ep = LibraryStore.I.episodeByPlayPath(
        fileId.substring('remote:'.length),
        mediaPrefix: AppSession.I.quarkMediaPrefix,
      );
    } else if (fileId.startsWith('hongguo:')) {
      // 红果：fileId 是 hongguo:<vid>，按 vid 反查属于哪一集。
      // 走索引而不是双层循环：首页对每条历史都要查一次（最多 200 条），
      // 双层遍历 2592 集就是几十万次比较。
      ep = LibraryStore.I.episodeByVid(fileId.substring('hongguo:'.length));
    }
    // 兜底：若 fileId 是截断路径或 remote:<uuid>，尝试按服务端上报的 seriesKey + episode 反查片库
    if (ep == null) {
      final sk = (item['seriesKey'] ?? '').toString().trim();
      final epNum = (item['episode'] as num?)?.toInt() ?? 0;
      if (sk.isNotEmpty) {
        final grp = LibraryStore.I.groups().where((g) => g.meta.id == sk);
        if (grp.isNotEmpty) {
          final eps = grp.first.episodes;
          if (epNum > 0) {
            ep = eps.where((e) => e.episode == epNum).firstOrNull;
          }
          ep ??= eps.isNotEmpty ? eps.first : null;
        }
      }
    }
    // 其他（房间本地上传的 UUID 文件）→ 片库里没有，不显示
    if (ep == null) return null;

    final series = LibraryStore.I.seriesById(ep.seriesId);
    if (series == null) return null;
    return (series: series, episode: ep);
  }

  /// 剧名。多集剧带集号，单集（电影）就是剧名本身。
  String _displayTitle(({SeriesMeta series, EpisodeMeta episode}) hit) {
    final s = hit.series;
    final ep = hit.episode;
    // 「电影」= 这部剧在片库里总共只有 1 集。
    //
    // 以前判断是 `ep.episode <= 1`：任何剧的第 1 集都会被当成电影，
    // 标题丢掉集号（「蜡笔小新」而不是「蜡笔小新 · 第1集 …」）。
    // `s.id.endsWith('_${s.year}')` 也不可靠——id 形如「蜡笔小新_1992」，
    // 带年份的剧全都会命中。
    //
    // 用 groups()（已缓存）而不是 episodesOf()：后者每次都遍历 2592 集再排序，
    // 而这里只想知道「几集」。
    final group = LibraryStore.I.groups().where((g) => g.meta.id == s.id);
    final isMovie = group.isEmpty || group.first.episodes.length <= 1;
    if (isMovie) return s.title;
    // 集标题不可用时不要拼进剧名。
    //
    // 红果的分集 title 字段存的是 vid（一串 19 位数字，如
    // 7675690121613560856），拼上去就成了
    // 「搞笑疯人院：满级病友竟是大佬 · 第4集 7675690121613560856」。
    // 纯数字（或长度像 id）的标题一律当没有标题处理。
    final epTitle = ep.title.trim();
    final titleUsable = epTitle.isNotEmpty &&
        !RegExp(r'^\d+$').hasMatch(epTitle) &&
        epTitle != ep.vid;
    if (titleUsable) return '${s.title} · 第${ep.episode}集 $epTitle';
    return '${s.title} · 第${ep.episode}集';
  }

  /// 续播目标：按最近观看时间倒序找最近一条「看了一半」的记录。
  Map<String, dynamic>? _lastWatched(AppSession s) {
    // 必须按 lastWatchTime/updatedAt 倒序：服务端若原地更新已有条目的进度，
    // 它在 watchHistory 数组里的下标不会挪到末尾，仅靠 reversed 会停在旧剧上。
    final sorted = s.history.reversed.toList()
      ..sort((a, b) {
        final ta = parseHistoryTime(a['lastWatchTime'] ?? a['updatedAt'])
                ?.millisecondsSinceEpoch ??
            0;
        final tb = parseHistoryTime(b['lastWatchTime'] ?? b['updatedAt'])
                ?.millisecondsSinceEpoch ??
            0;
        return tb.compareTo(ta);
      });
    for (final raw in sorted) {
      final dur = (raw['duration'] as num?)?.toDouble() ?? 0;
      final pos = (raw['progress'] as num?)?.toDouble() ?? 0;
      if (dur <= 0) continue;
      final ratio = pos / dur;
      // 刚开头（<5秒且<0.5%）和已看完（>95%）的不算「继续看」。
      if ((pos < 5.0 && ratio < 0.005) || ratio > 0.95) continue;

      final hit = _resolveHistory(raw);
      if (hit == null) continue; // 片库里没有，跳过
      final qp = hit.episode.quarkPath;
      final canonicalFileId = qp.startsWith('hongguo:')
          ? 'hongguo:${hit.episode.vid.isNotEmpty ? hit.episode.vid : qp.split('/').last}'
          : (qp.isNotEmpty ? 'remote:$qp' : (raw['fileId'] ?? '').toString());
      return {
        ...raw,
        'fileId': canonicalFileId,
        if (!qp.startsWith('hongguo:') && qp.isNotEmpty) 'quarkPath': qp,
        'title': _displayTitle(hit),
        'posterUrl': hit.series.posterUrl,
        'seriesKey': hit.series.id,
      };
    }
    return null;
  }

  /// 最近看的（按最后观看时间倒序，按剧去重，最多 10 部）
  List<Map<String, dynamic>> _recentSeries(AppSession s) {
    final sorted = s.history.reversed.toList()
      ..sort((a, b) {
        final ta =
            parseHistoryTime(a['lastWatchTime'] ?? a['updatedAt'])
                    ?.millisecondsSinceEpoch ??
                0;
        final tb =
            parseHistoryTime(b['lastWatchTime'] ?? b['updatedAt'])
                    ?.millisecondsSinceEpoch ??
                0;
        return tb.compareTo(ta);
      });
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final raw in sorted) {
      final hit = _resolveHistory(raw);
      if (hit == null) continue;
      if (!seen.add(hit.series.id)) continue;
      final resolved = resolveHistoryItem(raw);
      out.add({
        ...raw,
        'title': resolved.title,
        'seriesTitle': hit.series.title,
        'episodeLabel': resolved.episodeLabel,
        'sourceKind': resolved.sourceKind,
        'sourceLabel': resolved.sourceLabel,
        'progress': resolved.progress,
        'duration': resolved.duration,
        'ratio': resolved.ratio,
        'isFinished': resolved.isFinished,
        'timeLabel': resolved.timeLabel,
        'posterUrl': hit.series.posterUrl,
        'seriesKey': hit.series.id,
      });
      if (out.length >= 10) break;
    }
    return out;
  }

  String _fmtSec(double seconds) {
    final t = seconds.round();
    final h = t ~/ 3600;
    final m = (t % 3600) ~/ 60;
    final sec = t % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    return '$m:${sec.toString().padLeft(2, '0')}';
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

  /// 进固定房：先确保房间存在，再切过去。
  ///
  /// 为什么不直接 switchRoom：第一次用时房间还没建，
  /// ensureCoupleRoom 会创建并返回 id，之后就一直复用同一个。
  Future<void> _openCoupleRoom() async {
    if (_enteringRoom || _roomOpen) return;
    _enteringRoom = true;
    try {
      final s = AppSession.I;
      final curId = (s.roomState['id'] ?? '').toString().toUpperCase();
      // 对方真在某个播放页里 → 优先去对方所在的房间
      if (s.partnerOnline && s.partnerInRoom && s.partnerRoomId.isNotEmpty) {
        final targetId = s.partnerRoomId.toUpperCase();
        if (curId == targetId) {
          _openRoom();
          return;
        }
        final sw = await _switchRoomHandlingPassword(targetId);
        if (!mounted) return;
        if (sw['success'] == true) {
          _openRoom();
          return;
        }
      }
      // 已经在固定房里 → 直接进房间页
      if (curId.isNotEmpty && curId == s.coupleRoomId.toUpperCase()) {
        _openRoom();
        return;
      }
      final r = await s.ensureCoupleRoom();
      if (!mounted) return;
      if (r['success'] != true) {
        showToast(context, (r['error'] ?? '进房间失败').toString());
        return;
      }
      final roomId = (r['roomId'] ?? '').toString();
      if (roomId.isEmpty) {
        showToast(context, '房间号为空');
        return;
      }
      final sw = await _switchRoomHandlingPassword(roomId);
      if (!mounted) return;
      if (sw['success'] != true) {
        showToast(context, (sw['error'] ?? '切换房间失败').toString());
        return;
      }
      _openRoom();
    } finally {
      _enteringRoom = false;
    }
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
      final rawFileId = (item['fileId'] ?? '').toString();
      final isCloudSource = rawFileId.startsWith('remote:') ||
          rawFileId.startsWith('hongguo:') ||
          (item['source'] ?? '').toString() == 'quark' ||
          (item['source'] ?? '').toString() == 'hongguo';
      final want = (item['roomId'] ?? '').toString().toUpperCase();
      final curId = (s.roomState['id'] ?? '').toString().toUpperCase();
      var inTargetRoom = false;
      if (want.isNotEmpty) {
        if (curId == want) {
          inTargetRoom = true;
        } else {
          final sw = await _switchRoomHandlingPassword(want);
          if (!mounted) return;
          if (sw['success'] == true) {
            inTargetRoom = true;
          } else if (!isCloudSource) {
            showToast(context, (sw['error'] ?? '切换房间失败').toString());
            return;
          }
        }
      }
      if (!inTargetRoom &&
          (curId.isEmpty || curId != s.coupleRoomId.toUpperCase())) {
        final r = await s.ensureCoupleRoom();
        if (!mounted) return;
        if (r['success'] == true) {
          final roomId = (r['roomId'] ?? '').toString();
          if (roomId.isNotEmpty) {
            final sw = await _switchRoomHandlingPassword(roomId);
            if (!mounted) return;
            if (sw['success'] != true) {
              showToast(context, (sw['error'] ?? '切换房间失败').toString());
              return;
            }
          }
        }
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
  Future<void> _remindPartner(AppSession s, String who) async {
    if (_reminding) return;
    setState(() => _reminding = true);
    final r = await AppSession.I.watchNotifyPartner(
      partner: s.couplePartner,
    );
    if (!mounted) return;
    setState(() => _reminding = false);
    if (r['success'] == true) {
      final to = (r['to'] ?? '').toString();
      showToast(context, to.isEmpty ? '已提醒 $who' : '已提醒 $who（$to）');
    } else {
      showToast(context, (r['error'] ?? '提醒失败').toString());
    }
  }

  /// 手动指定对方并立即绑定（无确认流程）
  Future<void> _sendBindRequest() async {
    final name = _partnerInput.text.trim();
    if (name.isEmpty) {
      showToast(context, '请输入对方用户名');
      return;
    }
    setState(() => _binding = true);
    final r = await AppSession.I.coupleBindDirect(name);
    if (!mounted) return;
    setState(() => _binding = false);
    if (r['success'] == true) {
      _partnerInput.clear();
      showToast(context, (r['message'] ?? '已绑定').toString());
    } else {
      showToast(context, (r['error'] ?? '绑定失败').toString());
    }
  }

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
    // 进首页立刻拉一次，之后每 15 秒刷新房间与伴侣在线状态（防止漏掉推送）
    AppSession.I.loadOnlineRooms();
    _roomsTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      final s = AppSession.I;
      unawaited(s.loadOnlineRooms());
      if (s.isForeground && s.connected && s.couplePartner.isNotEmpty) {
        unawaited(s.refreshProfile());
      }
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
    homeTabRequest.removeListener(_onHomeTabRequest);
    _roomsTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _joinByCode() async {
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty) {
      showToast(context, '请输入房间码');
      return;
    }
    await _tryJoin(code, '');
  }

  Future<void> _tryJoin(String code, String password, {bool allowPrompt = true}) async {
    setState(() => _joining = true);
    final resp = await _switchRoomHandlingPassword(
      code,
      initialPassword: password,
    );
    if (!mounted) return;
    setState(() => _joining = false);

    if (resp['success'] == true) {
      _code.clear();
      _openRoom();
      return;
    }
    showToast(context, AppSession.I.lastError ?? '进不去这个房间');
  }

  /// 房间卡片右上角三点菜单：设置封面 / 删除房间
  Future<void> _roomMenu(String roomId, String name) async {
    final c = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(22),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(15, w: FontWeight.w800)),
              ),
              _roomMenuItem(Icons.image_outlined, '设置房间封面', 'cover',
                  '用图床直链做封面'),
              _roomMenuItem(Icons.speed_rounded, '播放倍速', 'rate',
                  '设置房间共享倍速'),
              _roomMenuItem(Icons.delete_outline, '删除房间', 'delete',
                  '聊天、片源、播放记录一起清掉', danger: true),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!mounted || c == null) return;
    if (c == 'cover') await _setCoverFlow(roomId, name);
    if (c == 'rate') await _setRoomRateFlow();
    if (c == 'delete') await _deleteRoom(roomId, name);
  }

  /// 房间共享倍速：和播放页的倍速面板同源（服务端 playback-command rate）
  static const List<double> _roomRateOptions = [0.5, 1.0, 1.25, 1.5, 2.0, 3.0, 3.5, 4.0];

  Future<void> _setRoomRateFlow() async {
    final s = AppSession.I;
    final cur = double.tryParse('${s.playback['playbackRate'] ?? 1}') ?? 1;
    final picked = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('播放倍速', style: t(15, w: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('全房间同步生效', style: T2.caption),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final r in _roomRateOptions)
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, r),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: (cur - r).abs() < 0.01
                              ? P.primary
                              : P.surfaceAlt,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text('${r}x',
                            style: t(13.5,
                                w: FontWeight.w700,
                                color: (cur - r).abs() < 0.01
                                    ? Colors.white
                                    : P.ink2)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final resp = await s.playbackCommand('rate', rate: picked);
    if (!mounted) return;
    if (resp['success'] == false) {
      showToast(context,
          (resp['error'] ?? resp['message'] ?? '设置倍速失败').toString());
    } else {
      showToast(context, '倍速已设为 ${picked}x');
      setState(() {});
    }
  }

  Widget _roomMenuItem(IconData icon, String label, String value, String desc,
      {bool danger = false}) {
    final color = danger ? P.danger : P.ink;
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: t(14.5, w: FontWeight.w700, color: color)),
                  const SizedBox(height: 2),
                  Text(desc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t(11, w: FontWeight.w500, color: P.ink3)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 设置房间封面：输入图床直链，留空则清除
  Future<void> _setCoverFlow(String roomId, String name) async {
    final cur = (AppSession.I.roomState['coverUrl'] ?? '').toString();
    final ctrl = TextEditingController(text: cur);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('房间封面', style: T2.sheetTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('粘贴图床图片直链（http/https）。留空保存则清除封面。', style: T2.caption),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLines: 3,
              minLines: 1,
              style: t(13, w: FontWeight.w600),
              decoration: InputDecoration(
                hintText: 'https://example.com/cover.jpg',
                hintStyle: t(13, w: FontWeight.w500, color: P.ink3),
                filled: true,
                fillColor: P.surfaceAlt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: t(14, w: FontWeight.w600, color: P.ink2)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('保存', style: t(14, w: FontWeight.w800, color: P.primary)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null || !mounted) return;
    final resp = await AppSession.I.setRoomCover(res, roomId: roomId);
    if (!mounted) return;
    if (resp['success'] == true) {
      showToast(context, res.isEmpty ? '封面已清除' : '封面已更新');
      setState(() {});
    } else {
      showToast(context,
          (resp['error'] ?? resp['message'] ?? '保存失败').toString());
    }
  }

  /// 删除房间（仅自己拥有的房间显示入口）
  Future<void> _deleteRoom(String roomId, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.surface,
        title: Text('删除房间', style: T2.sheetTitle),
        content: Text('确定删除「$name」($roomId)？房间内的聊天、片源和播放记录都会一起清掉，无法恢复。',
            style: T2.caption),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: t(14, w: FontWeight.w600, color: P.ink2)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: t(14, w: FontWeight.w800, color: P.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _joining = true);
    final resp = await AppSession.I.deleteRoom(roomId);
    if (!mounted) return;
    setState(() => _joining = false);
    if (resp['success'] == true) {
      showToast(context, '房间已删除');
      // 房间卡片来自 onlineRooms（/api/online-rooms），
      // 只刷 loadFiles 不会让卡片消失，必须同时重拉房间列表。
      await AppSession.I.loadOnlineRooms();
      await AppSession.I.loadFiles();
      if (!mounted) return;
      setState(() {});
    } else {
      showToast(context, AppSession.I.lastError ??
          (resp['message'] ?? resp['error'] ?? '删除失败').toString());
    }
  }

  Future<void> _createRoomFlow() async {
    final s = AppSession.I;
    final nameCtrl = TextEditingController(
      text: '${(s.me['username'] ?? s.me['name'] ?? '我')} 的房间',
    );
    final idCtrl = TextEditingController();
    var maxUsers = 8.0;

    final created = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: P.track,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('开个房间', style: T2.sheetTitle),
                const SizedBox(height: 6),
                Text('房间码自动生成，也可以自己指定', style: T2.caption),
                const SizedBox(height: 16),
                TicketField(
                  controller: nameCtrl,
                  label: '房间名称',
                  hint: '例如：周末电影',
                ),
                const SizedBox(height: 12),
                TicketField(
                  controller: idCtrl,
                  label: '房间号（可选）',
                  hint: '4-32 位大写字母或数字',
                  icon: Icons.tag,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text('人数上限', style: t(12.5, w: FontWeight.w700, color: P.ink2)),
                    const Spacer(),
                    Text('${maxUsers.round()} 人',
                        style: t(13, w: FontWeight.w700, color: P.primary)),
                  ],
                ),
                Slider(
                  value: maxUsers,
                  min: 2,
                  max: 50,
                  divisions: 48,
                  activeColor: P.primary,
                  inactiveColor: P.track,
                  onChanged: (v) => setSheet(() => maxUsers = v),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: PillButton(
                    label: '创建并进入',
                    height: 52,
                    fontSize: 16,
                    onTap: () => Navigator.pop(ctx, true),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (created != true || !mounted) return;
    setState(() => _joining = true);
    final resp = await AppSession.I.createRoom(
      roomName: nameCtrl.text.trim().isEmpty ? '我的房间' : nameCtrl.text.trim(),
      customRoomId: idCtrl.text,
      maxUsers: maxUsers.round(),
    );
    if (!mounted) return;
    setState(() => _joining = false);
    if (resp['success'] == true) {
      showToast(context, '房间已创建');
      _openRoom();
    } else {
      showToast(context, AppSession.I.lastError ?? '建房失败');
    }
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
    return Scaffold(
      backgroundColor: P.bg,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                Expanded(
                  // tab 顺序：0 一起看 / 1 片库 / 2 片源 / 3 我的
                  // 保留已访问 tab 的 State，避免切换 tab 后滚动位置和搜索筛选丢失
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      _watchTab(s),
                      _visitedTabs.contains(1)
                          ? const LibraryScreen()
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
                            )
                          : const SizedBox.shrink(),
                    ],
                  ),
                ),
                CapsuleTabBar(index: _tab, onChanged: (i) => setState(() => _tab = i)),
              ],
            ),
          ),
          if (!_roomOpen)
            VideoCallOverlay(
              initialTop: MediaQuery.paddingOf(context).top + 72,
              partnerLabel: partnerLabel,
            ),
        ],
      ),
    );
  }

  /// 当前房间卡片的封面地址。
  /// 优先用房主设置的房间封面（图床直链），没有才回落到在播视频的缩略图。
  String? _currentCoverUrl(AppSession s) {
    // 1) 房主手动设的封面优先
    final roomCover = (s.roomState['coverUrl'] ?? '').toString().trim();
    if (roomCover.isNotEmpty) return roomCover;

    // 2) 云端播放：用「正在看的那部剧」的海报。
    //
    // 云端播放的 playback.fileId 是 remote:xxx，files 里查不到，
    // 但 quarkPath 能反查片库——找到这部剧的 posterUrl 当封面。
    // 这样房间卡片显示的就是当前在看的影视剧封面，而不是空白/默认图。
    if (s.isRemotePlayback) {
      final qp = (s.remotePlayback['quarkPath'] ?? '').toString().trim();
      if (qp.isNotEmpty) {
        for (final g in LibraryStore.I.groups()) {
          for (final e in g.episodes) {
            if (e.quarkPath == qp) {
              final poster = g.meta.posterUrl.trim();
              if (poster.isNotEmpty) return poster;
              break;
            }
          }
        }
      }
      // 片库里没这张海报，退回视频缩略图（如果有）
    }

    // 3) 房间上传文件：用文件缩略图
    final fileId = (s.playback['fileId'] ?? '').toString();
    if (fileId.isEmpty) return null;
    final f = s.fileById(fileId);
    if (f == null) return null;
    final thumb = (f['thumbnailUrl'] ?? '').toString().trim();
    if (thumb.isEmpty) return null;
    final url = s.mediaUrlWithToken(thumb);
    return url.isEmpty ? null : url;
  }

  Widget _watchTab(AppSession s) {
    // 还没绑定伴侣 → 手动指定页。
    //
    // 正常情况下服务端登录时会自动配对（autoPairCouple），走到这里
    // 说明服务端上只有自己一个真实账号，或自动配对没成功。
    // 让用户手动填对方用户名，填完立即绑定，没有确认环节。
    if (s.couplePartner.isEmpty) {
      return _bindPartnerView(s);
    }
    final recent = _recentSeries(s);
    return RefreshIndicator(
      color: P.primary,
      onRefresh: () => _refreshHome(s),
      child: ListView(
        padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 0),
        children: [
          _header(s),
          const SizedBox(height: 18),
          _partnerStatusCard(s),
          const SizedBox(height: 14),
          _continueCard(s),
          const SizedBox(height: 24),
          if (recent.isNotEmpty) ...[
            SectionHeader(
              title: '最近看的',
              trailing: '全部历史 ›',
              onTrailing: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => WatchHistoryScreen(onResume: _resumeLast),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _recentRow(s, recent),
            const SizedBox(height: 24),
          ],
          _coupleSummary(s),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  // ------------------------------------------------------------
  //  顶部：两人的名字
  // ------------------------------------------------------------
  Widget _header(AppSession s) {
    final me = (s.me['displayName'] ?? s.me['username'] ?? '').toString();
    final partner = s.partnerDisplayName;
    // 两人 displayName 相同时（比如都叫 Xin），「Xin ♡ Xin」看不出谁是谁。
    // 这种情况改用「你 ♡ 对方」，一眼就知道哪个是自己。
    final sameName = partner.isNotEmpty && partner == me;
    return Row(
      children: [
        Expanded(
          child: partner.isEmpty
              ? Text(
                  me,
                  style: t(22, w: FontWeight.w700, color: P.ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : Text.rich(
                  TextSpan(
                    style: t(22, w: FontWeight.w700, color: P.ink),
                    children: [
                      TextSpan(text: sameName ? '你 ' : '$me '),
                      TextSpan(
                        text: '♡',
                        style: TextStyle(color: P.primary),
                      ),
                      TextSpan(text: ' $partner'),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
        IconButton.filledTonal(
          onPressed: _refreshing ? null : () => _refreshHome(s),
          tooltip: '刷新状态',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: P.surfaceHigh,
            foregroundColor: P.ink2,
          ),
          icon: _refreshing
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: P.primary,
                  ),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          onPressed: widget.onLogout,
          tooltip: '退出登录',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: P.surfaceHigh,
            foregroundColor: P.ink2,
          ),
          icon: const Icon(Icons.logout_rounded, size: 20),
        ),
      ],
    );
  }

  // ------------------------------------------------------------
  //  伴侣状态卡：在线 / 离线
  // ------------------------------------------------------------
  Widget _partnerStatusCard(AppSession s) {
    final online = s.partnerOnline;
    final partner = s.partnerDisplayName;
    // 对方和自己同名时，用「TA」代替，避免「Xin 在线了」分不清是谁在线
    final me = (s.me['displayName'] ?? s.me['username'] ?? '').toString();
    final who = partner == me ? 'TA' : partner;
    // 对方真在播放页且同一房间 → 显示「就在房间里」；
    // 否则如果在线只停在首页 → 显示「在线了」
    final sameRoom = s.partnerRoomId.isNotEmpty &&
        (s.roomState['id'] ?? '').toString().toUpperCase() ==
            s.partnerRoomId.toUpperCase();
    final inSameRoom = online &&
        (s.hasPartnerInRoomFlag ? (s.partnerInRoom && sameRoom) : sameRoom);

    final String title;
    final String sub;
    if (inSameRoom) {
      title = '$who 就在房间里';
      sub = '点一下进去一起看';
    } else if (online) {
      title = '$who 在线了';
      sub = '随时可以开始';
    } else {
      title = '$who 还没上线';
      sub = '先把片挑好，TA 一来就能开始';
    }

    // 离线时按钮改成「提醒」：点一下给 TA 发 QQ 邮件，不打开房间。
    final offline = !online;
    final buttonLabel = inSameRoom
        ? '进入'
        : (offline ? (_reminding ? '发送中…' : '提醒') : '一起看');
    final cardBg = online ? P.primaryContainer : P.surface;
    final titleColor = online ? P.onPrimaryContainer : P.ink;
    final subColor = online
        ? P.onPrimaryContainer.withValues(alpha: 0.78)
        : P.ink2;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: offline ? () => _remindPartner(s, who) : _openCoupleRoom,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: online ? P.primary : P.surfaceHigh,
                ),
                child: Icon(
                  online
                      ? Icons.favorite_rounded
                      : Icons.notifications_none_rounded,
                  size: 19,
                  color: online ? P.onPrimary : P.ink2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: T2.titleMedium.copyWith(
                          fontSize: 15.5,
                          height: 1.25,
                          color: titleColor,
                        )),
                    const SizedBox(height: 3),
                    Text(sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: T2.labelMedium.copyWith(color: subColor)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (online && s.couplePartner.isNotEmpty) ...[
                AnimatedBuilder(
                  animation: VoiceService.I,
                  builder: (context, _) {
                    final v = VoiceService.I;
                    final inVideo = v.hasAnyVideo || v.videoInviteOutgoing;
                    return IconButton.filledTonal(
                      onPressed: () async {
                        if (inVideo) {
                          await showVideoCallControlSheet(
                            context,
                            partnerUsername: s.couplePartner,
                          );
                          return;
                        }
                        await v.requestVideoCall(
                          partnerUsername: s.couplePartner,
                        );
                        if (context.mounted && v.lastMessage.isNotEmpty) {
                          showToast(context, v.lastMessage);
                        }
                      },
                      tooltip: '前置视频通话',
                      constraints:
                          const BoxConstraints.tightFor(width: 36, height: 36),
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: inVideo
                            ? P.primary
                            : P.onPrimaryContainer.withValues(alpha: 0.12),
                        foregroundColor:
                            inVideo ? P.onPrimary : P.onPrimaryContainer,
                      ),
                      icon: Icon(
                        inVideo
                            ? Icons.videocam_rounded
                            : Icons.video_call_rounded,
                        size: 19,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
              if (online)
                FilledButton(
                  onPressed: _openCoupleRoom,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(P.rCta),
                    ),
                  ),
                  child: Text(buttonLabel),
                )
              else
                FilledButton.tonal(
                  onPressed: _reminding ? null : () => _remindPartner(s, who),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(P.rCta),
                    ),
                  ),
                  child: Text(buttonLabel),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  //  续播卡：上次看到哪
  // ------------------------------------------------------------
  Widget _continueCard(AppSession s) {
    final last = _lastWatched(s);
    if (last == null) {
      return Material(
        color: P.surface,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: P.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.movie_outlined,
                    size: 24, color: P.onPrimaryContainer),
              ),
              const SizedBox(height: 12),
              Text('还没一起看过片', style: T2.titleSmall),
              const SizedBox(height: 5),
              Text('去片库挑一部，或者直接进房间', style: T2.caption),
            ],
          ),
        ),
      );
    }

    final title = (last['title'] ?? '').toString();
    final progress = (last['progress'] as num?)?.toDouble() ?? 0;
    final duration = (last['duration'] as num?)?.toDouble() ?? 0;
    final ratio = duration > 0 ? (progress / duration).clamp(0.0, 1.0) : 0.0;
    final poster = (last['posterUrl'] ?? '').toString();

    final remain = (duration - progress).clamp(0.0, double.infinity).toDouble();
    return Material(
      color: P.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _resumeLast(last),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(P.rTile),
                child: SizedBox(
                  width: 62,
                  height: 84,
                  child: NetPoster(
                    url: poster,
                    memCacheWidth: 200,
                    fallbackSize: 22,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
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
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text('继续看',
                              style: T2.labelSmall
                                  .copyWith(color: P.onPrimaryContainer)),
                        ),
                        const Spacer(),
                        if (duration > 0)
                          Text('剩 ${_fmtSec(remain)}',
                              style: T2.tabular(
                                  T2.labelSmall.copyWith(color: P.ink3))),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title.isEmpty ? '上次看的片' : title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: T2.titleSmall.copyWith(height: 1.3),
                    ),
                    const SizedBox(height: 10),
                    // 用自绘进度条而不是 LinearProgressIndicator：
                    // 进度极小时（比如刚看 1 分钟、总长 97 分钟，ratio≈0.01）
                    // 4px 高度只能画出不到 1px 的圆点，看起来像没有进度。
                    // 这里给最小可见宽度 12px，并让圆点始终有圆角。
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LayoutBuilder(
                        builder: (ctx, box) {
                          const minW = 12.0;
                          final w = box.maxWidth;
                          final filled = ratio <= 0
                              ? 0.0
                              : (w * ratio).clamp(minW, w);
                          return Stack(
                            children: [
                              Container(height: 5, color: P.surfaceHighest),
                              Container(
                                height: 5,
                                width: filled,
                                decoration: BoxDecoration(
                                  color: P.primary,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(Icons.play_circle_filled_rounded,
                  size: 32, color: P.primary),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  //  最近看的剧：MD3 海报进度卡 + 长按快捷管理
  // ------------------------------------------------------------
  Future<void> _showRecentItemMenu(Map<String, dynamic> item) async {
    final title = (item['title'] ?? item['seriesTitle'] ?? '最近看的片').toString();
    final act = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(P.rSheet)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: P.line,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: Icon(Icons.play_arrow_rounded, color: P.primary),
                title: Text('继续观看', style: T2.bodyLarge),
                onTap: () => Navigator.pop(ctx, 'play'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: P.danger),
                title: Text('从历史记录中移除',
                    style: T2.bodyLarge.copyWith(color: P.danger)),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'play') {
      await _resumeLast(item);
    } else if (act == 'remove') {
      final resp = await AppSession.I.deleteWatchHistory(items: [item]);
      if (!mounted) return;
      showToast(
        context,
        resp['success'] == true
            ? '已从历史记录中移除'
            : (resp['error'] ?? '移除失败').toString(),
      );
    }
  }

  Widget _recentRow(AppSession s, List<Map<String, dynamic>> list) {
    return SizedBox(
      height: 222,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: P.gapMd),
        itemBuilder: (_, i) {
          final item = list[i];
          final poster = (item['posterUrl'] ?? '').toString();
          final seriesTitle =
              (item['seriesTitle'] ?? item['title'] ?? '').toString();
          final epLabel = (item['episodeLabel'] ?? '').toString();
          final srcLabel = (item['sourceLabel'] ?? '').toString();
          final progress = (item['progress'] as num?)?.toDouble() ?? 0;
          final duration = (item['duration'] as num?)?.toDouble() ?? 0;
          final ratio = (item['ratio'] as num?)?.toDouble() ??
              (duration > 0 ? (progress / duration).clamp(0.0, 1.0) : 0.0);
          final isFinished = item['isFinished'] == true;
          final timeLabel = (item['timeLabel'] ?? '').toString();

          final statusBase = isFinished
              ? '已看完'
              : duration > 0
                  ? '已看 ${(ratio * 100).round()}%'
                  : _fmtSec(progress);
          final subText = timeLabel.isNotEmpty
              ? '$statusBase · $timeLabel'
              : statusBase;

          return SizedBox(
            width: 120,
            child: Material(
              color: P.surface,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _resumeLast(item),
                onLongPress: () => _showRecentItemMenu(item),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 120,
                      height: 152,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          NetPoster(
                            url: poster,
                            fallbackText: seriesTitle,
                            memCacheWidth: 300,
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 54,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.72),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (srcLabel.isNotEmpty && srcLabel != '房间')
                            Positioned(
                              top: 7,
                              left: 7,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  srcLabel,
                                  style: t(9.5,
                                      w: FontWeight.w700,
                                      color: Colors.white),
                                ),
                              ),
                            ),
                          if (epLabel.isNotEmpty || isFinished)
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: 8,
                              child: Text(
                                isFinished ? '已看完' : epLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t(11,
                                    w: FontWeight.w700, color: Colors.white),
                              ),
                            ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LayoutBuilder(
                              builder: (ctx, box) {
                                final w = box.maxWidth;
                                final filled = ratio <= 0
                                    ? 0.0
                                    : (w * ratio).clamp(10.0, w);
                                return Stack(
                                  children: [
                                    Container(
                                        height: 3.5, color: Colors.white24),
                                    Container(
                                      height: 3.5,
                                      width: filled,
                                      decoration: BoxDecoration(
                                        color: P.primary,
                                        borderRadius: const BorderRadius.only(
                                          topRight: Radius.circular(999),
                                          bottomRight: Radius.circular(999),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              seriesTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T2.titleSmall
                                  .copyWith(fontSize: 13, height: 1.25),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T2.tabular(
                                  T2.labelSmall.copyWith(color: P.ink3)),
                            ),
                          ],
                        ),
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

  // ------------------------------------------------------------
  //  底部：累计统计（点击进「我们的记录」）
  // ------------------------------------------------------------
  Widget _coupleSummary(AppSession s) {
    final cs = s.coupleStats;
    final sec = (cs['togetherSeconds'] as num?)?.toInt() ?? 0;
    final eps = (cs['episodesTogether'] as num?)?.toInt() ?? 0;
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final durationText = sec <= 0
        ? '还没开始'
        : (h > 0 ? '$h 小时 $m 分' : '$m 分钟');

    return Material(
      color: P.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const CoupleStatsScreen()),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: P.primaryContainer,
                  borderRadius: BorderRadius.circular(P.rTile),
                ),
                child: Center(
                  child: Icon(Icons.favorite_rounded,
                      size: 20, color: P.onPrimaryContainer),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('一起看了 $durationText',
                        style: T2.tabular(T2.titleSmall)),
                    const SizedBox(height: 2),
                    Text(eps > 0 ? '$eps 集 · 查看全部记录' : '查看全部记录',
                        style:
                            T2.tabular(T2.labelSmall.copyWith(color: P.ink3))),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: P.ink3),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  //  未绑定：引导页
  // ------------------------------------------------------------
  Widget _bindPartnerView(AppSession s) {
    return ListView(
      padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 0),
      children: [
        _header(s),
        const SizedBox(height: 40),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: P.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Icon(Icons.favorite_rounded,
                      size: 30, color: P.onPrimaryContainer),
                ),
              ),
              const SizedBox(height: 18),
              Text('先找到 TA',
                  style: T2.titleLarge.copyWith(color: P.ink)),
              const SizedBox(height: 8),
              Text(
                '输入对方的用户名，填完立即绑定。\n绑定后首页会显示 TA 在不在线。',
                textAlign: TextAlign.center,
                style: T2.bodyMedium.copyWith(color: P.ink2, height: 1.6),
              ),
              const SizedBox(height: 22),
              TextField(
                controller: _partnerInput,
                style: T2.bodyLarge,
                cursorColor: P.primary,
                decoration: InputDecoration(
                  hintText: '对方用户名',
                  hintStyle: T2.bodyLarge.copyWith(color: P.ink3),
                  filled: true,
                  fillColor: P.surfaceHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(P.rField),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(P.rField),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(P.rField),
                    borderSide: BorderSide(color: P.primary, width: 2),
                  ),
                ),
                onSubmitted: (_) => _sendBindRequest(),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: PillButton(
                  label: '绑定',
                  height: 50,
                  fontSize: 15.5,
                  loading: _binding,
                  onTap: _binding ? null : _sendBindRequest,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }


}

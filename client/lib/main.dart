import 'profile_page.dart';

import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'drive_cache.dart';
import 'sources.dart';
import 'room_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DriveCache.prepare();
  runApp(const SwApp());
}

typedef LoginAction = Future<LoginResult> Function({
  required String serverUrl,
  required String username,
  required String password,
  required String roomId,
  required String roomPassword,
});

typedef AccountAction = Future<LoginResult> Function({
  required AccountActionKind kind,
  required String serverUrl,
  required String username,
  required String email,
  required String password,
  required String verificationCode,
  required String inviteCode,
});

enum _AccountMode { login, register, recover }

class SwApp extends StatelessWidget {
  const SwApp({super.key, this.loginAction, this.accountAction});

  final LoginAction? loginAction;
  final AccountAction? accountAction;

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF356AE6);
    return MaterialApp(
      title: '星辰',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: primary),
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE6E8EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: primary, width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFBA1A1A)),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFBA1A1A), width: 1.5),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          height: 68,
          labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
        ),
      ),
      // Keep modal routes above the draggable diagnostics chip.
      home: Stack(
        children: [
          Positioned.fill(
            child: MainPage(
              loginAction: loginAction,
              accountAction: accountAction,
            ),
          ),
          const _NetworkLogOverlay(),
        ],
      ),
    );
  }
}

class MainPage extends StatefulWidget {
  const MainPage({super.key, this.loginAction, this.accountAction});

  final LoginAction? loginAction;
  final AccountAction? accountAction;

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> with WidgetsBindingObserver {
  final preview = sourcePreviewBuild ? PreviewRooms() : null;
  String? activity;
  int index = 0;
  bool _authenticated = false;
  final auth = AuthService.instance;
  Room? _room;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth.room.addListener(_syncRoom);
    auth.signedIn.addListener(_syncLogin);
    if (widget.loginAction == null) {
      _authenticated = auth.signedIn.value;
      _room = auth.room.value;
      unawaited(auth.restore());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) auth.retryNow();
  }

  void _syncRoom() {
    setState(() {
      _room = auth.room.value;
      if (_room == null) _inRoom = false;
    });
  }

  void _syncLogin() {
    if (auth.signedIn.value) {
      setState(() {
        _authenticated = true;
        _room = auth.room.value;
      });
    } else {
      setState(() {
        _authenticated = false;
        _inRoom = false;
        _room = null;
        index = 0;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    auth.room.removeListener(_syncRoom);
    auth.signedIn.removeListener(_syncLogin);
    super.dispose();
  }

  void _back() {
    auth.reportPlayer(false);
    setState(() => _inRoom = false);
  }

  bool _inRoom = false;

  static const pages = <({String title, IconData icon})>[
    (title: '房间', icon: Icons.meeting_room_outlined),
    (title: '片库', icon: Icons.video_library_outlined),
    (title: '片源', icon: Icons.link_outlined),
    (title: '我的', icon: Icons.person_outline),
  ];

  Future<void> _selectTab(int value) async {
    if (_inRoom) auth.reportPlayer(false);
    if (value == 3 && !_authenticated) {
      await _openLogin(targetIndex: value);
      return;
    }
    setState(() {
      activity = null;
      index = value;
      _inRoom = false;
    });
  }

  Future<void> _openLogin({required int targetIndex}) async {
    if (widget.loginAction == null && auth.readingSession != null) {
      await auth.readingSession;
      if (!mounted ||
          auth.signedIn.value ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
    }
    if (widget.loginAction == null && auth.recovering.value) {
      final cancel = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('正在恢复登录'),
          content: const Text('网络恢复后会自动重试。重新登录将清除本机保存的会话。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('继续等待'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('重新登录'),
            ),
          ],
        ),
      );
      if (!mounted || cancel != true || auth.signedIn.value) return;
      await auth.logout();
      if (!mounted) return;
    }
    final joinedRoom = await showDialog<LoginResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (_) => LoginDialog(
        loginAction: widget.loginAction,
        accountAction: widget.accountAction,
      ),
    );
    if (!mounted || joinedRoom == null) return;
    if (widget.loginAction == null && !auth.signedIn.value) return;
    setState(() {
      _authenticated = true;
      _room = widget.loginAction == null
          ? auth.room.value
          : Room.parse(joinedRoom.room);
      index = targetIndex;
      _inRoom = false;
    });
  }

  Future<void> _openRoom() async {
    if (!_authenticated) {
      await _openLogin(targetIndex: 0);
      return;
    }
    if (_room == null) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('无效操作，请先加入房间')));
      return;
    }
    if (!mounted) return;
    auth.reportPlayer(true);
    setState(() => _inRoom = true);
  }

  Future<void> _joinRoom() async {
    if (!_authenticated) {
      await _openLogin(targetIndex: 0);
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const RoomDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = pages[index];
    return Scaffold(
      // Dialog routes handle keyboard insets independently of the home grid.
      resizeToAvoidBottomInset: index == 1 || index == 2,
      backgroundColor: const Color(0xFFEBF2FC),
      body: index == 0
          ? (_inRoom
                ? RoomPlayerPage(room: _room!, onBack: _back)
                : RoomHomePage(
                    previewLive: preview?.current.live ?? false,
                    room: _room,
                    isAuthenticated: _authenticated,
                    onJoinRoom: _joinRoom,
                    onCardTap: _openRoom,
                    onLogin: () => _openLogin(targetIndex: 0),
                  ))
          : index == 1 || index == 2
          ? SourceTab(
              activity: activity,
              library: index == 1,
              preview: preview,
              room: _room,
              openLibrary: () => _selectTab(1),
              openSources: () => _selectTab(2),
              openRoom: () => _selectTab(0),
            )
          : index == 3 && _authenticated
          ? ProfilePage(
              room: _room,
              join: _joinRoom,
              activity: (filter) => setState(() {
                index = 1;
                activity = filter;
              }),
            )
          : _PlaceholderPage(page: page),
      bottomNavigationBar: _FloatingNavigationBar(
        selectedIndex: index,
        onDestinationSelected: _selectTab,
        pages: pages,
      ),
    );
  }
}

class _NetworkLogOverlay extends StatefulWidget {
  const _NetworkLogOverlay();

  @override
  State<_NetworkLogOverlay> createState() => _NetworkLogOverlayState();
}

class _NetworkLogOverlayState extends State<_NetworkLogOverlay> {
  bool _expanded = false;
  Offset _offset = Offset.zero;

  String _time(DateTime value) {
    final h = value.hour.toString().padLeft(2, '0');
    final m = value.minute.toString().padLeft(2, '0');
    final s = value.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Color _color(NetworkLogLevel level) => switch (level) {
    NetworkLogLevel.success => const Color(0xFF4ADE80),
    NetworkLogLevel.warning => const Color(0xFFFBBF24),
    NetworkLogLevel.error => const Color(0xFFF87171),
    NetworkLogLevel.info => const Color(0xFF93C5FD),
  };

  @override
  Widget build(BuildContext context) {
    final logs = NetworkLogController.instance;
    return IgnorePointer(
      ignoring: false,
      child: AnimatedBuilder(
        animation: logs,
        builder: (context, _) {
          final entries = logs.entries;
          final hasError = entries.any(
            (entry) => entry.level == NetworkLogLevel.error,
          );
          final status = AuthService.instance.recovering.value
              ? '正在重连'
              : logs.connected
              ? '已连接'
              : hasError
              ? '连接异常'
              : entries.isEmpty
              ? '待连接'
              : '未连接';
          final statusColor = AuthService.instance.recovering.value
              ? const Color(0xFF9CA3AF)
              : logs.connected
              ? const Color(0xFF4ADE80)
              : hasError
              ? const Color(0xFFF87171)
              : const Color(0xFFFBBF24);
          final width = MediaQuery.sizeOf(context).width < 360
              ? MediaQuery.sizeOf(context).width - 24
              : 320.0;
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              // Keep the top-most overlay above the navigation bar without
              // covering its hit targets.
              padding: const EdgeInsets.only(right: 12, bottom: 80),
              child: Transform.translate(
                offset: _offset,
                child: _expanded
                    ? _buildPanel(context, width, entries, status, statusColor)
                    : _buildChip(status, statusColor, entries.length),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildChip(String status, Color statusColor, int count) {
    return GestureDetector(
      onTap: () => setState(() => _expanded = true),
      onPanUpdate: (details) => setState(() => _offset += details.delta),
      child: Material(
        color: const Color(0xF2182342),
        elevation: 8,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_tethering, size: 17, color: statusColor),
              const SizedBox(width: 7),
              Text(
                '网络 $status',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(color: statusColor, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(
    BuildContext context,
    double width,
    List<NetworkLogEntry> entries,
    String status,
    Color statusColor,
  ) {
    return Material(
      color: const Color(0xF2182342),
      elevation: 12,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onPanUpdate: (details) =>
                  setState(() => _offset += details.delta),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 13, 8, 10),
                child: Row(
                  children: [
                    Icon(Icons.wifi_tethering, size: 17, color: statusColor),
                    const SizedBox(width: 7),
                    Text(
                      '网络日志 · $status',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '清空日志',
                      visualDensity: VisualDensity.compact,
                      onPressed: NetworkLogController.instance.clear,
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 19,
                        color: Color(0xFFB9C6E5),
                      ),
                    ),
                    IconButton(
                      tooltip: '收起',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _expanded = false),
                      icon: const Icon(
                        Icons.keyboard_arrow_down,
                        size: 21,
                        color: Color(0xFFB9C6E5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0x334E6596)),
            SizedBox(
              height: 240,
              child: entries.isEmpty
                  ? const Center(
                      child: Text(
                        '暂无网络日志\n点击登录后会显示连接过程',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFFB9C6E5), height: 1.5),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _time(entry.time),
                                style: const TextStyle(
                                  color: Color(0xFF8294BB),
                                  fontSize: 10,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  entry.message,
                                  style: TextStyle(
                                    color: _color(entry.level),
                                    fontSize: 11,
                                    height: 1.25,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class RoomHomePage extends StatelessWidget {
  final bool previewLive;
  const RoomHomePage({
    this.previewLive = false,
    super.key,
    required this.room,
    required this.isAuthenticated,
    required this.onJoinRoom,
    required this.onCardTap,
    required this.onLogin,
  });

  final Room? room;
  bool get hasRoom => room != null;
  final bool isAuthenticated;
  final VoidCallback onJoinRoom;
  final VoidCallback onCardTap;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            _RoomToolbar(
              isAuthenticated: isAuthenticated,
              room: room,
              onRoomTap: hasRoom ? () => _showRoomPicker(context) : onJoinRoom,
              onBellTap: isAuthenticated
                  ? () => _showNotifications(context)
                  : onLogin,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: LayoutBuilder(
                    builder: (context, bodyConstraints) {
                      // Give the current room state more visual weight. The four
                      // quick actions keep the lower half compact instead of
                      // stretching to fill the remaining viewport.
                      final heroHeight = (bodyConstraints.maxHeight * .42)
                          .clamp(180.0, 300.0);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: heroHeight,
                            child: _NowPlayingCard(
                              isAuthenticated: isAuthenticated,
                              room: room,
                              onTap: onCardTap,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: _QuickActionGrid(
                              previewLive: previewLive,
                              room: room,
                              onJoin: onJoinRoom,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _manageDeletion(BuildContext context, String id) async {
    final service = AuthService.instance;
    final page = service.adminPage;
    final destination = page == null ? "请先通过 HTTPS 登录服务器。" : "管理页：$page";
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('删除房间'),
        content: Text(
          '当前房号 $id\n\n仅管理员可删除。请在管理页核对房号后确认。删除后房号无法复用，房内成员将离开该房间。\n\n$destination',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          if (page != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('前往管理页'),
            ),
        ],
      ),
    );
    if (!context.mounted || proceed != true || page == null) return;
    if (service.room.value?.id != id || service.adminPage != page) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('房间或账号已变化，请重新打开')));
      return;
    }
    try {
      await const MethodChannel('xingchen/room')
          .invokeMethod<void>('openAdmin', page.toString());
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开管理页，请检查浏览器')));
      }
    }
  }

  void _showRoomPicker(BuildContext context) {
    final parent = context;
    final messenger = ScaffoldMessenger.of(context);
    final id = room!.id;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('复制房号'),
                subtitle: Text(
                  id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () async {
                  Navigator.pop(context);
                  var message = '房号已复制';
                  try {
                    await Clipboard.setData(ClipboardData(text: id));
                  } catch (_) {
                    message = '复制失败，请稍后重试';
                  }
                  if (messenger.mounted) {
                    messenger
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(message)));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('切换房间'),
                onTap: () {
                  Navigator.pop(context);
                  onJoinRoom();
                },
              ),
              if (!AuthService.instance.ownsRoom)
                ListTile(
                  leading: const Icon(Icons.add_home_outlined),
                  title: const Text('创建房间'),
                  onTap: () {
                    Navigator.pop(context);
                    showDialog<void>(
                      context: parent,
                      barrierDismissible: false,
                      builder: (_) => const RoomDialog(startCreating: true),
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('删除房间'),
                subtitle: const Text('需管理员在管理页确认'),
                onTap: () {
                  Navigator.pop(context);
                  _manageDeletion(parent, id);
                },
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: const Text('退出登录并离开房间'),
                onTap: () {
                  Navigator.pop(context);
                  AuthService.instance.logout();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showNotifications(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 28),
          child: ListTile(
            leading: Icon(Icons.notifications_outlined),
            title: Text('暂无新通知'),
            subtitle: Text('加入房间后可以收到成员和播放提醒'),
          ),
        ),
      ),
    );
  }
}

class _RoomToolbar extends StatelessWidget {
  const _RoomToolbar({
    required this.isAuthenticated,
    required this.room,
    required this.onRoomTap,
    required this.onBellTap,
  });

  final bool isAuthenticated;
  final Room? room;
  bool get hasRoom => room != null;
  final VoidCallback onRoomTap;
  final VoidCallback onBellTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onRoomTap,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF101835),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  textStyle: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: Icon(
                  hasRoom ? Icons.keyboard_arrow_down : Icons.add,
                  size: 22,
                ),
                label: Text(
                  hasRoom ? '房间 ${room!.id}' : '加入房间',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: isAuthenticated ? '通知' : '登录查看通知',
            onPressed: onBellTap,
            icon: const Badge(
              smallSize: 8,
              backgroundColor: Color(0xFFFF4245),
              child: Icon(Icons.notifications_none_rounded, size: 26),
            ),
          ),
        ],
      ),
    );
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.isAuthenticated,
    required this.room,
    required this.onTap,
  });

  final bool isAuthenticated;
  final Room? room;
  bool get hasRoom => room != null;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: hasRoom
                  ? const [Color(0xFF172D68), Color(0xFF0B1029)]
                  : const [Color(0xFF27334E), Color(0xFF121A2B)],
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1A041133),
                blurRadius: 18,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                top: -50,
                right: -20,
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Color(0xFF6B8BDB), Color(0x006B8BDB)],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: -30,
                bottom: 65,
                child: Container(
                  width: 220,
                  height: 130,
                  decoration: const BoxDecoration(
                    borderRadius: BorderRadius.all(Radius.circular(120)),
                    gradient: LinearGradient(
                      colors: [Color(0xFF314E96), Color(0x00172D68)],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: AuthService.instance.recovering,
                      builder: (context, offline, _) => Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: offline
                                  ? const Color(0xFF9CA3AF)
                                  : hasRoom
                                  ? const Color(0xFF70F6CA)
                                  : isAuthenticated
                                  ? const Color(0xFFFF5252)
                                  : const Color(0xFFFFC857),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            offline ? '正在重连…' : room?.status ?? '未加入房间',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      room?.title ?? '准备开始观影',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (hasRoom) ...[
                      const SizedBox(height: 6),
                      Text(
                        '点击查看房间',
                        style: const TextStyle(color: Color(0xFFC9D3EA)),
                      ),
                    ] else ...[
                      const SizedBox(height: 6),
                      Text(
                        isAuthenticated ? '点击左上角加入房间' : '点击卡片登录',
                        style: const TextStyle(
                          color: Color(0xFFC9D3EA),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionGrid extends StatelessWidget {
  const _QuickActionGrid({
    required this.room,
    required this.onJoin,
    required this.previewLive,
  });
  final bool previewLive;
  final Room? room;
  final VoidCallback onJoin;
  void members(BuildContext context) {
    if (room == null) {
      onJoin();
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => ValueListenableBuilder<Room?>(
        valueListenable: AuthService.instance.room,
        builder: (context, current, _) {
          final users = current?.members ?? [];
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(title: Text('房间成员（${users.length}）')),
                for (final user in users)
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: Text(
                      (user['displayName'] ?? user['username'] ?? '成员')
                          .toString(),
                    ),
                    trailing: Text(
                      user['isOwner'] == true ||
                              (user['username'] != null &&
                                  user['username'] ==
                                      current?.data['ownerUsername'])
                          ? '房主'
                          : user['inRoom'] == true
                          ? '观影中'
                          : '在线',
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        icon: Icons.group_outlined,
        title: '房间成员',
        subtitle: room == null ? '点击加入' : '${room!.members.length} 人在线',
        color: Color(0xFFD7E5FF),
        iconColor: Color(0xFF103D82),
      ),
      (
        icon: Icons.photo_library_outlined,
        title: '观影相册',
        subtitle: '2 张照片',
        color: Color(0xFFCFEFE8),
        iconColor: Color(0xFF075E55),
      ),
      (
        icon: Icons.live_tv_outlined,
        title: '直播',
        subtitle: '房间频道',
        color: Color(0xFFE6E2FF),
        iconColor: Color(0xFF49399C),
      ),
      (
        icon: Icons.event_available_outlined,
        title: '观影日历',
        subtitle: '12 月 23 日',
        color: Color(0xFFFFE8EF),
        iconColor: Color(0xFFA52D56),
      ),
    ];
    return Column(
      children: [
        for (var row = 0; row < 2; row++) ...[
          if (row > 0) const SizedBox(height: 12),
          Expanded(
            child: Row(
              children: [
                for (var column = 0; column < 2; column++) ...[
                  if (column > 0) const SizedBox(width: 12),
                  Expanded(
                    child: _QuickActionCard(
                      onTap: row == 0 && column == 0
                          ? () => members(context)
                          : row == 1 && column == 0
                          ? () => showLive(context, room, preview: previewLive)
                          : null,
                      item: items[row * 2 + column],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({required this.item, this.onTap});
  final VoidCallback? onTap;

  final ({
    IconData icon,
    String title,
    String subtitle,
    Color color,
    Color iconColor,
  })
  item;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: item.color,
                  shape: BoxShape.circle,
                ),
                child: Icon(item.icon, color: item.iconColor),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF48546B),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FloatingNavigationBar extends StatelessWidget {
  const _FloatingNavigationBar({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.pages,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<({String title, IconData icon})> pages;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Material(
          color: Colors.white,
          elevation: 0,
          borderRadius: BorderRadius.circular(34),
          child: SizedBox(
            height: 76,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = constraints.maxWidth / pages.length;
                final motion = MediaQuery.of(context).disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 260);
                return Stack(
                  children: [
                    AnimatedPositioned(
                      duration: motion,
                      curve: Curves.easeOutCubic,
                      left: itemWidth * selectedIndex + (itemWidth - 56) / 2,
                      top: 10,
                      width: 56,
                      height: 32,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xFFD7E5FF),
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < pages.length; i++)
                          Expanded(
                            child: _AppleMotionNavItem(
                              title: pages[i].title,
                              icon: pages[i].icon,
                              selected: selectedIndex == i,
                              motion: motion,
                              onTap: () => onDestinationSelected(i),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable Apple Design style navigation item. The selected state is
/// interruptible and always animates from its current presentation value.
class _AppleMotionNavItem extends StatelessWidget {
  const _AppleMotionNavItem({
    required this.title,
    required this.icon,
    required this.selected,
    required this.motion,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final bool selected;
  final Duration motion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 32,
              child: AnimatedScale(
                scale: selected ? 1.08 : 1,
                duration: motion,
                curve: Curves.easeOutCubic,
                child: Icon(
                  icon,
                  color: selected
                      ? const Color(0xFF103D82)
                      : const Color(0xFF48546B),
                ),
              ),
            ),
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: motion,
              curve: Curves.easeOutCubic,
              style: TextStyle(
                fontSize: selected ? 12.2 : 12,
                color: selected
                    ? const Color(0xFF101835)
                    : const Color(0xFF48546B),
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              child: Text(title),
            ),
          ],
        ),
      ),
    );
  }
}

class RoomPlayerPage extends StatelessWidget {
  const RoomPlayerPage({super.key, required this.onBack, required this.room});
  final Room room;

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
                label: Text('房间 ${room.id}'),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF172D68), Color(0xFF0B1029)],
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.play_circle_outline,
                        size: 64,
                        color: Colors.white,
                      ),
                      SizedBox(height: 16),
                      Text(
                        room.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        room.status,
                        style: TextStyle(color: Color(0xFFC9D3EA)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.page});

  final ({String title, IconData icon}) page;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            page.icon,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            '${page.title}页面占位',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ],
      ),
    );
  }
}

class LoginDialog extends StatefulWidget {
  const LoginDialog({super.key, this.loginAction, this.accountAction});

  final LoginAction? loginAction;
  final AccountAction? accountAction;

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final _formKey = GlobalKey<FormState>();
  final _serverController = TextEditingController(
    text: const String.fromEnvironment('SYNCWATCH_SERVER_URL'),
  );
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _roomController = TextEditingController();
  final _roomPasswordController = TextEditingController();
  final _emailController = TextEditingController();
  final _verificationController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _inviteController = TextEditingController();
  bool _obscurePassword = true;
  bool _rememberAccount = true;
  bool _busy = false;
  bool _sendingCode = false;
  int _codeCooldown = 0;
  _AccountMode _mode = _AccountMode.login;
  String? _error;
  String? _notice;
  final Map<String, String> _fieldErrors = {};
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _loadSavedLogin();
  }

  bool _editedLogin = false;

  Future<void> _loadSavedLogin() async {
    try {
      final saved = await AuthService.instance.loadSavedLogin();
      if (!mounted || _editedLogin || _busy || _mode != _AccountMode.login) {
        return;
      }
      setState(() {
        if (saved.server.isNotEmpty) _serverController.text = saved.server;
        _accountController.text = saved.username;
        _rememberAccount = saved.remember;
      });
    } catch (_) {
      NetworkLogController.instance.add(
        '无法读取登录偏好',
        level: NetworkLogLevel.warning,
      );
    }
  }

  @override
  void dispose() {
    _serverController.dispose();
    _accountController.dispose();
    _passwordController.dispose();
    _roomController.dispose();
    _roomPasswordController.dispose();
    _emailController.dispose();
    _verificationController.dispose();
    _confirmPasswordController.dispose();
    _inviteController.dispose();
    _cooldownTimer?.cancel();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_mode != _AccountMode.login) {
      await _submitAccountAction();
      return;
    }
    if (_busy || !_validateRequiredFields()) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });

    final action = widget.loginAction;
    final serverUrl = _serverController.text;
    final username = _accountController.text;
    final roomId = _roomController.text.trim();
    final remember = _rememberAccount;
    final result = action == null
        ? await AuthService.instance.login(
            serverUrl: serverUrl,
            username: username,
            password: _passwordController.text,
            roomId: roomId,
            roomPassword: roomId.isEmpty ? '' : _roomPasswordController.text,
            remember: remember,
          )
        : await action(
            serverUrl: serverUrl,
            username: username,
            password: _passwordController.text,
            roomId: roomId,
            roomPassword: roomId.isEmpty ? '' : _roomPasswordController.text,
          );
    if (!mounted) return;
    if (!result.success) {
      setState(() {
        _busy = false;
        _error = result.message ?? '登录失败，请稍后重试';
      });
      return;
    }
    try {
      await AuthService.instance.saveLoginPreferences(
        remember: remember,
        serverUrl: serverUrl,
        username: username,
      );
    } catch (_) {
      NetworkLogController.instance.add(
        '无法保存登录偏好',
        level: NetworkLogLevel.warning,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('登录成功，但无法保存账号设置')));
      }
    }
    if (!mounted) return;
    final joined = roomId.isNotEmpty && (result.room?.isNotEmpty ?? false);
    Navigator.of(context)
        .pop(joined ? result : const LoginResult(success: true));
  }

  Future<void> _submitAccountAction() async {
    if (_busy || !_validateAccountFields()) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final result = await _runAccountAction(
      _mode == _AccountMode.register
          ? AccountActionKind.register
          : AccountActionKind.resetPassword,
    );
    if (!mounted) return;
    if (!result.success) {
      setState(() {
        _busy = false;
        _error = result.message ?? '操作失败，请稍后重试';
      });
      return;
    }
    setState(() {
      _busy = false;
      _notice = _mode == _AccountMode.register
          ? (result.status == 'active' ? '注册成功，请使用新账号登录' : '注册申请已提交，请等待审核后登录')
          : '密码已重置，请使用新密码登录';
      _mode = _AccountMode.login;
      _passwordController.clear();
      _verificationController.clear();
      _confirmPasswordController.clear();
    });
  }

  bool _validateAccountFields() {
    final errors = <String, String>{};
    _addIdentityErrors(errors);
    if (_passwordController.text.length < 6) errors['password'] = '密码至少 6 位';
    if (_verificationController.text.trim().length != 8) {
      errors['verification'] = '请输入 8 位验证码';
    }
    if (_mode == _AccountMode.register &&
        _confirmPasswordController.text != _passwordController.text) {
      errors['confirm'] = '两次密码不一致';
    }
    setState(() {
      _fieldErrors
        ..clear()
        ..addAll(errors);
    });
    return errors.isEmpty;
  }

  Future<void> _sendCode() async {
    if (_sendingCode || _codeCooldown > 0) return;
    final errors = <String, String>{};
    _addIdentityErrors(errors);
    if (errors.isNotEmpty) {
      setState(() {
        _fieldErrors
          ..clear()
          ..addAll(errors);
      });
      return;
    }
    setState(() {
      _sendingCode = true;
      _error = null;
      _notice = null;
    });
    final result = await _runAccountAction(
      _mode == _AccountMode.register
          ? AccountActionKind.registrationCode
          : AccountActionKind.resetCode,
    );
    if (!mounted) return;
    if (result.success) {
      _startCodeCooldown();
      setState(() {
        _sendingCode = false;
        _notice = '验证码已发送，请检查邮箱，10 分钟内有效';
      });
    } else {
      setState(() {
        _sendingCode = false;
        _error = result.message ?? '验证码发送失败，请稍后重试';
      });
    }
  }

  Future<LoginResult> _runAccountAction(AccountActionKind kind) {
    final action = widget.accountAction;
    if (action != null) {
      return action(
        kind: kind,
        serverUrl: _serverController.text,
        username: _accountController.text,
        email: _emailController.text,
        password: _passwordController.text,
        verificationCode: _verificationController.text,
        inviteCode: _inviteController.text,
      );
    }
    final service = AuthService.instance;
    return switch (kind) {
      AccountActionKind.registrationCode => service.requestRegistrationCode(
        serverUrl: _serverController.text,
        username: _accountController.text,
        email: _emailController.text,
      ),
      AccountActionKind.register => service.register(
        serverUrl: _serverController.text,
        username: _accountController.text,
        email: _emailController.text,
        password: _passwordController.text,
        verificationCode: _verificationController.text,
        inviteCode: _inviteController.text,
      ),
      AccountActionKind.resetCode => service.requestPasswordReset(
        serverUrl: _serverController.text,
        username: _accountController.text,
        email: _emailController.text,
      ),
      AccountActionKind.resetPassword => service.confirmPasswordReset(
        serverUrl: _serverController.text,
        username: _accountController.text,
        email: _emailController.text,
        verificationCode: _verificationController.text,
        password: _passwordController.text,
      ),
    };
  }

  void _startCodeCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _codeCooldown = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_codeCooldown <= 1) {
        timer.cancel();
        setState(() => _codeCooldown = 0);
      } else {
        setState(() => _codeCooldown--);
      }
    });
  }

  void _addIdentityErrors(Map<String, String> errors) {
    final server = _serverController.text.trim();
    final username = _accountController.text.trim();
    final email = _emailController.text.trim();
    if (server.isEmpty) errors['server'] = '请输入服务器地址';
    if (username.isEmpty) {
      errors['account'] = '请输入用户名';
    } else if (!RegExp(r'^[A-Za-z0-9_\u4e00-\u9fff]{1,32}$')
        .hasMatch(username)) {
      errors['account'] = '用户名需为 1-32 位字母、数字、下划线或中文';
    }
    if (email.isEmpty) {
      errors['email'] = '请输入邮箱';
    } else if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      errors['email'] = '请输入有效的邮箱地址';
    }
  }

  bool _validateRequiredFields() {
    final errors = <String, String>{};
    if (_serverController.text.trim().isEmpty) {
      errors['server'] = '请输入服务器地址';
    }
    if (_accountController.text.trim().isEmpty) {
      errors['account'] = '请输入账号或邮箱';
    }
    if (_passwordController.text.isEmpty) {
      errors['password'] = '请输入密码';
    }
    setState(() {
      _fieldErrors
        ..clear()
        ..addAll(errors);
    });
    return errors.isEmpty;
  }

  void _clearFieldError(String key) {
    if (!_fieldErrors.containsKey(key)) return;
    setState(() => _fieldErrors.remove(key));
  }

  InputDecoration _fieldDecoration({
    required Color errorColor,
    required String key,
    required String label,
    required String hint,
    required Icon prefixIcon,
    Widget? suffixIcon,
  }) {
    final error = _fieldErrors[key];
    final hasError = error != null;
    final errorBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: errorColor, width: 1.5),
    );
    return InputDecoration(
      labelText: label,
      hintText: error ?? hint,
      hintStyle: hasError ? TextStyle(color: errorColor) : null,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      errorText: null,
      enabledBorder: hasError ? errorBorder : null,
      focusedBorder: hasError ? errorBorder : null,
    );
  }

  Future<void> _showAccountHelp({required bool register}) async {
    setState(() {
      _mode = register ? _AccountMode.register : _AccountMode.recover;
      _error = null;
      _notice = null;
      _fieldErrors.clear();
      _passwordController.clear();
      _verificationController.clear();
      _confirmPasswordController.clear();
      _inviteController.clear();
    });
  }

  void _backToLogin() {
    setState(() {
      _mode = _AccountMode.login;
      _error = null;
      _notice = null;
      _fieldErrors.clear();
      _passwordController.clear();
      _verificationController.clear();
      _confirmPasswordController.clear();
      _inviteController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return PopScope<LoginResult>(
      canPop: !_busy,
      child: _buildDialog(colors, textTheme),
    );
  }

  Widget _buildDialog(ColorScheme colors, TextTheme textTheme) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _mode == _AccountMode.login
                                  ? '登录星辰'
                                  : _mode == _AccountMode.register
                                  ? '注册星辰账号'
                                  : '找回密码',
                              style: textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _mode == _AccountMode.login
                                  ? '登录后进入观影房间'
                                  : '在当前窗口完成账号操作',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: _busy ? null : () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    key: const ValueKey('server-field'),
                    controller: _serverController,
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.url,
                    autofillHints: const [AutofillHints.url],
                    onChanged: (_) {
                      _editedLogin = true;
                      _clearFieldError('server');
                    },
                    decoration: _fieldDecoration(
                      errorColor: colors.error,
                      key: 'server',
                      label: '服务器地址',
                      hint: '例如 https://watch.example.com',
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_mode == _AccountMode.login) ...[
                    TextFormField(
                      key: const ValueKey('account-field'),
                      controller: _accountController,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      onChanged: (_) {
                        _editedLogin = true;
                        _clearFieldError('account');
                      },
                      decoration: _fieldDecoration(
                        errorColor: colors.error,
                        key: 'account',
                        label: '账号或邮箱',
                        hint: '输入账号或邮箱',
                        prefixIcon: const Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('password-field'),
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.password],
                      onChanged: (_) => _clearFieldError('password'),
                      decoration: _fieldDecoration(
                        errorColor: colors.error,
                        key: 'password',
                        label: '密码',
                        hint: '输入密码',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('room-field'),
                      controller: _roomController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '房间号（可选）',
                        hintText: '登录后进入指定房间',
                        prefixIcon: Icon(Icons.meeting_room_outlined),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('room-password-field'),
                      controller: _roomPasswordController,
                      obscureText: true,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: '房间密码（可选）',
                        hintText: '私密房间需要填写',
                        prefixIcon: Icon(Icons.key_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: _rememberAccount,
                      onChanged: _busy
                          ? null
                          : (value) {
                              _editedLogin = true;
                              setState(() => _rememberAccount = value ?? false);
                            },
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Wrap(
                        spacing: 8,
                        children: [
                          Text('记住账号'),
                          Text(
                            '下次自动登录',
                            style: TextStyle(color: Color(0xFF53627A)),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    TextFormField(
                      key: const ValueKey('account-action-username-field'),
                      controller: _accountController,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => _clearFieldError('account'),
                      decoration: _fieldDecoration(
                        errorColor: colors.error,
                        key: 'account',
                        label: '用户名',
                        hint: '输入用户名',
                        prefixIcon: const Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('email-field'),
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => _clearFieldError('email'),
                      decoration: _fieldDecoration(
                        errorColor: colors.error,
                        key: 'email',
                        label: '邮箱',
                        hint: '用于接收验证码',
                        prefixIcon: const Icon(Icons.mail_outline),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('account-action-password-field'),
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => _clearFieldError('password'),
                      decoration: _fieldDecoration(
                        errorColor: colors.error,
                        key: 'password',
                        label: '新密码',
                        hint: '至少 6 位',
                        prefixIcon: const Icon(Icons.lock_outline),
                      ),
                    ),
                    if (_mode == _AccountMode.register) ...[
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const ValueKey('confirm-password-field'),
                        controller: _confirmPasswordController,
                        obscureText: true,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => _clearFieldError('confirm'),
                        decoration: _fieldDecoration(
                          errorColor: colors.error,
                          key: 'confirm',
                          label: '确认密码',
                          hint: '再次输入密码',
                          prefixIcon: const Icon(Icons.lock_reset_outlined),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const ValueKey('invite-code-field'),
                        controller: _inviteController,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '注册邀请码（可选）',
                          hintText: '有邀请码时可直接激活账号',
                          prefixIcon: Icon(Icons.confirmation_number_outlined),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('verification-field'),
                            controller: _verificationController,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.done,
                            onChanged: (_) => _clearFieldError('verification'),
                            decoration: _fieldDecoration(
                              errorColor: colors.error,
                              key: 'verification',
                              label: '邮箱验证码',
                              hint: '8 位验证码',
                              prefixIcon: const Icon(Icons.pin_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _sendingCode || _codeCooldown > 0
                              ? null
                              : _sendCode,
                          child: _sendingCode
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  _codeCooldown > 0
                                      ? '重新发送（${_codeCooldown}s）'
                                      : '发送验证码',
                                ),
                        ),
                      ],
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(color: colors.error, fontSize: 13),
                    ),
                  ],
                  if (_notice != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _notice!,
                      style: TextStyle(
                        color: Colors.green.shade700,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _mode == _AccountMode.login
                                  ? '登录'
                                  : _mode == _AccountMode.register
                                  ? '提交注册'
                                  : '重置密码',
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _AccountMode.login)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _showAccountHelp(register: false),
                          child: const Text('找回密码'),
                        ),
                        Text(' · ', style: TextStyle(color: colors.outline)),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _showAccountHelp(register: true),
                          child: const Text('注册账号'),
                        ),
                      ],
                    )
                  else
                    TextButton.icon(
                      onPressed: _busy ? null : _backToLogin,
                      icon: const Icon(Icons.arrow_back, size: 18),
                      label: const Text('返回登录'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

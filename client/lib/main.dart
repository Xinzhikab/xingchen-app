import 'kazumi/navigation.dart' as kazumi;
import 'party_source.dart';
import 'party_covers.dart';
import 'bilibili/bili_auth.dart';
import 'douyin/douyin_auth.dart';
import 'providers.dart' show openPartyPicker;
import 'remote_diagnostics.dart';
import 'local_metadata.dart';
import 'artwork.dart';
import 'artwork_cache.dart';
import 'library_entry.dart';
import 'library_prewarmer.dart';
import 'playback.dart';
import 'playback_codec_hints.dart';
import 'watch_history.dart';
import 'watch_history_page.dart';
import 'watch_album.dart';
import 'watch_album_page.dart';
import 'profile_page.dart';
import 'profile/avatar_cache.dart';
import 'kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'room_sheets.dart';
import 'theme_pack/theme_pack_controller.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_scope.dart';
import 'theme_pack/theme_pack_widgets.dart';
import 'ui/motion.dart';
import 'ui/liquid_glass/controls.dart';
import 'ui/liquid_glass/dock.dart';
import 'ui/liquid_glass/shaders.dart';
import 'ui/liquid_glass/surfaces.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        FilteringTextInputFormatter,
        LengthLimitingTextInputFormatter,
        MethodChannel;
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';

import 'app_update.dart';
import 'app_update_dialog.dart';
import 'auth_service.dart';
import 'room.dart';
import 'room_notifications.dart';
import 'sensitive_clipboard.dart';
import 'decorations/decoration_controller.dart';
import 'decorations/decoration_service.dart';
import 'decorations/decoration_store.dart';
import 'drive_cache.dart';
import 'sources.dart';
import 'room_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(AvatarCache.prepare());
  unawaited(RemoteDiagnostics.loadEnvironment());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(GlassShader.preload());
  });
  await DriveCache.prepare();
  await LibraryMetadataCache.prepare();
  await ArtworkCache.prepare();
  await LocalMetadata.loadPreference();
  await AuthService.instance.restoreDanmakuSettings();
  await PlaybackCodecHints.shared.prepare();
  await AuthService.instance.restoreThemeMode();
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

SnackBarThemeData _snackBarTheme(Color color) => SnackBarThemeData(
  behavior: SnackBarBehavior.floating,
  insetPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
  backgroundColor: color,
  elevation: 0,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(18),
    side: const BorderSide(color: Color(0x24FFFFFF)),
  ),
  contentTextStyle: const TextStyle(color: Color(0xFFF3F6FF), fontSize: 14),
  actionTextColor: const Color(0xFF8DBBFF),
);

const _dialogTheme = DialogThemeData(
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(24)),
  ),
);
const _sheetTheme = BottomSheetThemeData(
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  clipBehavior: Clip.antiAlias,
);

class SwApp extends StatefulWidget {
  const SwApp({
    super.key,
    this.loginAction,
    this.accountAction,
    this.themePackController,
  });

  final LoginAction? loginAction;
  final AccountAction? accountAction;
  final ThemePackController? themePackController;

  @override
  State<SwApp> createState() => _SwAppState();
}

class _SwAppState extends State<SwApp> {
  late ThemePackController _controller;
  bool? _startupSplash;

  void _initialize() {
    _controller = widget.themePackController ?? ThemePackController();
    unawaited(_controller.initialize());
  }

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void didUpdateWidget(SwApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.themePackController != oldWidget.themePackController) {
      if (oldWidget.themePackController == null) _controller.dispose();
      _initialize();
    }
  }

  @override
  void dispose() {
    if (widget.themePackController == null) _controller.dispose();
    super.dispose();
  }

  static const primary = Color(0xFF356AE6);
  static ThemeData _baseTheme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
    );
    final dark = brightness == Brightness.dark;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: colors.outlineVariant),
    );
    const buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(14)),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: dark ? null : const Color(0xFFF7F8FC),
      snackBarTheme: _snackBarTheme(
        dark ? const Color(0xEB182238) : const Color(0xEB1C2742),
      ),
      dialogTheme: _dialogTheme,
      bottomSheetTheme: _sheetTheme,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: XingchenPageTransitionsBuilder(),
          TargetPlatform.iOS: XingchenPageTransitionsBuilder(),
          TargetPlatform.linux: XingchenPageTransitionsBuilder(),
          TargetPlatform.macOS: XingchenPageTransitionsBuilder(),
          TargetPlatform.windows: XingchenPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? colors.surfaceContainerLow : Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: border,
        enabledBorder: border,
        disabledBorder: border.copyWith(
          borderSide: BorderSide(
            color: colors.outlineVariant.withValues(alpha: .5),
          ),
        ),
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 1.5),
        ),
        errorBorder: border.copyWith(
          borderSide: BorderSide(color: colors.error),
        ),
        focusedErrorBorder: border.copyWith(
          borderSide: BorderSide(color: colors.error, width: 1.5),
        ),
      ),
      cardTheme: const CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
      ),
      chipTheme: ChipThemeData(
        side: BorderSide(color: colors.outlineVariant),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        height: 68,
        labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
      ),
    );
  }

  static final _light = _baseTheme(Brightness.light);
  static final _dark = _baseTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) => ThemePackScope(
    controller: _controller,
    child: AccountDecorationScope(
      auth: AuthService.instance,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: AuthService.instance.themeMode,
        child: MainPage(
          loginAction: widget.loginAction,
          accountAction: widget.accountAction,
        ),
        builder: (context, mode, home) {
          final controller = ThemePackScope.maybeOf(context)!;
          return MaterialApp(
            scaffoldMessengerKey: kazumi.rootScaffoldMessengerKey,
            navigatorKey: kazumi.rootNavigatorKey,
            navigatorObservers: [kazumi.rootRouteObserver],
            title: '星辰',
            debugShowCheckedModeBanner: false,
            theme: controller
                .resolve(Brightness.light)
                .applyToThemeData(_light),
            darkTheme: controller
                .resolve(Brightness.dark)
                .applyToThemeData(_dark),
            themeMode: controller.themeModeOverride ?? mode,
            builder: (context, child) {
              final file = ThemePackScope.resolve(context)
                  .asset(ThemeAssetSlot.splashBg);
              if (kazumi.rootNavigatorKey.currentState?.canPop() == true) {
                // Late theme restoration must never cover an opened page or popup.
                _startupSplash = false;
              }
              if (controller.ready) _startupSplash ??= file != null;
              if (_startupSplash == true && file == null) {
                _startupSplash = false;
              }
              // Keep the Navigator in the same slot while restoration adds the overlay.
              return Stack(
                fit: StackFit.passthrough,
                children: [
                  child!,
                  if (_startupSplash == true)
                    Positioned.fill(
                      child: ThemePackSplashOverlay(
                        onDismissed: () =>
                            setState(() => _startupSplash = false),
                        child: const SizedBox.shrink(),
                      ),
                    ),
                ],
              );
            },
            home: home,
          );
        },
      ),
    ),
  );
}

/// Bind above the Navigator so sheets, settings and playback share one wallet.
class AccountDecorationScope extends StatefulWidget {
  const AccountDecorationScope({
    super.key,
    required this.auth,
    required this.child,
    this.store,
  });
  final AuthService auth;
  final Widget child;
  final DecorationStore? store;

  @override
  State<AccountDecorationScope> createState() => _AccountDecorationScopeState();
}

class _AccountDecorationScopeState extends State<AccountDecorationScope> {
  late Listenable _signals;
  DecorationController _controller = DecorationController();
  String? _account;
  bool _recovering = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    final auth = widget.auth;
    _signals = Listenable.merge([auth.signedIn, auth.recovering, auth.room])
      ..addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(AccountDecorationScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.auth != oldWidget.auth) {
      _signals.removeListener(_sync);
      _listen();
    }
  }

  void _sync() {
    final auth = widget.auth;
    final account = auth.signedIn.value ? auth.accountScope : null;
    final resumed = _recovering && !auth.recovering.value;
    _recovering = auth.recovering.value;
    if (account == _account && !resumed) return;
    final old = _controller;
    if (_account != null && account != _account) unawaited(old.reset());
    old.service?.dispose();
    old.dispose();
    _account = account;
    final next = account == null
        ? DecorationController()
        : DecorationController(
            storageScope: ':$account',
            store: widget.store,
            service: DecorationService(
              baseUrlProvider: () =>
                  _active(account) ? widget.auth.adminPage?.origin : null,
              authHeadersProvider: () {
                final token = widget.auth.sessionToken;
                if (!_active(account) || token == null || token.isEmpty) {
                  throw const DecorationException(
                    DecorationException.unauthorized,
                  );
                }
                return {'Authorization': 'Bearer $token'};
              },
            ),
          );
    setState(() => _controller = next);
    if (account != null && !_recovering) unawaited(next.refresh());
  }

  bool _active(String account) =>
      mounted &&
      widget.auth.signedIn.value &&
      !widget.auth.recovering.value &&
      widget.auth.accountScope == account;

  @override
  void dispose() {
    _signals.removeListener(_sync);
    _controller.service?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      DecorationScope(controller: _controller, child: widget.child);
}

class MainPage extends StatefulWidget {
  const MainPage({
    super.key,
    this.loginAction,
    this.accountAction,
    this.auth,
    this.prewarmer,
    this.avatars,
  });

  final LoginAction? loginAction;
  final AccountAction? accountAction;
  final AuthService? auth;
  final LibraryPrewarmer? prewarmer;
  final AvatarCache? avatars;

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> with WidgetsBindingObserver {
  late final _prewarmer =
      widget.prewarmer ?? LibraryPrewarmer(LibraryMetadataCache());
  LibraryMetadataCache get libraryCache => _prewarmer.catalog;
  bool _background = false;
  Object? _membership;
  (Object?, Object?)? _members;
  final preview = sourcePreviewBuild ? PreviewRooms() : null;
  String? activity;
  int index = 0;
  int _previousIndex = 0;
  bool _authenticated = false;
  late final auth = widget.auth ?? AuthService.instance;
  late final RoomNotificationCenter notifications;
  Room? _room;
  @override
  void initState() {
    super.initState();
    notifications = widget.auth == null
        ? RoomNotificationCenter.instance
        : RoomNotificationCenter(auth: auth);
    WidgetsBinding.instance.addObserver(this);
    _background =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused;
    _prewarmer.paused = _background;
    LocalMetadata.shared.cleared.addListener(_clearLibrary);
    auth.room.addListener(_syncRoom);
    auth.signedIn.addListener(_syncLogin);
    if (widget.loginAction == null) {
      _authenticated = auth.signedIn.value;
      _room = auth.room.value;
      _reportTab();
      _syncCaches();
      unawaited(auth.restore());
      if (AppUpdate.supported) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_checkForUpdateOnStartup());
        });
      }
    }
  }

  Future<void> _checkForUpdateOnStartup() async {
    final updates = AppUpdate.instance;
    try {
      await updates.platform.cleanup();
    } on Exception {
      // Cache cleanup is best effort and must not prevent a version check.
    }
    if (!mounted) return;
    try {
      final result = await updates.checkAutomatically();
      if (result == null ||
          !mounted ||
          _inRoom ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await showAppUpdateDialog(context, result: result);
    } on Exception {
      // Startup checks are quiet. Manual checks show an actionable error.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _prewarmer.paused = _background || _inRoom;
    notifications.onLifecycle(state);
    if (state == AppLifecycleState.resumed) {
      auth.retryNow();
      ArtworkCache.shared.retryNow();
    }
  }

  void _clearLibrary() {
    _prewarmer.cancel();
    libraryCache.clear();
  }

  void _syncCaches() {
    final room = auth.signedIn.value ? auth.room.value : null;
    final scope = room == null ? null : auth.cacheScope(room);
    final origin = auth.adminPage;
    final membership = room == null
        ? null
        : (auth.accountScope, origin, scope, room.id, room.data['generation']);
    if (_membership != membership) {
      _clearLibrary();
      _membership = membership;
      _members = null;
    }
    if (room == null) return;
    bool current() =>
        mounted &&
        _membership == membership &&
        auth.signedIn.value &&
        auth.cacheScope(room) == scope &&
        auth.adminPage == origin;
    _prewarmer.sync(room, scope, current: current);
    final members = (
      room.data['users'] ?? room.data['members'],
      room.data['offlineMembers'],
    );
    if (origin == null || members == _members) return;
    _members = members;
    unawaited(
      (widget.avatars ?? AvatarCache.shared).syncMembers(
        origin,
        room.members,
        offlineMembers: room.offlineMembers,
        current: () => current() && _members == members,
      ),
    );
  }

  void _syncRoom() {
    final next = auth.room.value;
    final previous = _membership;
    _syncCaches();
    if (previous == _membership &&
        identical(_room?.data['files'], next?.data['files']) &&
        _roomSignature(_room) == _roomSignature(next)) {
      return;
    }
    setState(() {
      _room = next;
      if (_room == null) {
        if (_inRoom) _reportTab();
        _inRoom = false;
      }
    });
  }

  String _roomSignature(Room? value) {
    if (value == null) return '';
    return jsonEncode([
      value.id,
      value.name,
      value.data['ownerUsername'],
      value.data['capabilities']?['libraryActivity'],
      value.data['generation'],
      value.playback,
      value.data['activeVote'],
      value.files.map((file) => file['id']).toList(),
      value.members
          .map(
            (member) => [
              member['username'],
              member['avatarUrl'],
              value.memberRole(member),
            ],
          )
          .toList(),
    ]);
  }

  void _syncLogin() {
    _syncCaches();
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
        _setTab(0);
      });
    }
  }

  @override
  void dispose() {
    setAppUpdatePlaybackActive(this, false);
    WidgetsBinding.instance.removeObserver(this);
    _prewarmer.cancel();
    LocalMetadata.shared.cleared.removeListener(_clearLibrary);
    if (widget.auth != null) notifications.dispose();
    auth.room.removeListener(_syncRoom);
    auth.signedIn.removeListener(_syncLogin);
    super.dispose();
  }

  void _reportTab() => auth.reportMemberActivity(
    const [
      MemberActivity.home,
      MemberActivity.library,
      MemberActivity.source,
      MemberActivity.mine,
    ][index],
  );

  void _back() {
    _reportTab();
    auth.reportPlayer(false);
    setState(() => _inRoom = false);
  }

  bool _roomPlayerActive = false;
  bool get _inRoom => _roomPlayerActive;
  set _inRoom(bool active) {
    if (_roomPlayerActive == active) return;
    setAppUpdatePlaybackActive(this, active);
    _roomPlayerActive = active;
    _prewarmer.paused = active || _background;
  }

  static const pages = <({String title, IconData icon})>[
    (title: '房间', icon: Icons.meeting_room_outlined),
    (title: '片库', icon: Icons.video_library_outlined),
    (title: '片源', icon: Icons.link_outlined),
    (title: '我的', icon: Icons.person_outline),
  ];

  void _setTab(int value) {
    _previousIndex = index;
    index = value;
    _reportTab();
  }

  Future<void> _selectTab(int value) async {
    if (_inRoom) auth.reportPlayer(false);
    if (value == 3 && !_authenticated) {
      await _openLogin(targetIndex: value);
      return;
    }
    setState(() {
      activity = null;
      _setTab(value);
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
      final cancel = await showGlassDialog<bool>(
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
    final joinedRoom = await showGlassDialog<LoginResult>(
      context: context,
      barrierDismissible: true,
      hasGlassSurface: true,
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
      _setTab(targetIndex);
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
    auth.reportMemberActivity(MemberActivity.watching);
    auth.reportPlayer(true);
    setState(() {
      index = 0;
      _inRoom = true;
    });
  }

  Future<void> _joinRoom() async {
    if (!_authenticated) {
      await _openLogin(targetIndex: 0);
      return;
    }
    await showGlassDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const RoomDialog(),
    );
  }

  Widget _tabPage(BuildContext context) {
    return index == 0
        ? RoomHomePage(
            previewLive: preview?.current.live ?? false,
            watchAuth: auth,
            notifications: notifications,
            room: _room,
            isAuthenticated: _authenticated,
            onJoinRoom: _joinRoom,
            onCardTap: _openRoom,
            onLogin: () => _openLogin(targetIndex: 0),
          )
        : index == 1 || index == 2
        ? SourceTab(
            libraryCache: libraryCache,
            service: auth,
            activity: activity,
            library: index == 1,
            preview: preview,
            room: _room,
            openLibrary: () => _selectTab(1),
            openSources: () => _selectTab(2),
            openPlayer: _openRoom,
            openRoom: () => _selectTab(0),
          )
        : index == 3 && _authenticated
        ? _WatchCount(
            auth: auth,
            store: WatchHistoryStore.instance,
            count: (account) async =>
                (await WatchHistoryStore.instance.entries(account)).length,
            builder: (_, historyCount) => _WatchCount(
              auth: auth,
              store: WatchAlbumStore.instance,
              count: WatchAlbumStore.instance.count,
              builder: (_, albumCount) => ProfilePage(
                auth: auth,
                room: _room,
                join: _joinRoom,
                openRoom: _openRoom,
                openHistory: () =>
                    _WatchNavigation(auth).openHistory(context, _openRoom),
                openAlbum: () => _WatchNavigation(auth).openAlbum(context),
                historyCount: historyCount,
                albumCount: albumCount,
                activity: (filter) => setState(() {
                  _setTab(1);
                  activity = filter;
                }),
              ),
            ),
          )
        : _PlaceholderPage(page: pages[index]);
  }

  Widget _tabBody(BuildContext context) {
    final child = KeyedSubtree(
      key: ValueKey((index, _authenticated)),
      child: _tabPage(context),
    );
    if (MediaQuery.disableAnimationsOf(context)) return child;

    final direction = (index - _previousIndex).sign.toDouble();
    return AnimatedSwitcher(
      duration: XingchenMotion.duration(
        context,
        const Duration(milliseconds: 200),
      ),
      switchInCurve: XingchenMotion.fluidCurve,
      switchOutCurve: XingchenMotion.exitCurve,
      transitionBuilder: (page, animation) => _TabTransition(
        animation: animation,
        direction: direction,
        child: page,
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.expand,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Scaffold(
            extendBody: true,
            // Lists consume keyboard insets as scrollable space; keep the wallpaper
            // and floating dock anchored to the window throughout IME animation.
            resizeToAvoidBottomInset: false,
            backgroundColor: Theme.of(context).colorScheme.surface,
            // Never retain a native video surface in an outgoing tab.
            body: _inRoom
                ? RoomPlayerPage(room: _room!, onBack: _back)
                : _tabBody(context),
            bottomNavigationBar: _inRoom
                ? null
                : _FloatingNavigationBar(
                    selectedIndex: index,
                    onDestinationSelected: _selectTab,
                    pages: pages,
                  ),
          ),
        ),
      ],
    );
  }
}

class _TabTransition extends StatefulWidget {
  const _TabTransition({
    required this.animation,
    required this.direction,
    required this.child,
  });

  final Animation<double> animation;
  final double direction;
  final Widget child;

  @override
  State<_TabTransition> createState() => _TabTransitionState();
}

class _TabTransitionState extends State<_TabTransition> {
  late Animation<Offset> _position = Tween(
    begin: Offset(.035 * widget.direction, 0),
    end: Offset.zero,
  ).animate(widget.animation);
  late Animation<double> _opacity = widget.animation.drive(
    CurveTween(curve: const Interval(0, .45)),
  );
  bool _exiting = false;

  @override
  void didUpdateWidget(_TabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final animation = widget.animation;
    if (_exiting || animation.status != AnimationStatus.reverse) return;
    _exiting = true;
    _opacity = Tween(
      begin: 0.0,
      end: _opacity.value,
    ).animate(animation.drive(CurveTween(curve: Interval(0, animation.value))));
    // On rapid taps, start the exit at the current offset and keep its
    // direction even if another tab is selected before the fade finishes.
    _position = Tween(
      begin: Offset(-.02 * widget.direction, 0),
      end: _position.value,
    ).animate(animation.drive(CurveTween(curve: Interval(0, animation.value))));
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: _exiting,
    child: ExcludeSemantics(
      excluding: _exiting,
      child: FadeTransition(
        opacity: _opacity,
        child: SlideTransition(
          position: _position,
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    ),
  );
}

class _WatchNavigation {
  const _WatchNavigation(this.auth);

  final AuthService auth;

  static String? accountFor(AuthService auth) =>
      auth.signedIn.value ? auth.accountScope : null;

  static Listenable accountChanges(AuthService auth) =>
      Listenable.merge([auth.signedIn, auth.room, auth.recovering]);

  void _push(
    BuildContext context,
    Widget Function(BuildContext, String?, Listenable, bool Function()) page,
  ) {
    final account = accountFor(auth);
    final changes = accountChanges(auth);
    // Once the account changes, an old route must stay invalid even if the
    // same account signs in again before the user closes it.
    var ended = false;
    bool current() => !ended && accountFor(auth) == account;
    void checkAccount() {
      if (!current()) ended = true;
    }

    final navigator = Navigator.of(context);
    changes.addListener(checkAccount);
    unawaited(
      navigator
          .push<void>(
            MaterialPageRoute(
              builder: (pageContext) =>
                  page(pageContext, account, changes, current),
            ),
          )
          .whenComplete(() {
            ended = true;
            changes.removeListener(checkAccount);
          }),
    );
  }

  Map? _historyFile(WatchHistoryEntry entry) {
    final room = auth.room.value;
    if (room == null ||
        auth.cacheScope(room) != entry.media.cacheScope ||
        auth.recovering.value ||
        !auth.canControl(room)) {
      return null;
    }
    return room.files
        .where(
          (file) =>
              file['directory'] != true &&
              file['unavailable'] != true &&
              file['isLive'] != true &&
              entry.media.matchesFile(file),
        )
        .firstOrNull;
  }

  void openHistory(BuildContext context, VoidCallback openPlayer) {
    _push(
      context,
      (pageContext, account, changes, current) => WatchHistoryPage(
        accountScope: account,
        accountChanges: changes,
        isAccountCurrent: current,
        canResume: (entry) => current() && _historyFile(entry) != null,
        onResume: (entry) async {
          final room = auth.room.value;
          final file = _historyFile(entry);
          if (room == null || file == null || !current()) {
            throw StateError('影片已不可用');
          }
          await playFile(
            room,
            file,
            service: auth,
            resumeAt: entry.completed ? 0 : entry.positionMs / 1000,
          );
          if (!pageContext.mounted ||
              !context.mounted ||
              !current() ||
              auth.cacheScope(room) != entry.media.cacheScope ||
              auth.room.value?.playback['fileId'] != file['id']) {
            return;
          }
          if (ModalRoute.of(pageContext)?.isCurrent != true) return;
          Navigator.of(pageContext).pop();
          openPlayer();
        },
      ),
    );
  }

  void openAlbum(BuildContext context) {
    _push(
      context,
      (_, account, changes, current) => WatchAlbumPage(
        accountScope: account,
        accountChanges: changes,
        isAccountCurrent: current,
      ),
    );
  }
}

class RoomHomePage extends StatelessWidget {
  final bool previewLive;
  const RoomHomePage({
    this.previewLive = false,
    this.watchAuth,
    this.notifications,
    super.key,
    required this.room,
    required this.isAuthenticated,
    required this.onJoinRoom,
    required this.onCardTap,
    required this.onLogin,
  });

  final RoomNotificationCenter? notifications;
  RoomNotificationCenter get _notifications =>
      notifications ?? RoomNotificationCenter.instance;
  final AuthService? watchAuth;
  AuthService get _watchAuth => watchAuth ?? AuthService.instance;
  final Room? room;
  bool get hasRoom => room != null;
  final bool isAuthenticated;
  final VoidCallback onJoinRoom;
  final VoidCallback onCardTap;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return ThemePackBackground(
      slot: ThemeAssetSlot.homeBg,
      child: _content(context),
    );
  }

  Widget _content(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _RoomToolbar(
            notifications: _notifications,
            isAuthenticated: isAuthenticated,
            room: room,
            onRoomTap: hasRoom ? () => _showRoomPicker(context) : onJoinRoom,
            onHistoryTap: () =>
                _WatchNavigation(_watchAuth).openHistory(context, onCardTap),
            onBellTap: isAuthenticated
                ? () => _showNotifications(context)
                : onLogin,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, viewport) {
                // With extendBody, Scaffold exposes the dock height as bottom
                // padding. Keep it at the end of the scrollable content.
                final bottom = MediaQuery.paddingOf(context).bottom + 12;
                final available = viewport.maxHeight - bottom - 4;
                final heroHeight = (available * .42).clamp(180.0, 300.0);
                final actionsHeight = (available - heroHeight - 12).clamp(
                  224.0,
                  double.infinity,
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottom),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: heroHeight,
                            child: _NowPlayingCard(
                              auth: _watchAuth,
                              isAuthenticated: isAuthenticated,
                              room: room,
                              onTap: onCardTap,
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: actionsHeight,
                            child: _QuickActionGrid(
                              previewLive: previewLive,
                              watchAuth: _watchAuth,
                              room: room,
                              onPlay: onCardTap,
                              onJoin: onJoinRoom,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _manageDeletion(BuildContext context, String id) async {
    final service = AuthService.instance;
    final page = service.adminPage;
    final destination = page == null ? "请先通过 HTTPS 登录服务器。" : "管理页：$page";
    final proceed = await showGlassConfirmation(
      context,
      title: '删除房间',
      message:
          '当前房号 $id\n\n仅管理员可删除。请在管理页核对房号后确认。删除后房号无法复用，房内成员将离开该房间。\n\n$destination',
      confirm: page == null ? null : '前往管理页',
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

  Future<void> _shareRoom(
    BuildContext context,
    Room target,
    String? scope,
  ) async {
    final auth = _watchAuth;
    bool current() =>
        scope != null &&
        auth.accountScope == scope &&
        auth.signedIn.value &&
        auth.room.value?.id == target.id &&
        auth.room.value?.data['generation'] == target.data['generation'] &&
        auth.canControl(auth.room.value!);
    if (!current()) return;
    var message = '房间邀请口令已复制（7 天内一次有效）';
    try {
      final code = await auth.createRoomShareCode(target);
      if (!context.mounted || !current()) return;
      await copySensitiveText(code);
    } on SourceFailure catch (error) {
      message = switch (error.code) {
        'FORBIDDEN' || 'NOT_OWNER' || 'PERMISSION_DENIED' => '仅房主可生成邀请口令',
        'RATE_LIMITED' || 'LIMIT_REACHED' => '生成过于频繁，请稍后再试',
        'NOT_CONNECTED' || 'STALE_REQUEST' => '房间连接已变化，请重新连接',
        _ => '生成邀请口令失败，请稍后重试',
      };
    } on TimeoutException {
      message = '房间响应超时，请重试';
    } catch (_) {
      message = '无法复制邀请口令，请稍后重试';
    }
    if (!context.mounted || !current()) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _renameRoom(
    BuildContext context,
    Room target,
    String? scope,
  ) async {
    final auth = _watchAuth;
    bool current() {
      final room = auth.room.value;
      return room != null &&
          room.id != 'LOBBY' &&
          room.id == target.id &&
          room.data['generation'] == target.data['generation'] &&
          scope != null &&
          auth.accountScope == scope &&
          auth.signedIn.value &&
          auth.canControl(room);
    }

    if (!current()) return;
    final form = GlobalKey<FormState>();
    var name = auth.room.value?.name ?? '';
    final trimmed = await showGlassDialog<String>(
      context: context,
      builder: (dialog) {
        void save() {
          if (form.currentState!.validate() &&
              ModalRoute.of(dialog)?.isCurrent == true) {
            Navigator.pop(dialog, name.trim());
          }
        }

        return AlertDialog(
          title: const Text('修改房间名称'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: '房间名称',
                hintText: '输入 1–40 字的新房名',
              ),
              onChanged: (value) => name = value,
              validator: (value) {
                final length = (value ?? '').trim().characters.length;
                return length == 0 || length > 40 ? '请输入 1–40 字的房间名称' : null;
              },
              onFieldSubmitted: (_) => save(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: save, child: const Text('保存')),
          ],
        );
      },
    );
    if (!context.mounted || trimmed == null || !current()) return;
    var message = '房间名称已更新';
    try {
      await auth.playerRequest(target, 'room-rename', {'name': trimmed});
    } on SourceFailure catch (error) {
      message = switch (error.code) {
        'NOT_OWNER' || 'FORBIDDEN' => '仅房主可修改房间名称',
        'NOT_CONNECTED' || 'STALE_REQUEST' => '房间连接已变化，请重新连接',
        _ => '修改房间名称失败，请稍后重试',
      };
    } catch (_) {
      message = '修改房间名称失败，请稍后重试';
    }
    if (!context.mounted || !current()) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showRoomPicker(BuildContext context) {
    final parent = context;
    final messenger = ScaffoldMessenger.of(context);
    final target = room!;
    final id = target.id;
    final scope = _watchAuth.accountScope;
    showGlassSheet<void>(
      context: context,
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
              if (id != 'LOBBY' && _watchAuth.canControl(target))
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('修改房间名称'),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_renameRoom(parent, target, scope));
                  },
                ),
              if (_watchAuth.canControl(target))
                ListTile(
                  leading: const Icon(Icons.key_rounded),
                  title: const Text('生成邀请口令'),
                  subtitle: const Text('一次性有效 · 7 天内免输房号密码'),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_shareRoom(parent, target, scope));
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
              if (!_watchAuth.ownsRoom)
                ListTile(
                  leading: const Icon(Icons.add_home_outlined),
                  title: const Text('创建房间'),
                  onTap: () {
                    Navigator.pop(context);
                    showGlassDialog<void>(
                      context: parent,
                      barrierDismissible: false,
                      builder: (_) => const RoomDialog(startCreating: true),
                    );
                  },
                ),
              ListTile(
                textColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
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
                onTap: () async {
                  Navigator.pop(context);
                  final auth = AuthService.instance;
                  final scope = auth.accountScope;
                  final confirmed = await showGlassConfirmation(
                    parent,
                    title: '退出登录并离开房间？',
                    message: '将离开房间 $id，下次进入需要重新登录。',
                    confirm: '退出登录',
                    destructive: true,
                  );
                  if (confirmed == true &&
                      parent.mounted &&
                      auth.accountScope == scope &&
                      auth.room.value?.id == id) {
                    await auth.logout();
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showNotifications(BuildContext context) async {
    final center = _notifications;
    unawaited(center.refreshPermission());
    final selected = await showAdaptiveBottomSheet<RoomNotification>(
      context: context,
      builder: (_) => RoomNotificationsSheet(center),
    );
    if (context.mounted &&
        selected != null &&
        center.items.contains(selected)) {
      center.markAllRead();
      onCardTap();
    }
  }
}

class _RoomToolbar extends StatelessWidget {
  final RoomNotificationCenter notifications;
  const _RoomToolbar({
    required this.notifications,
    required this.isAuthenticated,
    required this.room,
    required this.onRoomTap,
    required this.onHistoryTap,
    required this.onBellTap,
  });

  final bool isAuthenticated;
  final Room? room;
  bool get hasRoom => room != null;
  final VoidCallback onRoomTap;
  final VoidCallback onHistoryTap;
  final VoidCallback onBellTap;

  @override
  Widget build(BuildContext context) {
    final colors = ThemePackScope.resolve(context).colors;
    final indicator = colors['homeTabIndicator'];
    final inactive = colors['homeTabInactive'];
    // The room selector is the active destination on the single-row header.
    final actions = Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                TextButton.icon(
                  onPressed: onRoomTap,
                  style: TextButton.styleFrom(
                    foregroundColor:
                        colors['homeTabActive'] ??
                        Theme.of(context).colorScheme.onSurface,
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
                    hasRoom ? room!.name ?? '房间 ${room!.id}' : '加入房间',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (indicator != null)
                  Positioned(
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        width: 24,
                        height: 3,
                        decoration: BoxDecoration(
                          color: indicator,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          color: inactive,
          tooltip: '观影历史',
          onPressed: onHistoryTap,
          icon: const Icon(Icons.history_rounded, size: 26),
        ),
        IconButton(
          color: inactive,
          tooltip: isAuthenticated ? '通知' : '登录查看通知',
          onPressed: onBellTap,
          icon: ListenableBuilder(
            listenable: notifications,
            child: const Icon(Icons.notifications_none_rounded, size: 26),
            builder: (_, bell) =>
                isAuthenticated && notifications.unreadCount > 0
                ? Badge.count(
                    count: notifications.unreadCount,
                    backgroundColor: const Color(0xFFFF4245),
                    child: bell,
                  )
                : bell!,
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: actions,
    );
  }
}

class _HomeArtwork extends StatefulWidget {
  const _HomeArtwork({super.key, required this.room, required this.file});
  final Room room;
  final Map file;
  @override
  State<_HomeArtwork> createState() => _HomeArtworkState();
}

class _HomeArtworkState extends State<_HomeArtwork> {
  Map info = const {};
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final work = widget.file['work'];
    final auth = AuthService.instance;
    final scope = auth.cacheScope(widget.room);
    if (scope == null || work is! String || widget.file['isLive'] == true) {
      return;
    }
    bool current() => mounted && auth.cacheScope(widget.room) == scope;
    final store = LocalMetadata.shared;
    try {
      final base = await store.base(scope, work);
      if (!current()) return;
      final item = LibraryEntry([widget.file], base);
      final cached = await store.cached(scope, item);
      if (!current()) return;
      setState(() => info = {...base, ...?cached});
      final data = await store.resolve(scope, item, current: current);
      if (current() && data != null) setState(() => info = {...base, ...data});
    } catch (_) {
      /* Keep file artwork when offline. */
    }
  }

  @override
  Widget build(BuildContext context) => PlaybackArtwork(
    room: widget.room,
    entry: LibraryEntry([widget.file], info),
    fallback: const SizedBox.shrink(),
  );
}

class _HomePartyArtwork extends StatefulWidget {
  const _HomePartyArtwork({
    required super.key,
    required this.source,
    required this.auth,
    this.douyinAuth,
  });
  final BiliAuth auth;
  final DouyinAuth? douyinAuth;
  final PartySource source;
  @override
  State<_HomePartyArtwork> createState() => _HomePartyArtworkState();
}

class _HomePartyArtworkState extends State<_HomePartyArtwork> {
  late final cover = PartyCovers.shared.watch(
    widget.source,
    auth: widget.auth,
    douyinAuth: widget.douyinAuth,
  );
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: cover,
    builder: (_, url, _) => url.isEmpty
        ? const SizedBox.shrink()
        : Image.network(
            url,
            fit: BoxFit.cover,
            headers: publicCoverHeaders(url),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
  );
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.auth,
    required this.isAuthenticated,
    required this.room,
    required this.onTap,
  });

  final AuthService auth;
  final bool isAuthenticated;
  final Room? room;
  bool get hasRoom => room != null;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final remote = room?.playback['remote'];
    final party = room?.party;
    final file = party != null
        ? null
        : remote is Map
        ? remote
        : room?.currentFile;
    final pack = ThemePackScope.resolve(context);
    final image = pack.asset(ThemeAssetSlot.roomCardBg);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final lightCard = image != null && theme.brightness == Brightness.light;
    final ink = lightCard
        ? pack.colors['profileCardText'] ??
              pack.colors['onSurface'] ??
              cs.onSurface
        : Colors.white;
    final muted = lightCard
        ? pack.colors['profileCardMuted'] ??
              pack.colors['onSurfaceMuted'] ??
              cs.onSurfaceVariant
        : const Color(0xFFC9D3EA);
    final scrim = image == null
        ? const [Color(0x80081430), Color(0x52081430), Color(0xb0081430)]
        : lightCard
        ? [cs.surface.withValues(alpha: 0), cs.surface.withValues(alpha: .28)]
        : const [Color(0x30081430), Color(0x1A081430), Color(0x7A081430)];
    final border = pack.data.cardBorder;
    final radius = pack.data.radiusForCard(24);
    final backdrop = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: radius,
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
          if (party != null)
            Positioned.fill(
              child: _HomePartyArtwork(
                key: ValueKey((
                  auth,
                  room!.id,
                  room!.data['generation'],
                  party.descriptor,
                )),
                source: party,
                auth: auth.biliAuth,
                douyinAuth: auth.douyinAuth,
              ),
            )
          else if (file != null)
            Positioned.fill(
              child: _HomeArtwork(
                key: ValueKey((
                  AuthService.instance.cacheScope(room!),
                  file['work'],
                  file['id'],
                  room!.data['generation'],
                )),
                room: room!,
                file: file,
              ),
            ),
          if (image != null)
            Positioned.fill(
              child: ColoredBox(
                color: lightCard ? cs.surface : Colors.transparent,
                child: ThemePackImage(file: image),
              ),
            ),
          if (file != null || party != null || image != null)
            Positioned.fill(
              child: DecoratedBox(
                key: const ValueKey('room.card.scrim'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: scrim,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return RepaintBoundary(
      child: TactilePress(
        child: Material(
          color: Colors.transparent,
          borderRadius: border == null ? radius : null,
          shape: border == null
              ? null
              : RoundedRectangleBorder(borderRadius: radius, side: border),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Opacity(opacity: pack.cardOpacity, child: backdrop),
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
                              key: const ValueKey('room.card.statusDot'),
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: offline
                                    ? const Color(0xFF9CA3AF)
                                    : lightCard
                                    ? pack.colors['primary'] ?? cs.primary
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
                              style: TextStyle(color: ink, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      Text(
                        room?.title ?? '准备开始观影',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (hasRoom) ...[
                        const SizedBox(height: 6),
                        Text(
                          room?.name != null && room!.title != room!.name
                              ? room!.name!
                              : '点击查看房间',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: muted),
                        ),
                      ] else ...[
                        const SizedBox(height: 6),
                        Text(
                          isAuthenticated ? '点击左上角加入房间' : '点击卡片登录',
                          style: TextStyle(color: muted, fontSize: 14),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionGrid extends StatelessWidget {
  const _QuickActionGrid({
    required this.room,
    required this.watchAuth,
    required this.onPlay,
    required this.onJoin,
    required this.previewLive,
  });
  final bool previewLive;
  final AuthService watchAuth;
  final Room? room;
  final VoidCallback onPlay;
  final VoidCallback onJoin;
  void members(BuildContext context) {
    if (room == null) {
      onJoin();
      return;
    }
    showAdaptiveBottomSheet<void>(
      context: context,
      builder: (_) => RoomMembersSheet(auth: watchAuth),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        icon: Icons.group_outlined,
        bgSlot: ThemeAssetSlot.homeTileMembersBg,
        iconSlot: ThemeAssetSlot.homeTileMembersIcon,
        title: '房间成员',
        subtitle: room == null ? '点击加入' : '${room!.members.length} 人在线',
        color: Color(0xFFD7E5FF),
        iconColor: Color(0xFF103D82),
      ),
      (
        icon: Icons.photo_library_outlined,
        bgSlot: ThemeAssetSlot.homeTileAlbumBg,
        iconSlot: ThemeAssetSlot.homeTileAlbumIcon,
        title: '观影相册',
        subtitle: '记录精彩瞬间',
        color: Color(0xFFCFEFE8),
        iconColor: Color(0xFF075E55),
      ),
      (
        icon: Icons.live_tv_outlined,
        bgSlot: ThemeAssetSlot.homeTileLiveBg,
        iconSlot: ThemeAssetSlot.homeTileLiveIcon,
        title: '直播',
        subtitle: '房间频道',
        color: Color(0xFFE6E2FF),
        iconColor: Color(0xFF49399C),
      ),
      (
        icon: Icons.event_available_outlined,
        bgSlot: ThemeAssetSlot.homeTileCalendarBg,
        iconSlot: ThemeAssetSlot.homeTileCalendarIcon,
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
                    child: RepaintBoundary(
                      child: row == 0 && column == 1
                          ? _WatchAlbumQuickAction(
                              item: items[1],
                              auth: watchAuth,
                              open: () =>
                                  _WatchNavigation(watchAuth)
                                      .openAlbum(context),
                            )
                          : _QuickActionCard(
                              onTap: row == 0 && column == 0
                                  ? () => members(context)
                                  : row == 1 && column == 0
                                  ? () => room != null && !previewLive
                                        ? openPartyPicker(
                                            context,
                                            room!,
                                            onPlay,
                                            live: true,
                                            serviceOverride: watchAuth,
                                          )
                                        : showLive(
                                            context,
                                            room,
                                            preview: previewLive,
                                            openPlayer: onPlay,
                                          )
                                  : null,
                              item: items[row * 2 + column],
                            ),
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

typedef _QuickAction = ({
  IconData icon,
  String bgSlot,
  String iconSlot,
  String title,
  String subtitle,
  Color color,
  Color iconColor,
});

class _WatchCount extends StatefulWidget {
  const _WatchCount({
    required this.auth,
    required this.store,
    required this.count,
    required this.builder,
  });

  final AuthService auth;
  final Listenable store;
  final Future<int> Function(String) count;
  final Widget Function(BuildContext, int?) builder;

  @override
  State<_WatchCount> createState() => _WatchCountState();
}

class _WatchCountState extends State<_WatchCount> {
  // Keep just the last account per store, without retaining retired services.
  static final _counts = Expando<Map<Listenable, (String, int)>>();
  late Listenable _accountChanges;
  String? _account;
  int? _count;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _accountChanges = _WatchNavigation.accountChanges(widget.auth)
      ..addListener(_accountChanged);
    widget.store.addListener(_refresh);
    _seed();
  }

  void _seed() {
    _account = _WatchNavigation.accountFor(widget.auth);
    final cached = _counts[widget.auth]?[widget.store];
    _count = cached?.$1 == _account ? cached?.$2 : null;
    _refresh();
  }

  void _accountChanged() {
    if (_account != _WatchNavigation.accountFor(widget.auth)) setState(_seed);
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    final account = _account;
    if (account == null) return;
    try {
      final next = await widget.count(account);
      if (!mounted ||
          revision != _revision ||
          account != _WatchNavigation.accountFor(widget.auth)) {
        return;
      }
      (_counts[widget.auth] ??= {})[widget.store] = (account, next);
      if (_count != next) setState(() => _count = next);
    } catch (_) {
      // Keep the last known count if local storage is temporarily unavailable.
    }
  }

  @override
  void didUpdateWidget(_WatchCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.auth != widget.auth || oldWidget.store != widget.store) {
      _unbind(oldWidget.store);
      _bind();
    } else if (_account != _WatchNavigation.accountFor(widget.auth)) {
      _seed();
    }
  }

  void _unbind(Listenable store) {
    _accountChanges.removeListener(_accountChanged);
    store.removeListener(_refresh);
  }

  @override
  void dispose() {
    _unbind(widget.store);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _count);
}

class _WatchAlbumQuickAction extends StatelessWidget {
  const _WatchAlbumQuickAction({
    required this.item,
    required this.open,
    required this.auth,
  });

  final _QuickAction item;
  final AuthService auth;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) => _WatchCount(
    auth: auth,
    store: WatchAlbumStore.instance,
    count: WatchAlbumStore.instance.count,
    builder: (context, count) => _QuickActionCard(
      item: (
        icon: item.icon,
        bgSlot: item.bgSlot,
        iconSlot: item.iconSlot,
        title: item.title,
        subtitle: count == null || count == 0 ? item.subtitle : '$count 张照片',
        color: item.color,
        iconColor: item.iconColor,
      ),
      onTap: open,
    ),
  );
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({required this.item, this.onTap});
  final VoidCallback? onTap;
  final _QuickAction item;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final pack = ThemePackScope.resolve(context);
    final data = pack.data;
    final bgFile = pack.asset(item.bgSlot);
    final iconFile = pack.asset(item.iconSlot);
    final radius = data.radiusForCard(20);
    final defaultIcon = Icon(
      item.icon,
      color: dark ? item.color : item.iconColor,
      size: 21,
    );
    final content = InkWell(
      borderRadius: radius,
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
                color: dark
                    ? Color.alphaBlend(
                        item.color.withValues(alpha: .15),
                        colors.surface,
                      )
                    : item.color,
                borderRadius: BorderRadius.circular(12),
              ),
              child: iconFile == null
                  ? defaultIcon
                  : Padding(
                      padding: const EdgeInsets.all(6),
                      child: ThemePackImage(
                        file: iconFile,
                        fit: ThemePackFit.contain,
                        fallback: defaultIcon,
                      ),
                    ),
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final shade = dark ? const Color(0xFF101318) : Colors.white;
    final fill = data.cardFill(colors.surfaceContainerLow);
    return TactilePress(
      enabled: onTap != null,
      child: Material(
        color: bgFile == null ? fill : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: data.cardSide(
            BorderSide(
              color: colors.outlineVariant.withValues(
                alpha: highContrast ? 1 : .60,
              ),
              width: .75,
            ),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: bgFile == null
            ? content
            : Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: const Alignment(-.55, -1),
                        end: Alignment.bottomLeft,
                        stops: const [0, .26, .65, 1],
                        colors: [
                          shade.withValues(alpha: .02),
                          shade.withValues(alpha: .12),
                          shade.withValues(alpha: highContrast ? .9 : .72),
                          shade.withValues(alpha: highContrast ? 1 : .88),
                        ],
                      ),
                    ),
                    child: Opacity(
                      opacity: pack.cardOpacity,
                      child: ThemePackImage(
                        file: bgFile,
                        fit: ThemePackFit.cover,
                        fallback: ColoredBox(
                          color:
                              data.colors['card'] ?? colors.surfaceContainerLow,
                        ),
                      ),
                    ),
                  ),
                  // Keep the ink response above the artwork.
                  Material(type: MaterialType.transparency, child: content),
                ],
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
        child: SizedBox(
          height: OriginLiquidDock.height,
          child: OriginLiquidDock(
            selected: selectedIndex,
            pages: pages,
            onSelect: onDestinationSelected,
          ),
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
  Widget build(BuildContext context) => RoomVideo(
    key: ValueKey((room.id, AuthService.instance.accountScope)),
    room: room,
    back: onBack,
  );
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
    text: const String.fromEnvironment(
      'SYNCWATCH_SERVER_URL',
      defaultValue: officialPrimaryServer,
    ),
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
        _error = AuthService.accountErrorMessage(result.message, '登录失败，请稍后重试');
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
        _error = AuthService.accountErrorMessage(result.message, '操作失败，请稍后重试');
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
        _error = AuthService.accountErrorMessage(
          result.message,
          '验证码发送失败，请稍后重试',
        );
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
    Icon? prefixIcon,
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

  Widget _verificationSection(ColorScheme colors) {
    final field = TextFormField(
      key: const ValueKey('verification-field'),
      controller: _verificationController,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(8),
      ],
      style: const TextStyle(fontSize: 17, letterSpacing: 1.5),
      onChanged: (_) => _clearFieldError('verification'),
      decoration: _fieldDecoration(
        errorColor: colors.error,
        key: 'verification',
        label: '邮箱验证码',
        hint: '8 位验证码',
      ),
    );
    final send = OutlinedButton(
      onPressed: _busy || _sendingCode || _codeCooldown > 0 ? null : _sendCode,
      child: _sendingCode
          ? LoadingIndicator(
              size: 18,
              color: colors.primary,
              semanticsLabel: '正在发送验证码',
            )
          : Text(_codeCooldown > 0 ? '重新发送（${_codeCooldown}s）' : '发送验证码'),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(17) / 17;
        if (constraints.maxWidth < 370 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [field, const SizedBox(height: 8), send],
          );
        }
        return Row(
          children: [
            Expanded(child: field),
            const SizedBox(width: 12),
            send,
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final tint = dark
        ? Colors.white.withValues(alpha: .08)
        : Colors.white.withValues(alpha: .68);
    final rim = BorderSide(
      color: dark ? Colors.white24 : const Color(0x306984B5),
    );
    final radius = BorderRadius.circular(14);
    final shape = RoundedRectangleBorder(borderRadius: radius);
    final border = OutlineInputBorder(borderRadius: radius, borderSide: rim);
    return PopScope<LoginResult>(
      canPop: !_busy,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: InputDecorationThemeData(
            filled: true,
            fillColor: tint,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: colors.primary, width: 1.5),
            ),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              shape: shape,
              side: const BorderSide(color: Colors.white24),
              backgroundColor: dark
                  ? const Color(0xF5A9C8FF)
                  : const Color(0xF52C5FD0),
              foregroundColor: dark ? const Color(0xFF0E2446) : Colors.white,
              textStyle: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              shape: shape,
              side: rim,
              backgroundColor: tint,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              minimumSize: const Size(48, 48),
            ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
              shape: shape,
              backgroundColor: colors.primary.withValues(alpha: .07),
              minimumSize: const Size(48, 44),
            ),
          ),
        ),
        child: _buildDialog(colors, theme.textTheme),
      ),
    );
  }

  Widget _buildDialog(ColorScheme colors, TextTheme textTheme) {
    return Dialog(
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720),
      child: GlassSurface(
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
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
                                  : _mode == _AccountMode.register
                                  ? '使用邮箱验证新账号'
                                  : '验证注册邮箱后重置密码',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        style: IconButton.styleFrom(
                          foregroundColor: colors.onSurface,
                          backgroundColor: colors.onSurface.withValues(
                            alpha: .07,
                          ),
                        ),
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
                      title: Wrap(
                        spacing: 8,
                        children: [
                          const Text('记住账号'),
                          Text(
                            '下次自动登录',
                            style: TextStyle(color: colors.onSurfaceVariant),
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
                    _verificationSection(colors),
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
                        color: colors.brightness == Brightness.dark
                            ? Colors.greenAccent.shade100
                            : Colors.green.shade900,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      style: _busy
                          ? FilledButton.styleFrom(
                              disabledBackgroundColor: colors.primary,
                            )
                          : null,
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? LoadingIndicator(
                              size: 20,
                              color: colors.onPrimary,
                              semanticsLabel: '正在提交',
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
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _showAccountHelp(register: false),
                          child: const Text('找回密码'),
                        ),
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

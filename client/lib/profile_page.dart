import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'app_update_dialog.dart';
import 'auth_service.dart';
import 'decorations/decoration_controller.dart';
import 'decorations/decoration_shop_widgets.dart';
import 'drive_cache.dart';
import 'profile/avatar_cache.dart';
import 'profile/profile_components.dart';
import 'profile/profile_overview.dart';
import 'profile/profile_sheets.dart';
import 'profile_store.dart';
import 'network_sources/network_favorite_store.dart';
import 'profile_sync_service.dart';
import 'remote_diagnostics.dart';
import 'room.dart';
import 'settings_page.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_page.dart';
import 'theme_pack/theme_pack_scope.dart';
import 'theme_pack/theme_pack_widgets.dart';
import 'ui/liquid_glass/surfaces.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.room,
    required this.join,
    required this.activity,
    this.openRoom,
    this.openHistory,
    this.openAlbum,
    this.historyCount,
    this.albumCount,
    this.appUpdate,
    this.auth,
    this.repository,
    this.syncService,
    this.coverImage,
    this.avatarFrame,
  });

  final ImageProvider? coverImage;
  final ImageProvider? avatarFrame;
  final Room? room;
  final VoidCallback join;
  final ValueChanged<String> activity;
  final VoidCallback? openRoom;
  final VoidCallback? openHistory;
  final VoidCallback? openAlbum;

  /// Counts provided by the caller for the current account. Null means unknown.
  final int? historyCount;
  final int? albumCount;

  /// An override for the platform's update service.
  final AppUpdate? appUpdate;
  final AuthService? auth;
  final ProfileRepository? repository;
  final ProfileSyncService? syncService;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  AuthService get _auth => widget.auth ?? AuthService.instance;
  (String?, String?, String?, bool) get _accountIdentity => (
    _auth.accountScope,
    _auth.username,
    _auth.adminPage?.origin,
    _auth.signedIn.value,
  );
  (String?, String?, String?, bool)? _lastAccountIdentity;
  late ProfileRepository _repository =
      widget.repository ?? LocalProfileRepository(auth: _auth);
  String? _scope;
  String? _cacheScope;
  Room? _room;
  UserProfile? _profile;
  bool _profileLoaded = false;
  static final _lastFavorites = Expando<(String, String, int)>();
  int? _favorites;
  int _profileRequest = 0;
  int _profileRevision = 0;
  ProfileSyncService get _cloud =>
      widget.syncService ?? ProfileSyncService(auth: _auth);
  Future<void> _writes = Future.value();
  bool _recovering = false;
  int _roomRevision = 0;
  bool _uploading = false;
  ModalRoute<void>? _privateSheet;
  bool _privateSheetRoomBound = false;

  @override
  void initState() {
    super.initState();
    _listen(_auth);
    NetworkFavoriteStore.instance.addListener(_networkFavoritesChanged);
    _refresh(force: true);
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldAuth = oldWidget.auth ?? AuthService.instance;
    final changedAuth = oldAuth != _auth;
    if (changedAuth) {
      _unlisten(oldAuth);
      _listen(_auth);
    }
    final changedRepository =
        changedAuth ||
        oldWidget.repository != widget.repository ||
        oldWidget.syncService != widget.syncService;
    if (changedRepository) {
      _repository = widget.repository ?? LocalProfileRepository(auth: _auth);
    }
    _refresh(force: changedRepository);
  }

  void _listen(AuthService auth) {
    auth.signedIn.addListener(_sessionChanged);
    auth.recovering.addListener(_sessionChanged);
    auth.room.addListener(_sessionChanged);
  }

  void _unlisten(AuthService auth) {
    auth.signedIn.removeListener(_sessionChanged);
    auth.recovering.removeListener(_sessionChanged);
    auth.room.removeListener(_sessionChanged);
  }

  @override
  void dispose() {
    _unlisten(_auth);
    NetworkFavoriteStore.instance.removeListener(_networkFavoritesChanged);
    _closePrivateSheet();
    super.dispose();
  }

  void _networkFavoritesChanged() {
    if (mounted) setState(() {});
  }

  int? get _totalFavorites {
    final store = NetworkFavoriteStore.instance;
    final networkCount = store.available && store.isBoundTo(_scope)
        ? store.entries.length
        : 0;
    return _favorites == null && networkCount == 0
        ? null
        : (_favorites ?? 0) + networkCount;
  }

  void _sessionChanged() => setState(_refresh);

  void _refresh({bool force = false}) {
    final identity = _accountIdentity;
    final scope = identity.$4 ? identity.$1 : null;
    final reconnected = _recovering && !_auth.recovering.value;
    _recovering = _auth.recovering.value;
    final room = widget.room;
    final cacheScope = room == null ? null : _auth.cacheScope(room);
    final accountChanged = force || identity != _lastAccountIdentity;
    final roomDataChanged =
        accountChanged ||
        cacheScope != _cacheScope ||
        room?.id != _room?.id ||
        room?.data['generation'] != _room?.data['generation'];
    _lastAccountIdentity = identity;
    _scope = scope;
    _cacheScope = cacheScope;
    _room = room;
    if (accountChanged) {
      _closePrivateSheet();
      _uploading = false;
      final repository = _repository;
      _profile = scope != null && repository is LocalProfileRepository
          ? repository.cached(scope)
          : null;
      _profileLoaded = scope == null;
      ++_profileRequest;
      _writes = Future.value();
      if (scope != null) _loadProfile(scope);
    } else if (reconnected && scope != null && _profileLoaded) {
      _syncProfile(scope);
    }
    if (roomDataChanged) {
      if (_privateSheetRoomBound) _closePrivateSheet();
      final cached = _lastFavorites[_auth];
      _favorites =
          cached != null && cached.$1 == scope && cached.$2 == cacheScope
          ? cached.$3
          : null;
      final request = ++_roomRevision;
      if (room != null) _loadFavorites(scope, room, request);
    }
  }

  Future<void> _loadProfile(String scope) async {
    final current = _accountGuard();
    try {
      final profile = await _repository.load(scope);
      if (!current()) return;
      setState(() {
        _profile = profile;
        _profileLoaded = true;
      });
    } catch (_) {
      if (!current()) return;
      setState(() => _profileLoaded = true);
      _notice('无法读取本机资料');
    }
    await _syncProfile(scope);
  }

  // Serialize mutations within this session. A slow GET may finish during an
  // edit, but cannot overwrite a newer local save or avatar change.
  Future<void> _write(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.catchError((Object _) {});
    return next;
  }

  void _syncAvatar(UserProfile profile) {
    final origin = _auth.adminPage;
    if (origin == null) return;
    final revision = _profileRevision;
    final current = _accountGuard();
    unawaited(
      AvatarCache.shared.syncMembers(origin, [
        {'username': _auth.username, 'avatarUrl': profile.avatarUrl},
      ], current: () => current() && revision == _profileRevision),
    );
  }

  Future<void> _syncProfile(String scope) async {
    final current = _accountGuard();
    final revision = ++_profileRevision;
    try {
      await _writes;
      if (!current() || revision != _profileRevision) return;
      final remote = await _cloud.fetchProfile();
      if (!current() || revision != _profileRevision) return;
      await _write(() async {
        if (!current() || revision != _profileRevision) return;
        _syncAvatar(remote);
        final local = _profile;
        // The old client kept edits local. An avatar-only cloud profile must
        // not erase those edits on the next refresh or page entry.
        if (local != null && !local.synced && local.pendingFields.isEmpty) {
          if (!remote.isServerDefault) {
            final merged = local.mergeAvatar(remote);
            setState(() => _profile = merged);
            await _repository.save(scope, merged);
          }
          return;
        }
        final merged = local?.mergeCloud(remote) ?? remote;
        setState(() => _profile = merged);
        await _repository.save(scope, merged);
        if (merged.pendingFields.isEmpty ||
            !current() ||
            revision != _profileRevision) {
          return;
        }
        final synced = await _cloud.updateProfile(merged);
        if (!current() || revision != _profileRevision) return;
        _syncAvatar(synced);
        setState(() => _profile = synced);
        await _repository.save(scope, synced);
      });
    } catch (_) {
      // Keep the cached profile and pending edits until reconnection or re-entry.
    }
  }

  Future<void> _loadFavorites(String? scope, Room room, int request) async {
    try {
      final count = await _repository.loadFavoriteCount(scope, room);
      if (mounted && request == _roomRevision && scope == _auth.accountScope) {
        final cache = _cacheScope;
        if (scope != null &&
            cache != null &&
            count != null &&
            cache == _auth.cacheScope(room)) {
          _lastFavorites[_auth] = (scope, cache, count);
          if (count != _favorites) setState(() => _favorites = count);
        }
      }
    } catch (_) {
      // Unknown favorites stay unavailable. Live room counts still render.
    }
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  bool Function() _accountGuard() {
    final auth = _auth;
    final identity = _accountIdentity;
    final request = _profileRequest;
    return () =>
        mounted &&
        auth == _auth &&
        identity == _accountIdentity &&
        request == _profileRequest;
  }

  Future<void> _showPrivateSheet(
    WidgetBuilder builder, {
    bool roomBound = false,
    bool editor = false,
  }) async {
    final current = _accountGuard();
    final roomRequest = _roomRevision;
    ModalRoute<void>? route;
    final present = editor ? showProfileEditorSheet : showProfileSheet;
    await present(
      context: context,
      builder: (context) {
        final sheet = route ??= ModalRoute.of(context);
        if (!current() || (roomBound && roomRequest != _roomRevision)) {
          if (sheet != null) _removePrivateSheet(sheet);
          return const SizedBox.shrink();
        }
        _privateSheet = sheet;
        _privateSheetRoomBound = roomBound;
        return builder(context);
      },
    );
    if (_privateSheet == route) {
      _privateSheet = null;
      _privateSheetRoomBound = false;
    }
  }

  void _closePrivateSheet() {
    final route = _privateSheet;
    if (route == null) return;
    _privateSheet = null;
    _privateSheetRoomBound = false;
    _removePrivateSheet(route);
  }

  void _removePrivateSheet(ModalRoute<void> route) {
    // Account changes can arrive during a parent build. Remove the captured
    // sheet after layout without accidentally popping a newer route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _edit() async {
    final scope = _scope;
    final repository = _repository;
    if (scope == null || !_profileLoaded || scope != _auth.accountScope) return;
    final profile = _profile ?? const UserProfile();
    final username = _auth.username;
    final current = _accountGuard();
    void checkAccount() {
      if (!current()) throw StateError('Account changed');
    }

    Future<String?> changeAvatar(Uint8List? bytes) async {
      checkAccount();
      ++_profileRevision;
      String? url;
      await _write(() async {
        checkAccount();
        final result = bytes == null
            ? await _cloud.clearAvatar()
            : await _cloud.uploadAvatar(bytes, 'image/png');
        checkAccount();
        final updated = (_profile ?? profile).mergeAvatar(result);
        _syncAvatar(updated);
        url = updated.avatarUrl;
        setState(() => _profile = updated);
        await repository.save(scope, updated);
      });
      return url;
    }

    await _showPrivateSheet(
      (_) => ProfileEditor(
        profile: profile,
        username: username,
        serverOrigin: _auth.adminPage,
        onAvatar: changeAvatar,
        onSave: (draft) {
          checkAccount();
          ++_profileRevision;
          return _write(() async {
            checkAccount();
            final value = (_profile ?? profile).edited(profile, draft);
            await repository.save(scope, value);
            checkAccount();
            setState(() => _profile = value);
            if (value.pendingFields.isEmpty) return;
            try {
              final synced = await _cloud.updateProfile(value);
              checkAccount();
              _syncAvatar(synced);
              setState(() => _profile = synced);
              await repository.save(scope, synced);
            } catch (_) {
              // The durable local draft is retried on reconnect or next entry.
              checkAccount();
            }
          });
        },
      ),
      editor: true,
    );
  }

  void _activity(String filter) {
    if (widget.room == null) {
      widget.join();
    } else {
      widget.activity(filter);
    }
  }

  Future<void> _copyRoom(String id) async {
    try {
      await Clipboard.setData(ClipboardData(text: id));
      _notice('房号已复制');
    } catch (_) {
      _notice('复制房号失败，请重试');
    }
  }

  Future<void> _openSettings() async {
    final auth = _auth;
    auth.reportMemberActivity(MemberActivity.settings);
    try {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              SettingsPage(auth: auth, scope: _scope, room: widget.room),
        ),
      );
    } finally {
      if (mounted && auth == _auth && auth.signedIn.value) {
        auth.reportMemberActivity(MemberActivity.mine);
      }
    }
  }

  Future<void> _uploadDiagnostics() async {
    if (_uploading) return;
    final auth = _auth;
    final current = _accountGuard();
    setState(() => _uploading = true);
    try {
      final code = await RemoteDiagnostics.upload(auth);
      if (!current()) return;
      try {
        await Clipboard.setData(ClipboardData(text: code));
        if (current()) _notice('诊断码已复制：$code（30 分钟内有效）');
      } catch (_) {
        if (current()) _notice('诊断码 $code（30 分钟内有效），无法自动复制');
      }
    } catch (error) {
      if (current()) _notice(RemoteDiagnostics.failureMessage(error));
    } finally {
      if (current()) setState(() => _uploading = false);
    }
  }

  Future<void> _clearCache() async {
    final room = widget.room;
    final scope = _scope;
    final cacheScope = _cacheScope;
    if (room == null || scope == null || cacheScope == null) return;
    final request = _roomRevision;
    final approved = await showGlassConfirmation(
      context,
      title: '清除当前房间片源缓存？',
      message: '将移除房间 ${room.id} 的本机网盘列表缓存。收藏、观看记录和房间里的片源会保留。',
      confirm: '清除缓存',
      destructive: true,
    );
    if (!mounted || approved != true) return;
    if (request != _roomRevision ||
        scope != _auth.accountScope ||
        cacheScope != _auth.cacheScope(room)) {
      _notice('房间或账号已变化，请重试');
      return;
    }
    try {
      final cleared = await DriveCache.clearRoom(cacheScope, room.id);
      _notice(cleared ? '已清除当前房间片源缓存' : '清除失败，请重试');
    } catch (_) {
      _notice('清除失败，请重试');
    }
  }

  Future<void> _manageRooms() async {
    final auth = _auth;
    final ownedId = auth.ownedRoomId;
    final page = auth.adminPage;
    final room = widget.room;
    final request = _roomRevision;
    final current = _accountGuard();
    await _showPrivateSheet(
      (sheetContext) => ProfileSheetContent(
        title: '我的房间管理',
        children: [
          if (room != null) ...[
            ProfileSection(
              title: '当前房间',
              rows: [
                ProfileLink(
                  icon: Icons.play_circle_outline_rounded,
                  title: '进入放映室',
                  detail: safeProfileRoomTitle(room),
                  onTap: () {
                    if (!current() || request != _roomRevision) return;
                    Navigator.pop(sheetContext);
                    (widget.openRoom ?? widget.join)();
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          ProfileSection(
            title: '自建房间',
            rows: [
              ProfileLink(
                icon: Icons.home_outlined,
                title: ownedId ?? (auth.ownsRoom ? '已有自建房间' : '尚未创建房间'),
                detail: ownedId != null
                    ? '点按复制自建房号'
                    : auth.ownsRoom
                    ? '如忘记房号，可请管理员查询'
                    : '创建房间需要管理员发放的建房码',
                onTap: ownedId != null
                    ? () {
                        if (!current() || ownedId != auth.ownedRoomId) return;
                        Navigator.pop(sheetContext);
                        _copyRoom(ownedId);
                      }
                    : null,
                trailing: Icons.copy_outlined,
              ),
              ProfileLink(
                icon: Icons.meeting_room_outlined,
                title: widget.room == null ? '加入或创建房间' : '切换房间',
                detail: ownedId != null && ownedId != widget.room?.id
                    ? '可在房间号输入框填入自建房号'
                    : null,
                onTap: () {
                  if (!current()) return;
                  Navigator.pop(sheetContext);
                  widget.join();
                },
              ),
              if (page != null)
                ProfileLink(
                  icon: Icons.open_in_new_rounded,
                  title: '打开服务器管理页',
                  detail: '删除房间等操作需要管理员权限',
                  onTap: () async {
                    if (!current() || page != auth.adminPage) return;
                    Navigator.pop(sheetContext);
                    try {
                      await const MethodChannel('xingchen/room')
                          .invokeMethod<void>('openAdmin', page.toString());
                    } catch (_) {
                      if (current()) _notice('无法打开管理页，请检查浏览器');
                    }
                  },
                ),
            ],
          ),
        ],
      ),
      roomBound: true,
    );
  }

  Future<void> _logout() async {
    final auth = _auth;
    final current = _accountGuard();
    final approved = await showGlassConfirmation(
      context,
      title: '退出登录？',
      message: '退出后会离开放映室，下次需要重新登录。本机保存的个人资料和收藏会保留。',
      confirm: '退出登录',
      destructive: true,
    );
    if (approved != true || !current()) return;
    try {
      await auth.logout();
    } catch (_) {
      _notice('退出登录未完成，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final edit = _scope != null && _profileLoaded ? _edit : null;
    final room = widget.room;
    final ownsCurrentRoom =
        room != null &&
        (_auth.ownedRoomId == room.id || _auth.canControl(room));
    final username = _auth.username;
    final self = username == null
        ? null
        : room?.members.where((m) => m['username'] == username).firstOrNull;
    final update =
        widget.appUpdate ?? (AppUpdate.supported ? AppUpdate.instance : null);
    final album = widget.openAlbum;
    final isCurrent = _accountGuard();
    final roomRequest = _roomRevision;

    final wallet = DecorationScope.maybeOf(context)?.walletState;
    final themeName = ThemePackScope.resolve(context).manifest?.name ?? '默认主题';
    final content = ThemePackBackground(
      slot: ThemeAssetSlot.mineBg,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final gutter = ((constraints.maxWidth - 600) / 2).clamp(
              16.0,
              double.infinity,
            );
            return ListView(
              key: const PageStorageKey('profile.scroll'),
              padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 28 + bottom),
              children: [
                ProfileHeader(onSettings: _openSettings),
                const SizedBox(height: 8),
                ProfileHero(
                  auth: _auth,
                  profile: _profile ?? const UserProfile(),
                  saved: _profile != null,
                  coverImage: widget.coverImage,
                  avatarFrame: widget.avatarFrame,
                  role: room == null
                      ? '个人账号'
                      : ownsCurrentRoom
                      ? '房主'
                      : room.memberRole(self ?? const {}),
                  onEdit: edit,
                ),
                const SizedBox(height: 16),
                ProfileShortcuts(
                  historyCount: widget.historyCount,
                  albumCount: widget.albumCount,
                  favorites: _totalFavorites,
                  albumAvailable: album != null,
                  room: room,
                  onHistory: widget.openHistory ?? () => _activity('观看历史'),
                  onAlbum: album ?? () => _notice('观影相册暂未开放'),
                  onFavorites: () => _activity('我的收藏'),
                  onJoin: widget.join,
                  onManage: _manageRooms,
                  onCopy: room == null
                      ? null
                      : () {
                          if (isCurrent() && roomRequest == _roomRevision) {
                            _copyRoom(room.id);
                          }
                        },
                ),
                const SizedBox(height: 24),
                ProfileSection(
                  title: '常用服务',
                  rows: [
                    if (wallet != null)
                      ProfileLink(
                        icon: Icons.auto_awesome_rounded,
                        title: '每日签到 · 星尘',
                        detail: wallet.checkedInToday
                            ? '已签到 · ${wallet.stardust} 星尘'
                            : '+${wallet.nextReward} 星尘',
                        highlightDetail: !wallet.checkedInToday,
                        onTap: () => showCheckInSheet(context),
                      ),
                    ProfileLink(
                      icon: Icons.palette_outlined,
                      title: '装扮中心',
                      detail: themeName,
                      onTap: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ThemePackPage(),
                        ),
                      ),
                    ),
                    ProfileLink(
                      icon: Icons.settings_outlined,
                      title: '完整设置',
                      onTap: _openSettings,
                    ),
                    if (update != null)
                      ValueListenableBuilder<UpdateRelease?>(
                        valueListenable: update.available,
                        builder: (_, release, _) => ProfileLink(
                          icon: Icons.system_update_alt_rounded,
                          title: '检查更新',
                          detail: release == null
                              ? null
                              : '发现新版 ${release.version.label}',
                          highlightDetail: release != null,
                          onTap: () =>
                              showAppUpdateDialog(context, service: update),
                        ),
                      ),
                    ProfileLink(
                      icon: Icons.support_agent_outlined,
                      title: _uploading ? '正在上传诊断…' : '一键远程诊断',
                      detail: '上传最近的脱敏日志并复制诊断码',
                      onTap: _uploading ? null : _uploadDiagnostics,
                    ),
                    ProfileLink(
                      icon: Icons.cleaning_services_outlined,
                      title: '清除当前房间片源缓存',
                      detail: room == null
                          ? '加入房间后可清理'
                          : _cacheScope == null
                          ? '房间缓存暂不可用'
                          : '仅清理本机网盘列表',
                      onTap: _cacheScope == null ? null : _clearCache,
                    ),
                    ProfileLink(
                      icon: Icons.help_outline_rounded,
                      title: '使用帮助',
                      onTap: () => showProfileSheet(
                        context: context,
                        builder: (_) => const ProfileHelp(),
                      ),
                    ),
                    ProfileLink(
                      icon: Icons.info_outline_rounded,
                      title: '关于星辰',
                      detail: '版本、播放引擎与隐私',
                      onTap: () => showProfileSheet(
                        context: context,
                        builder: (_) => const ProfileAbout(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: _logout,
                  style: FilledButton.styleFrom(
                    foregroundColor: colors.error,
                    backgroundColor: Color.alphaBlend(
                      colors.error.withValues(alpha: .08),
                      colors.surface,
                    ),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 19),
                  label: const Text('退出登录'),
                ),
              ],
            );
          },
        ),
      ),
    );
    return ColoredBox(color: colors.surface, child: content);
  }
}

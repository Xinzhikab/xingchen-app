import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'app_update_dialog.dart';
import 'auth_service.dart';
import 'drive_cache.dart';
import 'profile/profile_components.dart';
import 'profile/profile_overview.dart';
import 'profile/profile_preferences.dart';
import 'profile/profile_sheets.dart';
import 'profile_store.dart';
import 'remote_diagnostics.dart';
import 'room.dart';
import 'settings_page.dart';
import 'ui/liquid_glass/surfaces.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.room,
    required this.join,
    required this.activity,
    this.openRoom,
    this.auth,
    this.repository,
  });

  final Room? room;
  final VoidCallback join;
  final ValueChanged<String> activity;
  final VoidCallback? openRoom;
  final AuthService? auth;
  final ProfileRepository? repository;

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
  int? _favorites;
  int _profileRequest = 0;
  int _statsRequest = 0;
  int _settingsVisits = 0;
  bool _uploading = false;
  ModalRoute<void>? _privateSheet;

  @override
  void initState() {
    super.initState();
    _listen(_auth);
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
        changedAuth || oldWidget.repository != widget.repository;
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
    _closePrivateSheet();
    super.dispose();
  }

  void _sessionChanged() => setState(_refresh);

  void _refresh({bool force = false}) {
    final identity = _accountIdentity;
    final scope = identity.$1;
    final room = widget.room;
    final cacheScope = room == null ? null : _auth.cacheScope(room);
    final accountChanged = force || identity != _lastAccountIdentity;
    final statsChanged =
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
      _profile = null;
      _profileLoaded = scope == null;
      final request = ++_profileRequest;
      if (scope != null) _loadProfile(scope, request);
    }
    if (statsChanged) {
      _favorites = null;
      final request = ++_statsRequest;
      if (room != null) _loadStats(scope, room, request);
    }
  }

  Future<void> _loadProfile(String scope, int request) async {
    try {
      final profile = await _repository.load(scope);
      if (mounted &&
          request == _profileRequest &&
          scope == _auth.accountScope) {
        setState(() {
          _profile = profile;
          _profileLoaded = true;
        });
      }
    } catch (_) {
      if (mounted &&
          request == _profileRequest &&
          scope == _auth.accountScope) {
        setState(() => _profileLoaded = true);
        _notice('无法读取本机资料');
      }
    }
  }

  Future<void> _loadStats(String? scope, Room room, int request) async {
    try {
      final stats = await _repository.loadStats(scope, room);
      if (mounted && request == _statsRequest && scope == _auth.accountScope) {
        setState(() => _favorites = stats.favorites);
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

  Future<void> _showPrivateSheet(WidgetBuilder builder) async {
    final current = _accountGuard();
    ModalRoute<void>? route;
    await showProfileSheet(
      context: context,
      builder: (context) {
        final sheet = route ??= ModalRoute.of(context);
        if (!current()) {
          if (sheet != null) _removePrivateSheet(sheet);
          return const SizedBox.shrink();
        }
        _privateSheet = sheet;
        return builder(context);
      },
    );
    if (_privateSheet == route) _privateSheet = null;
  }

  void _closePrivateSheet() {
    final route = _privateSheet;
    if (route == null) return;
    _privateSheet = null;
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
    await _showPrivateSheet(
      (_) => ProfileEditor(
        profile: profile,
        username: username,
        onSave: (value) async {
          if (!current()) throw StateError('Account changed');
          await repository.save(scope, value);
          if (!current()) throw StateError('Account changed');
          setState(() => _profile = value);
        },
      ),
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
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsPage(scope: _scope, room: widget.room),
      ),
    );
    if (mounted) setState(() => _settingsVisits++);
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
    } catch (_) {
      if (current()) _notice('远程诊断服务暂不可用');
    } finally {
      if (current()) setState(() => _uploading = false);
    }
  }

  Future<void> _clearCache() async {
    final room = widget.room;
    final scope = _scope;
    final cacheScope = _cacheScope;
    if (room == null || scope == null || cacheScope == null) return;
    final request = _statsRequest;
    final approved = await showGlassConfirmation(
      context,
      title: '清除当前房间片源缓存？',
      message: '将移除房间 ${room.id} 的本机网盘列表缓存。收藏、观看记录和房间里的片源会保留。',
      confirm: '清除缓存',
      destructive: true,
    );
    if (!mounted || approved != true) return;
    if (request != _statsRequest ||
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
    final current = _accountGuard();
    await _showPrivateSheet(
      (sheetContext) => ProfileSheetContent(
        title: '我的房间管理',
        children: [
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
    final media = MediaQuery.of(context);
    final bottom = media.padding.bottom;
    final edit = _scope != null && _profileLoaded ? _edit : null;
    final room = widget.room;
    final username = _auth.username;
    final ownsCurrentRoom =
        room != null &&
        (_auth.ownedRoomId == room.id || _auth.canControl(room));

    return ColoredBox(
      color: colors.surfaceContainerLow,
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
                ProfileHeader(auth: _auth, onEdit: edit),
                const SizedBox(height: 12),
                ProfileHero(
                  profile: _profile ?? const UserProfile(),
                  saved: _profile != null,
                  username: username,
                  host: _auth.adminPage?.host,
                  role: room == null
                      ? null
                      : ownsCurrentRoom
                      ? '房主'
                      : '成员',
                  onEdit: edit,
                ),
                const SizedBox(height: 12),
                ProfileMetrics(
                  stats: ProfileStats.fromRoom(room, favorites: _favorites),
                  onMembers: widget.join,
                  onFavorites: room == null ? null : () => _activity('我的收藏'),
                  onHistory: room == null ? null : () => _activity('观看历史'),
                ),
                const SizedBox(height: 12),
                ProfileRoomCard(
                  room: room,
                  owned: ownsCurrentRoom,
                  onJoin: widget.join,
                  onEnter: widget.openRoom ?? widget.join,
                  onCopy: _copyRoom,
                ),
                const SizedBox(height: 20),
                ProfilePreferences(
                  key: ValueKey((_auth, _scope)),
                  auth: _auth,
                  scope: _scope,
                  settingsVisits: _settingsVisits,
                  notice: _notice,
                ),
                const SizedBox(height: 20),
                ProfileSection(
                  title: '我的内容',
                  rows: [
                    ProfileLink(
                      icon: Icons.history_rounded,
                      title: '观看历史',
                      onTap: () => _activity('观看历史'),
                      detail: room == null ? '加入房间后查看' : null,
                    ),
                    ProfileLink(
                      icon: Icons.favorite_border_rounded,
                      title: '我的收藏',
                      onTap: () => _activity('我的收藏'),
                      detail: room == null ? '加入房间后查看本机收藏' : '本机保存，按房间查看',
                    ),
                    ProfileLink(
                      icon: Icons.meeting_room_outlined,
                      title: '我的房间管理',
                      onTap: _manageRooms,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                ProfileSection(
                  title: '应用与工具',
                  rows: [
                    ProfileLink(
                      icon: Icons.settings_outlined,
                      title: '完整设置',
                      onTap: _openSettings,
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
                  ],
                ),
                const SizedBox(height: 20),
                ProfileSection(
                  title: '帮助与关于',
                  rows: [
                    if (AppUpdate.supported)
                      ValueListenableBuilder<UpdateRelease?>(
                        valueListenable: AppUpdate.instance.available,
                        builder: (_, release, _) => ProfileLink(
                          icon: Icons.system_update_alt_rounded,
                          title: '检查更新',
                          detail: release == null
                              ? null
                              : '发现新版 ${release.version.label}',
                          onTap: () => showAppUpdateDialog(context),
                        ),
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
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: _logout,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.error,
                    side: BorderSide(
                      color: colors.error.withValues(alpha: .52),
                      width: .5,
                    ),
                    minimumSize: const Size(0, 48),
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
  }
}

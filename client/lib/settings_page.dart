import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_console_page.dart';
import 'admin_console_service.dart';
import 'app_update.dart';
import 'app_update_dialog.dart';
import 'auth_service.dart';
import 'decorations/decoration_widgets.dart';
import 'background_keepalive.dart';
import 'ui/liquid_glass/controls.dart';
import 'drive_cache.dart';
import 'room.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_scope.dart';
import 'theme_pack/theme_pack_widgets.dart';
import 'profile/profile_components.dart';
import 'profile_store.dart';
import 'local_metadata.dart';
import 'remote_diagnostics.dart';
import 'kazumi/services/storage/storage.dart';

class PlaybackPreferences {
  PlaybackPreferences(this.scope);
  final String scope;
  String get key => 'play.resume.$scope';
  Future<bool> read() async =>
      (await SharedPreferences.getInstance()).getBool(key) ?? true;
  Future<bool> save(bool enabled) async =>
      (await SharedPreferences.getInstance()).setBool(key, enabled);
}

bool isFeedbackReplied(Map<String, dynamic> item) {
  final reply = item['reply']?.toString().trim() ?? '';
  final status = item['status']?.toString().trim().toLowerCase();
  return reply.isNotEmpty ||
      const {'replied', 'resolved', 'closed'}.contains(status);
}

int? parseFeedbackMillis(Object? value) {
  if (value is num) return value.toInt();
  final parsed = int.tryParse('$value');
  return parsed ?? DateTime.tryParse('$value')?.millisecondsSinceEpoch;
}

String formatFeedbackTime(Object? value) {
  final millis = parseFeedbackMillis(value);
  if (millis == null) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.scope,
    required this.room,
    this.keepAlive,
    this.auth,
    this.adminService,
  });
  final BackgroundKeepAlive? keepAlive;
  final AuthService? auth;
  final AdminConsoleService? adminService;
  final String? scope;
  final Room? room;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AuthService get auth => widget.auth ?? AuthService.instance;
  final log = NetworkLogController.instance;
  late final keepAlive = widget.keepAlive ?? BackgroundKeepAlive.platform();
  AdminConsoleService get _adminService =>
      widget.adminService ?? const AdminConsoleService();
  late AdminAccountMonitor _adminMonitor;
  AdminAccount? _adminCandidate;
  AdminAccount? _eligibleAdmin;
  int _adminRevision = 0;
  bool? resume;
  bool? _autoCheckUpdates;
  bool _savingUpdatePreference = false;
  String version = '读取中';
  @override
  void initState() {
    super.initState();
    _watchAdminAccount();
    load();
    if (keepAlive.supported) unawaited(keepAlive.refresh());
    if (AppUpdate.supported) unawaited(_loadUpdatePreference());
  }

  void _watchAdminAccount() {
    _adminMonitor = AdminAccountMonitor(auth)..addListener(_checkAdminAccount);
    _checkAdminAccount();
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.auth != widget.auth ||
        oldWidget.adminService != widget.adminService) {
      _adminMonitor.dispose();
      _adminCandidate = null;
      _eligibleAdmin = null;
      _adminRevision++;
      _watchAdminAccount();
    }
  }

  void _checkAdminAccount() {
    final account = _adminMonitor.current;
    if (_adminCandidate == account) return;
    _adminCandidate = account;
    final revision = ++_adminRevision;
    if (_eligibleAdmin != null) setState(() => _eligibleAdmin = null);
    if (account != null) unawaited(_queryAdminEligibility(account, revision));
  }

  Future<void> _queryAdminEligibility(
    AdminAccount account,
    int revision,
  ) async {
    if (await _adminService.isEligible(account) &&
        mounted &&
        revision == _adminRevision &&
        _adminMonitor.current == account) {
      setState(() => _eligibleAdmin = account);
    }
  }

  Future<void> _openAdminConsole() async {
    final account = _eligibleAdmin;
    if (account == null || _adminMonitor.current != account) return;
    final service = _adminService;
    final accountAuth = auth;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AdminConsolePage(
          account: account,
          auth: accountAuth,
          service: service,
        ),
      ),
    );
    if (mounted &&
        _adminCandidate == account &&
        _adminMonitor.current == account) {
      _adminCandidate = null;
      _checkAdminAccount();
    }
  }

  @override
  void dispose() {
    _adminMonitor.dispose();
    super.dispose();
  }

  Future<void> _loadUpdatePreference() async {
    try {
      final value = await AppUpdate.instance.preferences.autoCheck();
      if (mounted) setState(() => _autoCheckUpdates = value);
    } on Exception {
      if (mounted) notice('无法读取自动检查更新设置');
    }
  }

  Future<void> _setAutoCheckUpdates(bool value) async {
    setState(() => _savingUpdatePreference = true);
    try {
      if (!await AppUpdate.instance.preferences.setAutoCheck(value)) {
        if (mounted) notice('无法保存自动检查更新设置');
      } else if (mounted) {
        setState(() => _autoCheckUpdates = value);
      }
    } on Exception {
      if (mounted) notice('无法保存自动检查更新设置');
    } finally {
      if (mounted) setState(() => _savingUpdatePreference = false);
    }
  }

  Future<void> load() async {
    try {
      final scope = widget.scope;
      if (scope != null) {
        final value = await PlaybackPreferences(scope).read();
        if (!mounted || scope != widget.scope) return;
        await LocalProfileRepository(auth: auth).load(scope);
        if (mounted) setState(() => resume = value);
      }
    } catch (_) {
      /* Storage unavailable */
    }
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => version = '${info.version} (${info.buildNumber})');
      }
    } catch (_) {
      if (mounted) setState(() => version = '无法读取版本');
    }
  }

  void notice(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  bool _feedbackReplied(Map<String, dynamic> item) {
    return isFeedbackReplied(item);
  }

  int _feedbackMillis(Object? value) {
    return parseFeedbackMillis(value) ?? 0;
  }

  List<Map<String, dynamic>> _sortFeedback(List<Map<String, dynamic>> items) {
    final indexed = items.asMap().entries.toList();
    indexed.sort((a, b) {
      final time = _feedbackMillis(b.value['at'])
          .compareTo(_feedbackMillis(a.value['at']));
      return time == 0 ? a.key.compareTo(b.key) : time;
    });
    return indexed.map((entry) => entry.value).toList(growable: false);
  }

  Future<void> clear() async {
    final room = widget.room!;
    final scope = auth.cacheScope(room);
    if (scope == null || widget.scope != auth.accountScope) return;
    try {
      final cleared = await DriveCache.clearRoom(scope, room.id);
      notice(cleared ? '已清除当前房间片源缓存' : '清除失败，请重试');
    } catch (_) {
      notice('清除失败，请重试');
    }
  }

  Future<void> _saveBool(String key, bool value) async {
    await (await SharedPreferences.getInstance()).setBool(key, value);
    final keys = <String, SettingKey<bool>>{
      'danmakuEnabled': SettingsKeys.danmakuEnabledByDefault,
      'danmakuFollowSpeed': SettingsKeys.danmakuFollowSpeed,
      'danmakuBiliBiliSource': SettingsKeys.danmakuBiliBiliSource,
      'danmakuGamerSource': SettingsKeys.danmakuGamerSource,
      'danmakuDanDanSource': SettingsKeys.danmakuDanDanSource,
    };
    final setting = keys[key];
    if (setting != null) await GStorage.putSettingIfReady(setting, value);
  }

  String _feedbackTitle(Map<String, dynamic> item) {
    final text = item['text']?.toString() ?? '';
    final line = text
        .split('\n')
        .firstWhere((line) => line.startsWith('标题：'), orElse: () => '问题反馈');
    return line.replaceFirst('标题：', '').trim().isEmpty
        ? '问题反馈'
        : line.replaceFirst('标题：', '').trim();
  }

  String _feedbackTime(Object? value) {
    return formatFeedbackTime(value);
  }

  Future<void> _openFeedbackList() async {
    try {
      var items = _sortFeedback(await auth.listFeedback());
      if (!mounted) return;
      await showGlassSheet<void>(
        context: context,
        builder: (sheetContext) {
          var filter = '全部';
          return StatefulBuilder(
            builder: (context, setSheetState) {
              final filtered = items
                  .where((item) {
                    final replied = _feedbackReplied(item);
                    if (filter == '待处理') return !replied;
                    if (filter == '已回复') return replied;
                    return true;
                  })
                  .toList(growable: false);
              return SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(sheetContext).height * .82,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '我的反馈',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${filtered.length} 条${filter == '全部' ? '' : ' · $filter'}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '刷新',
                              onPressed: () async {
                                try {
                                  final refreshed = _sortFeedback(
                                    await auth.listFeedback(),
                                  );
                                  if (context.mounted)
                                    setSheetState(() => items = refreshed);
                                } catch (_) {
                                  if (context.mounted) notice('刷新失败，已保留现有反馈');
                                }
                              },
                              icon: const Icon(Icons.refresh),
                            ),
                            IconButton(
                              tooltip: '关闭',
                              onPressed: () => Navigator.pop(sheetContext),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Row(
                          children: ['全部', '待处理', '已回复'].map((label) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(
                                  '$label (${items.where((item) => label == '全部' || (label == '已回复' ? _feedbackReplied(item) : !_feedbackReplied(item))).length})',
                                ),
                                selected: filter == label,
                                onSelected: (_) =>
                                    setSheetState(() => filter = label),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: filtered.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      filter == '全部'
                                          ? Icons.inbox_outlined
                                          : Icons.filter_alt_off_outlined,
                                      size: 40,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outline,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      filter == '全部'
                                          ? '还没有提交过问题'
                                          : '暂无$filter反馈',
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  28,
                                ),
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (_, index) {
                                  final item = filtered[index];
                                  final reply =
                                      item['reply']?.toString().trim() ?? '';
                                  final replied = _feedbackReplied(item);
                                  final scheme = Theme.of(context).colorScheme;
                                  final statusColor = replied
                                      ? scheme.primary
                                      : scheme.tertiary;
                                  final pack = ThemePackScope.resolve(context)
                                      .data;
                                  return Material(
                                    color: pack.cardFill(
                                      scheme.surfaceContainerLow,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: pack.radiusForCard(20),
                                      side: pack.cardSide(
                                        BorderSide(
                                          color: scheme.outlineVariant
                                              .withValues(alpha: .65),
                                          width: .5,
                                        ),
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: ExpansionTile(
                                      tilePadding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 2,
                                      ),
                                      childrenPadding:
                                          const EdgeInsets.fromLTRB(
                                            16,
                                            0,
                                            16,
                                            16,
                                          ),
                                      leading: Icon(
                                        replied
                                            ? Icons.mark_email_read_outlined
                                            : Icons.schedule_outlined,
                                        color: statusColor,
                                      ),
                                      title: Text(
                                        _feedbackTitle(item),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      subtitle: Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          [
                                                replied ? '已回复' : '待处理',
                                                _feedbackTime(item['at']),
                                              ]
                                              .where((part) => part.isNotEmpty)
                                              .join(' · '),
                                          style: TextStyle(color: statusColor),
                                        ),
                                      ),
                                      children: [
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            '编号：${item['id'] ?? '未知'}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            item['text']?.toString() ?? '',
                                          ),
                                        ),
                                        if (replied && reply.isNotEmpty) ...[
                                          const Divider(height: 24),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              '管理员回复',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelLarge
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(reply),
                                          ),
                                        ],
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
            },
          );
        },
      );
    } catch (_) {
      if (mounted) notice('反馈列表加载失败，请检查网络连接');
    }
  }

  Future<void> _openIssueComposer() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final steps = TextEditingController();
    try {
      final submitted = await showGlassDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('提交问题'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '问题标题',
                    hintText: '例如：播放页打开后没有自动播放',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: description,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: '问题描述',
                    hintText: '请描述实际发生了什么',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: steps,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '复现步骤（可选）',
                    hintText: '1. …\n2. …',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('继续提交'),
            ),
          ],
        ),
      );
      if (submitted != true) return;
      final cleanTitle = title.text.trim();
      final cleanDescription = description.text.trim();
      if (cleanTitle.isEmpty || cleanDescription.isEmpty) {
        notice('请填写问题标题和描述');
        return;
      }
      final body = StringBuffer()
        ..writeln('## 问题描述')
        ..writeln(cleanDescription)
        ..writeln()
        ..writeln('## 复现步骤')
        ..writeln(steps.text.trim().isEmpty ? '未提供' : steps.text.trim())
        ..writeln()
        ..writeln('## 环境信息')
        ..writeln('星辰客户端 $version')
        ..writeln('房间：${widget.room?.id ?? '未加入房间'}')
        ..writeln()
        ..writeln('<!-- 如需进一步排查，请在此粘贴远程诊断码。 -->');
      try {
        final id = await auth.submitFeedback(
          '类型：Bug\n标题：$cleanTitle\n\n${body.toString()}',
        );
        if (mounted) {
          notice('问题已提交，编号：${id.substring(0, id.length.clamp(0, 8))}');
        }
      } catch (error) {
        if (mounted)
          notice('提交失败：${error.toString().replaceFirst('Bad state: ', '')}');
      }
    } finally {
      title.dispose();
      description.dispose();
      steps.dispose();
    }
  }

  Future<void> _openSystemSettings(Future<bool> Function() open) async {
    if (!await open() && mounted) notice('无法打开系统设置，请在应用信息中手动调整');
  }

  Widget _backgroundSettings(KeepAliveStatus status) {
    final notifications = status.notificationsEnabled;
    final service = switch (status) {
      KeepAliveStatus(userPaused: true) => '已手动暂停，下次回到前台时恢复',
      KeepAliveStatus(active: true) => '运行中',
      KeepAliveStatus(lastFailure: 'backgroundStartRestricted') =>
        '未运行，系统限制后台启动',
      KeepAliveStatus(lastFailure: 'securityException') => '未运行，系统拒绝启动服务',
      KeepAliveStatus(lastFailure: 'timeout') => '未运行，服务已超时',
      _ => '未运行',
    };
    return _SettingsGroup(
      title: '后台保持连接',
      rows: [
        LiquidSwitchTile(
          leading: const Icon(Icons.sync_rounded),
          title: const Text('后台保活服务'),
          subtitle: Text(service),
          value: status.active,
          onChanged: (enabled) async {
            if (!await keepAlive.setEnabled(enabled) && mounted) {
              notice(enabled ? '未能启动后台保活，请稍后重试' : '未能暂停后台保活，请稍后重试');
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('系统通知权限'),
          subtitle: Text(switch (notifications) {
            true => '已开启',
            false => '未开启',
            null => '无法读取，请在系统设置中确认',
          }),
          trailing: Icon(
            notifications == true
                ? Icons.check_circle_outline_rounded
                : Icons.chevron_right,
          ),
          onTap: notifications == true
              ? null
              : () => _openSystemSettings(keepAlive.openNotificationSettings),
        ),
        ListTile(
          leading: const Icon(Icons.battery_charging_full_rounded),
          title: const Text('电池优化豁免'),
          subtitle: Text(switch (status.ignoringBatteryOptimizations) {
            true => '已允许后台高耗电',
            false => '受系统限制（vivo 等机型退后台约 45 秒可能断连）',
            null => '无法读取，请在系统设置中确认',
          }),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              _openSystemSettings(keepAlive.openBatteryOptimizationSettings),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surface,
    child: ThemePackBackground(
      slot: ThemeAssetSlot.settingsBg,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: const Text('设置'),
        ),
        body: _settings(),
      ),
    ),
  );

  Widget _settings() {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        _SettingsCard(
          rows: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  auth.signedIn,
                  auth.recovering,
                  auth.room,
                  LocalProfileRepository(auth: auth).changes,
                  log,
                ]),
                builder: (_, _) {
                  final connected = log.connected;
                  final scope = auth.signedIn.value ? auth.accountScope : null;
                  final profile = scope == null
                      ? null
                      : LocalProfileRepository(auth: auth).cached(scope);
                  final username = auth.signedIn.value ? auth.username : null;
                  final account =
                      profile?.nameFor(username) ?? username ?? '未登录';
                  final roomId =
                      (auth.signedIn.value ? auth.room.value?.id : null) ??
                      '未加入房间';
                  final roomName = username != null && account != username
                      ? '@$username · $roomId'
                      : roomId;
                  return Row(
                    children: [
                      DecoratedAvatarFrame(
                        radius: 22,
                        child: UserAvatar(
                          displayName: account,
                          serverOrigin: auth.adminPage,
                          avatarUrl: profile?.avatarUrl,
                          palette: profile?.avatarPalette ?? 0,
                          glyph: profile?.avatarGlyph ?? 0,
                          size: 44,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              account,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              roomName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        connected
                            ? Icons.cloud_done_outlined
                            : auth.recovering.value
                            ? Icons.sync_rounded
                            : Icons.cloud_off_outlined,
                        color: connected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        if (keepAlive.supported)
          ValueListenableBuilder<KeepAliveStatus>(
            valueListenable: keepAlive.status,
            builder: (_, status, _) => _backgroundSettings(status),
          ),
        _SettingsGroup(
          title: '播放设置',
          rows: [
            LiquidSwitchTile(
              leading: const Icon(Icons.play_circle_outline),
              title: const Text('自动续播'),
              subtitle: const Text('重新选片时从上次观看位置开始'),
              value: resume ?? false,
              onChanged: resume == null
                  ? null
                  : (value) async {
                      try {
                        if (widget.scope != auth.accountScope ||
                            !await PlaybackPreferences(widget.scope!)
                                .save(value)) {
                          throw StateError('save');
                        }
                        if (mounted) setState(() => resume = value);
                      } catch (_) {
                        notice('设置未保存');
                      }
                    },
            ),
            ListTile(
              leading: const Icon(Icons.skip_next_rounded),
              title: const Text('自动播放下一集'),
              subtitle: const Text('当前版本默认开启'),
              trailing: const Icon(Icons.check_circle_outline_rounded),
            ),
            ListTile(
              leading: const Icon(Icons.picture_in_picture_alt_rounded),
              title: const Text('后台播放与画中画'),
              subtitle: const Text('播放页内可使用，更多选项即将支持'),
              trailing: const Text('已支持'),
            ),
          ],
        ),
        _SettingsGroup(
          title: '房间设置',
          rows: [
            ListTile(
              leading: const Icon(Icons.meeting_room_outlined),
              title: const Text('当前房间'),
              subtitle: Text(widget.room?.id ?? '尚未加入房间'),
            ),
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: const Text('房间成员与权限'),
              subtitle: const Text('在房间页查看成员和房主权限'),
              trailing: const Text('房间页'),
            ),
          ],
        ),
        if (_eligibleAdmin != null && _eligibleAdmin == _adminMonitor.current)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: _SettingsCard(
              rows: [
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: const Text('服务器管理后台'),
                  subtitle: const Text('账号审批、房间管理与邀请码'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openAdminConsole,
                ),
              ],
            ),
          ),
        _SettingsGroup(
          title: '连接与缓存',
          rows: [
            ListenableBuilder(
              listenable: Listenable.merge([log, auth.recovering]),
              builder: (_, _) => ListTile(
                leading: const Icon(Icons.network_check_rounded),
                title: const Text('网络诊断'),
                subtitle: Text(
                  log.connected
                      ? '服务器已连接'
                      : auth.recovering.value
                      ? '正在恢复连接'
                      : '未连接',
                ),
                trailing: auth.recovering.value
                    ? TextButton(
                        onPressed: auth.retryNow,
                        child: const Text('立即重试'),
                      )
                    : null,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.support_agent_outlined),
              title: const Text('远程诊断'),
              subtitle: const Text('仅在你点击后上传最近的脱敏日志，生成一次性诊断码'),
              onTap: () async {
                try {
                  final code = await RemoteDiagnostics.upload(auth);
                  await Clipboard.setData(ClipboardData(text: code));
                  if (mounted) notice('诊断码已自动复制：$code（30 分钟内有效）');
                } catch (error) {
                  if (mounted) notice(RemoteDiagnostics.failureMessage(error));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.sync_rounded),
              title: const Text('后台保持连接'),
              subtitle: const Text('登录后使用 Android 前台服务自动恢复房间连接'),
              trailing: Icon(
                auth.signedIn.value
                    ? Icons.check_circle_rounded
                    : Icons.info_outline,
                color: auth.signedIn.value
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.outline,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('清除片源缓存'),
              subtitle: Text(widget.room == null ? '加入房间后可清理' : '仅清理当前房间的网盘列表'),
              onTap: widget.room == null ? null : clear,
            ),
          ],
        ),
        _SettingsGroup(
          title: '帮助与反馈',
          rows: [
            ListTile(
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('提交问题'),
              subtitle: const Text('按 Issue 格式填写问题并提交到项目反馈区'),
              onTap: _openIssueComposer,
            ),
            ListTile(
              leading: const Icon(Icons.inbox_outlined),
              title: const Text('我的反馈'),
              subtitle: const Text('查看问题处理状态和管理员回复'),
              onTap: _openFeedbackList,
            ),
          ],
        ),
        _SettingsGroup(
          title: '弹幕设置',
          rows: [
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: const Text('弹幕源设置'),
              subtitle: ListenableBuilder(
                listenable: Listenable.merge([
                  auth.danmakuBiliBiliSource,
                  auth.danmakuGamerSource,
                  auth.danmakuDanDanSource,
                ]),
                builder: (_, __) => Text(
                  [
                        if (auth.danmakuBiliBiliSource.value) 'BiliBili',
                        if (auth.danmakuGamerSource.value) 'Gamer',
                        if (auth.danmakuDanDanSource.value) '弹弹play',
                      ].join('、').isEmpty
                      ? '未启用'
                      : [
                          if (auth.danmakuBiliBiliSource.value) 'BiliBili',
                          if (auth.danmakuGamerSource.value) 'Gamer',
                          if (auth.danmakuDanDanSource.value) '弹弹play',
                        ].join('、'),
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showGlassSheet<void>(
                context: context,
                builder: (context) => StatefulBuilder(
                  builder: (context, setModalState) => SafeArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('播放页内可手动搜索切换番剧与分集。'),
                          const SizedBox(height: 12),
                          _SettingsCard(
                            separatorIndent: 16,
                            rows: [
                              for (final entry in [
                                (
                                  'BiliBili',
                                  auth.danmakuBiliBiliSource,
                                  'danmakuBiliBiliSource',
                                ),
                                (
                                  'Gamer',
                                  auth.danmakuGamerSource,
                                  'danmakuGamerSource',
                                ),
                                (
                                  '弹弹play',
                                  auth.danmakuDanDanSource,
                                  'danmakuDanDanSource',
                                ),
                              ])
                                LiquidSwitchTile(
                                  title: Text(entry.$1),
                                  value: entry.$2.value,
                                  onChanged: (value) async {
                                    entry.$2.value = value;
                                    await _saveBool(entry.$3, value);
                                    if (context.mounted) setModalState(() {});
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: auth.danmakuEnabled,
              builder: (_, enabled, __) => LiquidSwitchTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('显示视频弹幕'),
                subtitle: const Text('聊天室消息不受此开关影响'),
                value: enabled,
                onChanged: (value) {
                  auth.danmakuEnabled.value = value;
                  unawaited(_saveBool('danmakuEnabled', value));
                },
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: auth.danmakuFollowSpeed,
              builder: (_, enabled, __) => LiquidSwitchTile(
                leading: const Icon(Icons.speed_rounded),
                title: const Text('弹幕跟随倍速'),
                subtitle: const Text('播放速度变化时同步调整弹幕速度'),
                value: enabled,
                onChanged: (value) {
                  auth.danmakuFollowSpeed.value = value;
                  unawaited(_saveBool('danmakuFollowSpeed', value));
                },
              ),
            ),
          ],
        ),
        _SettingsGroup(
          title: '主题与显示',
          rows: [
            ListTile(
              leading: const Icon(Icons.brightness_6_outlined),
              title: const Text('主题模式'),
              subtitle: const Text('跟随系统、浅色或深色主题'),
              trailing: ValueListenableBuilder<ThemeMode>(
                valueListenable: auth.themeMode,
                builder: (_, mode, __) => Text(switch (mode) {
                  ThemeMode.light => '浅色模式',
                  ThemeMode.dark => '深色模式',
                  _ => '跟随系统',
                }),
              ),
              onTap: () async {
                final selected = await showGlassSheet<ThemeMode>(
                  context: context,
                  builder: (context) => SafeArea(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final entry in const [
                            (ThemeMode.system, '跟随系统'),
                            (ThemeMode.light, '浅色模式'),
                            (ThemeMode.dark, '深色模式'),
                          ])
                            ListTile(
                              title: Text(entry.$2),
                              trailing: auth.themeMode.value == entry.$1
                                  ? const Icon(Icons.check)
                                  : null,
                              onTap: () => Navigator.pop(context, entry.$1),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
                if (selected != null) {
                  try {
                    await auth.setThemeMode(selected);
                  } catch (_) {
                    notice('设置未保存');
                  }
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.fullscreen_rounded),
              title: const Text('全屏显示'),
              subtitle: const Text('全屏播放时隐藏系统状态栏'),
              trailing: const Icon(Icons.check_circle_outline_rounded),
            ),
          ],
        ),
        _SettingsGroup(
          title: '资料设置',
          rows: [
            LiquidSwitchTile(
              leading: const Icon(Icons.movie_outlined),
              title: const Text('自动补充影视资料'),
              subtitle: const Text('按需用作品片名向豆瓣查询，结果仅保存在本机'),
              value: LocalMetadata.automatic,
              onChanged: (value) async {
                try {
                  await LocalMetadata.setAutomatic(value);
                  if (mounted) setState(() {});
                } catch (_) {
                  if (mounted) notice('设置未保存');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('清除本机影视资料'),
              subtitle: const Text('仅当前房间，保留图片、手动匹配、收藏和观看进度'),
              onTap: widget.room == null
                  ? null
                  : () async {
                      final scope = auth.cacheScope(widget.room!);
                      if (scope == null) return;
                      try {
                        await LocalMetadata.shared.clear(scope);
                        if (mounted) notice('已清除当前房间的影视资料');
                      } catch (_) {
                        if (mounted) notice('清除失败，请重试');
                      }
                    },
            ),
          ],
        ),
        _SettingsGroup(
          title: '关于',
          rows: [
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('星辰客户端'),
              subtitle: Text(version == '读取中' ? '版本信息读取中' : '版本 $version'),
            ),
            if (AppUpdate.supported) ...[
              LiquidSwitchTile(
                leading: const Icon(Icons.update_rounded),
                title: const Text('自动检查更新'),
                subtitle: const Text('仅在启动时检查，不自动下载安装'),
                value: _autoCheckUpdates ?? true,
                onChanged: _autoCheckUpdates == null || _savingUpdatePreference
                    ? null
                    : _setAutoCheckUpdates,
              ),
              ListTile(
                leading: const Icon(Icons.system_update_alt_rounded),
                title: const Text('检查更新'),
                onTap: () => showAppUpdateDialog(context),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 7),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          _SettingsCard(rows: rows),
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.rows, this.separatorIndent = 56});

  final List<Widget> rows;
  final double separatorIndent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final highContrast = MediaQuery.highContrastOf(context);
    final dark = colors.brightness == Brightness.dark;
    final line = colors.outlineVariant.withValues(
      alpha: highContrast ? 1 : .65,
    );
    final data = ThemePackScope.resolve(context).data;
    return Material(
      color: data.cardFill(dark ? colors.surfaceContainer : colors.surface),
      shape: RoundedRectangleBorder(
        borderRadius: data.radiusForCard(20),
        side: data.cardSide(BorderSide(color: line, width: .5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTileTheme(
        data: ListTileTheme.of(context).copyWith(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 2,
          ),
          minLeadingWidth: 24,
          horizontalTitleGap: 16,
          iconColor: colors.onSurfaceVariant,
          titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w500,
          ),
          subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.35,
          ),
        ),
        child: Column(
          children: [
            for (final (index, row) in rows.indexed) ...[
              if (index > 0)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: separatorIndent,
                    end: 16,
                  ),
                  child: Divider(height: .5, thickness: .5, color: line),
                ),
              row,
            ],
          ],
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth_service.dart';
import 'drive_cache.dart';
import 'room.dart';
import 'local_metadata.dart';
import 'remote_diagnostics.dart';

class PlaybackPreferences {
  PlaybackPreferences(this.scope);
  final String scope;
  String get key => 'play.resume.$scope';
  Future<bool> read() async =>
      (await SharedPreferences.getInstance()).getBool(key) ?? true;
  Future<bool> save(bool enabled) async =>
      (await SharedPreferences.getInstance()).setBool(key, enabled);
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.scope, required this.room});
  final String? scope;
  final Room? room;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final auth = AuthService.instance;
  final log = NetworkLogController.instance;
  bool? resume;
  String version = '读取中';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      if (widget.scope != null) {
        final value = await PlaybackPreferences(widget.scope!).read();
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

  Future<void> clear() async {
    final room = widget.room!;
    final scope = auth.cacheScope(room);
    if (scope == null || widget.scope != auth.accountScope) return;
    try {
      await DriveCache.clearRoom(scope, room.id);
      notice('已清除当前房间片源缓存');
    } catch (_) {
      notice('清除失败，请重试');
    }
  }

  Future<void> _saveBool(String key, bool value) async {
    await (await SharedPreferences.getInstance()).setBool(key, value);
  }

  Future<void> _openIssueComposer() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final steps = TextEditingController();
    try {
      final submitted = await showDialog<bool>(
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
      final uri = Uri.https(
        'github.com',
        '/Xinzhikab/xingchen-app/issues/new',
        {'title': cleanTitle, 'body': body.toString(), 'labels': 'bug'},
      );
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        notice('无法打开 Issue 提交页');
      }
    } finally {
      title.dispose();
      description.dispose();
      steps.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _sectionTitle('播放设置'),
        SwitchListTile(
          title: const Text('自动续播'),
          subtitle: const Text('重新选片时从上次观看位置开始'),
          value: resume ?? false,
          onChanged: resume == null
              ? null
              : (value) async {
                  try {
                    if (widget.scope != auth.accountScope ||
                        !await PlaybackPreferences(widget.scope!).save(value)) {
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
        _sectionTitle('房间设置'),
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
        _sectionTitle('连接与缓存'),
        ListenableBuilder(
          listenable: Listenable.merge([log, auth.recovering]),
          builder: (_, _) => ListTile(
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
            } catch (_) {
              if (mounted) notice('远程诊断服务暂不可用');
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('提交问题'),
          subtitle: const Text('按 Issue 格式填写问题并提交到项目反馈区'),
          onTap: _openIssueComposer,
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
        _sectionTitle('弹幕设置'),
        ListTile(
          leading: const Icon(Icons.subtitles_outlined),
          title: const Text('弹幕源设置'),
          subtitle: const Text('播放页中打开弹幕源，支持自动匹配和手动选择'),
          trailing: const Text('播放页'),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: auth.danmakuEnabled,
          builder: (_, enabled, __) => SwitchListTile(
            title: const Text('显示视频弹幕'),
            subtitle: const Text('聊天室消息不受此开关影响'),
            value: enabled,
            onChanged: (value) {
              auth.danmakuEnabled.value = value;
              unawaited(_saveBool('danmakuEnabled', value));
            },
          ),
        ),
        _sectionTitle('主题与显示'),
        ListTile(
          leading: const Icon(Icons.brightness_6_outlined),
          title: const Text('主题模式'),
          subtitle: const Text('跟随系统（浅色 / 深色主题即将支持）'),
          trailing: const Text('跟随系统'),
        ),
        ListTile(
          leading: const Icon(Icons.fullscreen_rounded),
          title: const Text('全屏显示'),
          subtitle: const Text('全屏播放时隐藏系统状态栏'),
          trailing: const Icon(Icons.check_circle_outline_rounded),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: auth.danmakuFollowSpeed,
          builder: (_, enabled, __) => SwitchListTile(
            title: const Text('弹幕跟随倍速'),
            subtitle: const Text('播放速度变化时同步调整弹幕速度'),
            value: enabled,
            onChanged: (value) {
              auth.danmakuFollowSpeed.value = value;
              unawaited(_saveBool('danmakuFollowSpeed', value));
            },
          ),
        ),
        ListTile(
          title: const Text('清除片源缓存'),
          subtitle: Text(widget.room == null ? '加入房间后可清理' : '仅清理当前房间的网盘列表'),
          onTap: widget.room == null ? null : clear,
        ),
        ListTile(title: const Text('应用版本'), subtitle: Text(version)),
        _sectionTitle('资料设置'),
        SwitchListTile(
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
        _sectionTitle('关于'),
        ListTile(
          leading: const Icon(Icons.info_outline_rounded),
          title: const Text('星辰客户端'),
          subtitle: Text(version == '读取中' ? '版本信息读取中' : '版本 $version'),
        ),
      ],
    ),
  );

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

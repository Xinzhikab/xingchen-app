import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'drive_cache.dart';
import 'room.dart';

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
      final prefs = await SharedPreferences.getInstance();
      for (final owner in [true, false]) {
        if (!await prefs.remove(DriveCache(scope, room.id, owner).key)) {
          throw StateError('cache');
        }
      }
      notice('已清除当前房间片源缓存');
    } catch (_) {
      notice('清除失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      children: [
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
          title: const Text('清除片源缓存'),
          subtitle: Text(widget.room == null ? '加入房间后可清理' : '仅清理当前房间的网盘列表'),
          onTap: widget.room == null ? null : clear,
        ),
        ListTile(title: const Text('应用版本'), subtitle: Text(version)),
      ],
    ),
  );
}

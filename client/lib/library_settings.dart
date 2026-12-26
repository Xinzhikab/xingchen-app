import 'package:material_ui/material_ui.dart';

import 'library_entry.dart';

class LibrarySettings extends StatefulWidget {
  const LibrarySettings({
    super.key,
    required this.resource,
    required this.call,
  });
  final Map resource;
  final Future<Map> Function(Map<String, dynamic>) call;
  @override
  State<LibrarySettings> createState() => _LibrarySettingsState();
}

class _LibrarySettingsState extends State<LibrarySettings> {
  late final priority = TextEditingController(
    text: (widget.resource['priority'] ?? 0).toString(),
  );
  late final delay = TextEditingController(
    text: (widget.resource['delayMs'] ?? 0).toString(),
  );
  bool busy = false;
  String? message;
  @override
  void dispose() {
    priority.dispose();
    delay.dispose();
    super.dispose();
  }

  Future<void> apply(bool remove) async {
    final p = int.tryParse(priority.text), ms = int.tryParse(delay.text);
    if (!remove &&
        (p == null || p < 0 || p > 100 || ms == null || ms.abs() > 600000)) {
      setState(() => message = '优先级 0–100，偏移最多正负 600000 毫秒');
      return;
    }
    setState(() => busy = true);
    try {
      final r = await widget.call(
        remove
            ? {'action': 'workRemove', 'work': widget.resource['work']}
            : {
                'action': 'tune',
                'resourceId': widget.resource['id'],
                'priority': p,
                'delayMs': ms,
              },
      );
      if (!mounted) return;
      if (r['success'] == true) {
        Navigator.pop(context, true);
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        busy = false;
        message = '操作失败，请刷新片库并检查权限。';
      });
    }
  }

  bool removing = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(removing ? '移出本房片库？' : LibraryEntry.fileName(widget.resource)),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (removing)
            const Text('将隐藏整部作品及全部版本，停止本房正在播放的该作品。保留源文件和个人记录。')
          else ...[
            TextField(
              controller: priority,
              decoration: const InputDecoration(labelText: '优先级（越大越优先）'),
            ),
            TextField(
              controller: delay,
              decoration: const InputDecoration(
                labelText: '时间偏移（毫秒）',
                helperText: '正值跳过片头，负值延后播放',
              ),
            ),
            TextButton(
              onPressed: busy ? null : () => setState(() => removing = true),
              child: const Text('移出本房片库'),
            ),
          ],
          if (message != null) Text(message!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: busy ? null : () => apply(removing),
        child: Text(removing ? '确认移出' : '保存'),
      ),
    ],
  );
}

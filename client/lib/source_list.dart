import 'package:material_ui/material_ui.dart';

import 'ui/liquid_glass/controls.dart';
import 'theme_pack/theme_pack_widgets.dart';

const _blue = Color(0xff3163ce);
Widget box(List<Widget> rows) => Material(
  borderRadius: BorderRadius.circular(21),
  clipBehavior: Clip.antiAlias,
  child: Column(children: rows),
);
const _cloudBlue = Color(0xff4a88ff);

Widget get cloud => Container(
  width: 50,
  height: 50,
  decoration: BoxDecoration(
    gradient: const LinearGradient(
      colors: [Color(0xff83caff), _blue],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    borderRadius: BorderRadius.circular(17),
  ),
  child: const Icon(Icons.cloud_rounded, color: Colors.white, size: 31),
);
Widget _badge(IconData icon, Color color) => Container(
  width: 48,
  height: 48,
  decoration: BoxDecoration(
    color: color.withValues(alpha: .11),
    borderRadius: BorderRadius.circular(16),
  ),
  child: Icon(icon, color: color, size: 26),
);

Widget sourceRow(
  Widget icon,
  String name,
  String caption,
  String status,
  VoidCallback open,
) => Builder(
  builder: (context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      leading: icon,
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(caption, style: TextStyle(fontSize: 12, color: muted)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            status,
            style: TextStyle(
              fontSize: 12,
              color: status == '已停用' || status == '未登录'
                  ? muted
                  : Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xff72dfc1)
                  : const Color(0xff087762),
            ),
          ),
          Icon(Icons.chevron_right, color: muted, size: 20),
        ],
      ),
      onTap: open,
    );
  },
);

Widget sourceIcon(String s) => switch (s) {
  '网盘' || '夸克网盘' => _badge(Icons.cloud_rounded, _cloudBlue),
  '哔哩哔哩' => _badge(Icons.smart_display_rounded, const Color(0xfffb7299)),
  '抖音' => _badge(Icons.music_note_rounded, const Color(0xff161616)),
  'UC 网盘' => _badge(Icons.cloud_rounded, const Color(0xffec761b)),
  '天翼云盘' ||
  '115 网盘' ||
  '115' => _badge(Icons.cloud_rounded, const Color(0xff138e89)),
  'Kazumi' || 'TVBox' => _badge(Icons.auto_awesome, const Color(0xff7550c5)),
  _ => _badge(Icons.live_tv, const Color(0xffcf4069)),
};

Widget sourceList(List<Widget> rows, String role, {String? emptyHint}) =>
    Column(
      children: [
        Row(
          children: [
            Expanded(child: Text('当前房间 · ${rows.length} 个片源')),
            Text(role),
          ],
        ),
        const SizedBox(height: 12),
        box([
          if (rows.isEmpty && emptyHint != null)
            const ThemePackEmptyIllustration(fallback: SizedBox.shrink()),
          if (rows.isEmpty && emptyHint != null)
            ListTile(title: const Text('还没有片源'), subtitle: Text(emptyHint)),
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 76),
            row,
          ],
        ]),
      ],
    );

Widget addSourceButton(void Function(BuildContext)? onTap) => Builder(
  builder: (context) => IconButton.filled(
    tooltip: '添加片源',
    onPressed: onTap == null ? null : () => onTap(context),
    style: IconButton.styleFrom(
      backgroundColor: _blue,
      foregroundColor: Colors.white,
    ),
    icon: const Icon(Icons.add),
  ),
);

Future<String?> showSourceMenu(
  BuildContext anchor, {
  required bool network,
  required bool live,
  bool party = false,
  bool drive = true,
  bool networkGroups = true,
  Map<String, List<String>>? preview,
}) {
  return showGlassPopupMenu<String>(
    context: anchor,
    builder: (context) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      Widget item(
        String value,
        String title,
        Widget icon,
        String subtitle,
        bool enabled,
      ) => ListTile(
        leading: icon,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          preview?[title]?.join('、') ?? subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        enabled: enabled,
        trailing: enabled
            ? Icon(
                Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant,
                size: 20,
              )
            : null,
        onTap: enabled ? () => Navigator.pop(context, value) : null,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
            child: Text(
              '添加片源',
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Divider(
            indent: 18,
            endIndent: 18,
            color: colors.outline.withValues(alpha: .20),
            thickness: .6,
          ),
          item(
            'drive',
            '网盘',
            sourceIcon('网盘'),
            'OpenList · 夸克 / 115 网盘',
            drive,
          ),
          item(
            'network',
            networkGroups ? '网络片源分组' : '网络',
            sourceIcon('Kazumi'),
            networkGroups
                ? (network ? '房间共享分组 · 导入 Kazumi 规则' : '仅房主或管理员可管理')
                : network
                ? '前往片库搜索'
                : '当前房间未开放网络片源',
            network,
          ),
          item(
            'live',
            '直播',
            sourceIcon('直播'),
            party
                ? 'SimpleLive · IPTV'
                : live
                ? '查看房间频道'
                : '当前房间暂无直播频道',
            live || party,
          ),
          if (party)
            item(
              'bili',
              'B站视频一起看',
              sourceIcon('哔哩哔哩'),
              '搜索视频 · 扫码登录解锁原画',
              true,
            ),
        ],
      );
    },
  );
}

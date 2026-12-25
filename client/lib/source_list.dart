import 'package:material_ui/material_ui.dart';

const _blue = Color(0xff3163ce);
const _muted = Color(0xff526783);
Widget box(List<Widget> rows) => Material(
  color: Colors.white,
  borderRadius: BorderRadius.circular(21),
  clipBehavior: Clip.antiAlias,
  child: Column(children: rows),
);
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
) => ListTile(
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  leading: icon,
  title: Text(
    name,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontWeight: FontWeight.w600),
  ),
  subtitle: Text(caption, style: const TextStyle(fontSize: 12, color: _muted)),
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        status,
        style: TextStyle(
          fontSize: 12,
          color: status == '已停用' ? _muted : const Color(0xff087762),
        ),
      ),
      const Icon(Icons.chevron_right, color: _muted, size: 20),
    ],
  ),
  onTap: open,
);

Widget sourceIcon(String s) => switch (s) {
  '夸克网盘' => cloud,
  'UC 网盘' => _badge(Icons.cloud_rounded, const Color(0xffec761b)),
  '天翼云盘' || '115 网盘' => _badge(Icons.cloud_rounded, const Color(0xff138e89)),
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
            ListTile(title: const Text('还没有片源'), subtitle: Text(emptyHint)),
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 76),
            row,
          ],
        ]),
      ],
    );

Widget roomChip(String text, {VoidCallback? onTap}) => Expanded(
  child: Align(
    alignment: Alignment.centerRight,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        backgroundColor: Colors.white,
        disabledForegroundColor: _muted,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.circle, size: 8, color: Color(0xff188365)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (onTap != null) const Icon(Icons.keyboard_arrow_down, size: 16),
        ],
      ),
    ),
  ),
);
Widget addSourceButton(VoidCallback? onTap) => IconButton.filled(
  tooltip: '添加片源',
  onPressed: onTap,
  style: IconButton.styleFrom(backgroundColor: _blue),
  icon: const Icon(Icons.add),
);

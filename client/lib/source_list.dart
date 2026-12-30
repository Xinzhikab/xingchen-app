import 'package:material_ui/material_ui.dart';

import 'ui/liquid_glass/surfaces.dart';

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
              color: status == '已停用'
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
  Map<String, List<String>>? preview,
}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(Offset.zero);
  final right = MediaQuery.sizeOf(anchor).width - origin.dx - box.size.width;
  return showGeneralDialog<String>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    barrierColor: Colors.black26,
    transitionDuration: MediaQuery.disableAnimationsOf(anchor)
        ? Duration.zero
        : const Duration(milliseconds: 140),
    pageBuilder: (context, _, _) {
      final size = MediaQuery.sizeOf(context);
      final padding = MediaQuery.paddingOf(context);
      Widget item(
        String value,
        String title,
        Widget icon,
        String subtitle,
        bool enabled,
      ) => ListTile(
        leading: icon,
        title: Text(title),
        subtitle: Text(preview?[title]?.join('、') ?? subtitle),
        enabled: enabled,
        trailing: enabled ? const Icon(Icons.chevron_right) : null,
        onTap: enabled ? () => Navigator.pop(context, value) : null,
      );
      return SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.only(
              top: (origin.dy - padding.top).clamp(0, size.height * .2),
              right: (right - padding.right).clamp(8, 32),
              left: 8,
              bottom: 8,
            ),
            child: SizedBox(
              width: 330,
              child: GlassPopup(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
                        child: Text(
                          '添加片源',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      item(
                        'drive',
                        '网盘',
                        sourceIcon('网盘'),
                        'OpenList · 夸克网盘',
                        drive,
                      ),
                      item(
                        'network',
                        '网络',
                        sourceIcon('Kazumi'),
                        network ? '前往片库搜索' : '当前房间未开放网络片源',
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
                          _badge(
                            Icons.smart_display_rounded,
                            const Color(0xfffb7299),
                          ),
                          '搜索视频 · 扫码登录解锁原画',
                          true,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

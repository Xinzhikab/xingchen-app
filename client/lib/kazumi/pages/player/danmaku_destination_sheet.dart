import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/adaptive_bottom_sheet.dart';

enum DanmakuDestination { chatRoom, remoteDanmaku }

Future<DanmakuDestination?> showDanmakuDestinationSheet(BuildContext context) {
  return showAdaptiveBottomSheet<DanmakuDestination>(
    context: context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('聊天室发送')),
        ListTile(
          leading: const Icon(Icons.groups_rounded),
          title: const Text('聊天室'),
          onTap: () => Navigator.of(context).pop(DanmakuDestination.chatRoom),
        ),
      ],
    ),
  );
}

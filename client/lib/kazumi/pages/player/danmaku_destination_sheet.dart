import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';

enum DanmakuDestination { chatRoom, remoteDanmaku }

Future<DanmakuDestination?> showDanmakuDestinationSheet(BuildContext context) {
  return PlayerSheet.destination.show<DanmakuDestination>(
    context,
    builder: (context) => PlayerSheetBody(
      header: MaterialBottomSheetHeader(
        title: '发送目标',
        onClose: () => KazumiDialog.dismiss(context: context),
      ),
      children: [
        ContentSection.group(
          title: '聊天室发送',
          children: [
            ListTile(
              leading: const Icon(Icons.groups_rounded),
              title: const Text('聊天室'),
              onTap: () => KazumiDialog.dismiss(
                context: context,
                popWith: DanmakuDestination.chatRoom,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

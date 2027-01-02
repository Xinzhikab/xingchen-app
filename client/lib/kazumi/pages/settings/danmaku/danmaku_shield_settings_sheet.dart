import 'package:material_ui/material_ui.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/pages/my/my_controller.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_shield_editor.dart';

class DanmakuShieldSettingsSheet extends StatelessWidget {
  const DanmakuShieldSettingsSheet({
    super.key,
    this.controller,
    this.onBack,
    this.onClose,
  });

  final MyController? controller;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: Column(
      children: [
        MaterialBottomSheetHeader(
          title: '屏蔽规则',
          leading: onBack == null ? null : BackButton(onPressed: onBack),
          onClose: onClose ?? Navigator.of(context).pop,
        ),
        Expanded(
          child: DanmakuShieldEditor(
            controller: controller ?? inject<MyController>(),
          ),
        ),
      ],
    ),
  );
}

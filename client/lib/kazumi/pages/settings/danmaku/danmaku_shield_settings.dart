import 'package:material_ui/material_ui.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:xingchen/kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:xingchen/kazumi/pages/my/my_controller.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_shield_editor.dart';

class DanmakuShieldSettings extends StatelessWidget {
  const DanmakuShieldSettings({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
        title: const Text('屏蔽规则'),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: DanmakuShieldEditor(
              controller: inject<MyController>(),
              padding: const EdgeInsets.all(16),
            ),
          ),
        ),
      );
}

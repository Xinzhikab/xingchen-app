import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'site_notice.dart';

/// 通知偏好独立展示；未接入收件箱时不把聊天或公告冒充通知记录。
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppSession.I,
    builder: (context, _) {
      final session = AppSession.I;
      return Scaffold(
        backgroundColor: P.bg,
        appBar: AppBar(title: const Text('通知')),
        body: ListView(
          padding: const EdgeInsets.all(P.pageH),
          children: [
            SiteNoticePanel(server: session.baseUrl, fetch: session.fetchPublicConfig, hideWhenEmpty: false,
              liveNotice: session.siteNotice, liveMaintenance: session.maintenance),
            AppGroupedSection(title: '通知偏好', children: [
              ListTile(
                title: const Text('消息弹窗'),
                subtitle: const Text('新聊天与弹幕的顶部提示'),
                trailing: AppSwitch(
                  value: session.notifyPopups,
                  onChanged: session.setNotifyPopups,
                ),
              ),
            ]),
            const SizedBox(height: 20),
            AppSquircleCard(
              padding: const EdgeInsets.all(20),
              child: Text('通知记录暂未接入', style: T2.caption),
            ),
          ],
        ),
      );
    },
  );
}

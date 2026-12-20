import 'package:flutter/material.dart';

import '../session.dart';
import 'admin_console.dart';
import 'admin.dart';
import 'growth.dart';
import 'room_management.dart';

Object currentQuickwinScope(AppSession s) => (
  s.baseUrl,
  s.me['username'],
  s.roomState['id'] ?? s.roomState['roomId'],
  s.roomGeneration,
);

bool canManageCurrentRoom(AppSession s) {
  final username = (s.me['username'] ?? '').toString();
  return (s.roomModerationEnabled ||
          !s.roomEventEnvelopeEnabled && s.isRoomOwner) &&
      username.isNotEmpty &&
      s.me['guest'] != true &&
      (s.isRoomOwner ||
          s.users.any(
            (u) =>
                u['username'] == username &&
                (u['isRoomAdmin'] == true || u['isOwner'] == true),
          ));
}

Future<void> openRoomManagement(BuildContext context) async {
  final s = AppSession.I;
  if (!s.roomEventEnvelopeEnabled && s.isRoomOwner) {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AdminScreen()));
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: s,
        builder: (_, _) => RoomManagementPage(
          scope: currentQuickwinScope(s),
          enabled: s.roomModerationEnabled && s.me['guest'] != true,
          username: (s.me['username'] ?? '').toString(),
          room: s.roomState,
          users: s.users,
          action: s.moderateRoom,
        ),
      ),
    ),
  );
}

Future<void> openGrowth(BuildContext context) async {
  final s = AppSession.I;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: s,
        builder: (_, _) => GrowthPage(
          scope: currentQuickwinScope(s),
          enabled: s.growthEnabled,
          action: s.growth,
        ),
      ),
    ),
  );
}

Future<void> openSiteAdmin(BuildContext context) async {
  final s = AppSession.I;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: s,
        builder: (_, _) =>
            AdminConsolePage(admin: s.adminSession, server: s.baseUrl),
      ),
    ),
  );
}

import 'package:flutter/material.dart';

import '../session.dart';
import 'quickwin_routes.dart';
import 'room_drive.dart';

/// Keep the navigation target fixed, but never carry a form, QR code or
/// pending scan across authenticated socket memberships.
class RoomDriveRoute extends StatelessWidget {
  RoomDriveRoute(this.session, {super.key, this.drive, this.initialAction})
    : _openingMembership = (
        session.socket,
        session.socket?.id,
        session.roomGeneration,
        session.roomMembershipEpoch,
      ),
      _server = session.baseUrl,
      _username = session.me['username'],
      _room = session.roomState['id'] ?? session.roomState['roomId'],
      _owner = session.isRoomOwner;

  final Record _openingMembership;
  final AppSession session;
  final String? drive, initialAction;
  final String _server;
  final Object? _username, _room;
  final bool _owner;

  bool get _sameAccount =>
      session.baseUrl == _server && session.me['username'] == _username;

  bool get available =>
      _sameAccount &&
      session.connected &&
      session.roomGeneration != null &&
      _room != null &&
      (session.roomState['id'] ?? session.roomState['roomId']) == _room &&
      session.isRoomOwner == _owner &&
      session.sourceV2Enabled &&
      session.roomState['capabilities']?['drivePairing'] == true &&
      canManageCurrentRoom(session);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      if (!available) {
        final reconnecting =
            _sameAccount &&
            (!session.connected || session.roomGeneration == null);
        return Scaffold(
          appBar: AppBar(title: const Text('房间网盘')),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  !reconnecting
                      ? '房间或权限已变化，请返回片源页'
                      : session.sessionExpired
                      ? '登录已失效，请返回首页重新登录'
                      : session.serverDisconnected
                      ? '服务器已断开连接，重新连接可能使其他设备下线'
                      : '连接中断，重新连接后将刷新网盘',
                ),
                if (reconnecting && !session.sessionExpired)
                  TextButton(
                    onPressed: session.reconnectManually,
                    child: const Text('重新连接'),
                  ),
                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('返回片源页'),
                ),
              ],
            ),
          ),
        );
      }
      final membership = (
        session.socket,
        session.socket?.id,
        session.roomGeneration,
        session.roomMembershipEpoch,
      );
      bool valid() =>
          available &&
          membership ==
              (
                session.socket,
                session.socket?.id,
                session.roomGeneration,
                session.roomMembershipEpoch,
              );
      return RoomDrivePage(
        key: ValueKey(membership),
        session: session,
        owner: _owner,
        drive: drive,
        initialAction: membership == _openingMembership ? initialAction : null,
        valid: valid,
        tmdbCall: _owner ? session.tmdbKeyAccess() : null,
        call: (body) => valid()
            ? session.sourceV2Post('room-drive', body: body)
            : Future.value({'success': false, 'code': 'STALE_REQUEST'}),
      );
    },
  );
}

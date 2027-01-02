import '../auth_service.dart';
import '../party_source.dart';
import '../room.dart';
import 'network_playback_session.dart';

/// A room event can precede the command ACK and replace the old player. Record
/// inside its synchronous confirmation notification so the new player sees the
/// context on its first build. Any intervening retirement is permanent.
Future<void> activateNetworkPlayback({
  required AuthService auth,
  required Room room,
  required PartySource target,
  required NetworkPlaybackSession session,
  required bool Function() isCurrent,
  required Future<void> Function(AuthService, Room, PartySource) player,
}) async {
  final scope = auth.cacheScope(room), account = auth.accountScope;
  var retired = false, recorded = false;
  void check() {
    if (retired || recorded) return;
    final active = auth.room.value;
    if (!isCurrent() ||
        scope == null ||
        account == null ||
        auth.accountScope != account ||
        auth.cacheScope(room) != scope ||
        auth.recovering.value ||
        !auth.signedIn.value ||
        active == null ||
        active.id != room.id ||
        active.data['generation'] != room.data['generation'] ||
        !auth.canControl(active)) {
      retired = true;
      return;
    }
    if (active.party?.descriptor == target.descriptor &&
        active.selection >= room.selection) {
      recorded = true;
      NetworkPlaybackRegistry.instance.record(session);
    } else if (active.selection != room.selection ||
        active.party?.descriptor != room.party?.descriptor) {
      retired = true;
    }
  }

  auth.room.addListener(check);
  auth.recovering.addListener(check);
  auth.signedIn.addListener(check);
  try {
    await player(auth, room, target);
    check();
  } finally {
    auth.room.removeListener(check);
    auth.recovering.removeListener(check);
    auth.signedIn.removeListener(check);
  }
}

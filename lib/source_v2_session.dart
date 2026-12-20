import 'session.dart';
import 'room_artwork_cache.dart';
import 'source_v2.dart';
import 'player/player_room_policy.dart';

/// 授权HTTP唯一复用会话层。此处不接触token、源站地址或个人请求头。
class SessionSourceV2Controller extends SourceV2Controller {
  SessionSourceV2Controller(this.session)
    : super(
        artworkCache: const RoomArtworkCache(),
        artworkAccount: () {
          final user = session.me['username'];
          final room = session.roomState['id'] ?? session.roomState['roomId'];
          if (user is! String ||
              room is! String ||
              session.me['guest'] == true) {
            return null;
          }
          return [session.baseUrl, user, room];
        },
        post: (action, body) => session.sourceV2Post(action, body: body),
        propose: (id, version) => session.proposeSelection(
          id,
          selectionVersion: version,
          operationId: session.newOperationId(),
        ),
      ) {
    session.addListener(_sync);
    _sync();
  }
  final AppSession session;
  @override
  bool get libraryActivity => session.me['guest'] != true &&
      session.roomState['capabilities']?['libraryActivity'] == true;
  @override
  bool get drivePairing =>
      session.roomState['capabilities']?['drivePairing'] == true;
  @override
  bool get manager =>
      owner ||
      session.users.any(
        (u) =>
            u['username'] == session.me['username'] && u['isRoomAdmin'] == true,
      );
  String? _lastToken;
  int _identityEpoch = 0;

  void _sync() {
    if (_lastToken != session.sessionToken) {
      _lastToken = session.sessionToken;
      _identityEpoch++;
    }
    bind(
      scope: (
        session.baseUrl,
        session.me['username'],
        session.roomState['id'] ?? session.roomState['roomId'],
        session.roomGeneration,
        session.roomMembershipEpoch,
        session.socket,
        session.socket?.id,
        session.connected,
        drivePairing,
        libraryActivity,
        _identityEpoch,
        session.users.any(
          (u) =>
              u['username'] == session.me['username'] &&
              u['isRoomAdmin'] == true,
        ),
      ),
      enabled:
          session.connected &&
          session.roomGeneration != null &&
          session.sourceV2Enabled,
      owner: session.isRoomOwner,
      canControl: session.myPermissions['control'] == true,
      selectionVoteEnabled: roomPlaybackCapability(
        session.roomEventEnvelopeEnabled,
        session.roomState,
        'selectionVote',
      ),
      selectionVersion: session.selectionVersion,
    );
  }

  @override
  void dispose() {
    session.removeListener(_sync);
    super.dispose();
  }
}

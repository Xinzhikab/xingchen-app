typedef VoiceSessionIdentity = ({
  String server, String account, String room, int socketGeneration,
  bool connected, int? generation, String? connectionId,
});

/// Local membership cancellation, shared by native callbacks and signaling.
class VoiceSessionScope {
  VoiceSessionIdentity? identity;
  int epoch = 0;

  bool update(VoiceSessionIdentity next) {
    if (identity == next) return false;
    identity = next;
    invalidate();
    return true;
  }

  void invalidate() => epoch++;

  bool get ready => identity != null && identity!.connected &&
      identity!.account.isNotEmpty && identity!.room.isNotEmpty;

  bool isCurrent(int captured, VoiceSessionIdentity live) =>
      ready && captured == epoch && identity == live;

  Future<T?> acquire<T>({
    required VoiceSessionIdentity Function() live,
    required Future<T> Function() create,
    required Future<void> Function(T) release,
  }) async {
    final captured = epoch;
    if (!isCurrent(captured, live())) return null;
    final resource = await create();
    if (isCurrent(captured, live())) return resource;
    await release(resource);
    return null;
  }

  Map<String, dynamic> get envelope => {
    if (identity != null) 'roomId': identity!.room,
    if (identity?.generation != null) 'generation': identity!.generation,
  };
}

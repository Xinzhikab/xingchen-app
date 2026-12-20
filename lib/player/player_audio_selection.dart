Future<bool> applyPlayerAudioSelection({
  required String trackId,
  required Set<String> availableIds,
  required bool Function() current,
  required Future<void> Function(String) apply,
}) async {
  if (!current() || !availableIds.contains(trackId)) return false;
  try {
    await apply(trackId);
    return current();
  } catch (_) {
    return false;
  }
}

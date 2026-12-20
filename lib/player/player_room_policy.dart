bool roomPlaybackCapability(
  bool negotiated,
  Map<String, dynamic> room,
  String capability,
) {
  final capabilities = room['capabilities'];
  return negotiated && capabilities is Map && capabilities[capability] == true;
}

String currentRoomCallPartner(
  Map<String, dynamic> room,
  List<Map<String, dynamic>> users,
  String me,
) {
  if (room['type'] != 'couple') return '';
  final names = users
      .map((u) => u['username'])
      .whereType<String>()
      .where((name) => name.isNotEmpty && name != me)
      .toSet();
  // A missing or ambiguous in-room partner falls back to the shared audio entry.
  return names.length == 1 ? names.single : '';
}

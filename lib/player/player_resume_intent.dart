/// A new-server resume intent can only propose an opaque candidate in its room.
bool isCurrentRoomResume(
  Map<String, dynamic> intent, {
  required String roomId,
  required int? generation,
}) =>
    roomId.isNotEmpty &&
    generation != null &&
    intent['roomId'] == roomId &&
    intent['generation'] is int &&
    intent['generation'] == generation &&
    intent['candidateId'] is String &&
    (intent['candidateId'] as String).isNotEmpty &&
    intent['selectionVersion'] is int &&
    (intent['selectionVersion'] as int) >= 0 &&
    !(intent['candidateId'] as String).contains(':') &&
    !(intent['candidateId'] as String).contains('/');

Future<Map<String, dynamic>> submitRoomResume({
  required Map<String, dynamic> intent,
  required String roomId,
  required int? generation,
  required bool Function() isCurrent,
  required Future<Map<String, dynamic>> Function(
    String candidateId,
    int version,
  )
  propose,
}) async {
  if (!isCurrent() ||
      !isCurrentRoomResume(intent, roomId: roomId, generation: generation)) {
    return {'success': false, 'code': 'STALE_REQUEST'};
  }
  Map<String, dynamic> result;
  try {
    result = await propose(
      intent['candidateId'] as String,
      intent['selectionVersion'] as int,
    );
  } catch (_) {
    result = {'success': false, 'code': 'REQUEST_FAILED'};
  }
  if (!isCurrent()) return {'success': false, 'code': 'STALE_REQUEST'};
  return result;
}

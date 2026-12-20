/// The room clock stays on the voted episode. Each device may use a different
/// authorized copy of that episode without changing the room's selection.
class SourceVersions {
  Object? _scope;
  String _selected = '';
  String current = '';
  List<Map<String, dynamic>> options = [];
  final failed = <String>{};
  final latency = <String, int>{};
  void bind(Object scope, String selected, List<Map<String, dynamic>> files) {
    if (_scope != scope || _selected != selected) {
      _scope = scope;
      _selected = selected;
      current = selected;
      failed.clear();
      latency.clear();
    }
    final item = files.where((f) => f['id'] == selected).firstOrNull;
    options = item == null || item['episodeId'] == null || item['work'] == null
        ? []
        : files
              .where(
                (f) =>
                    f['episodeId'] == item['episodeId'] &&
                    f['work'] == item['work'] &&
                    f['id'] is String,
              )
              .toList();
    if (!options.any((f) => f['id'] == current)) current = selected;
    options.sort((a, b) {
      if ((a['provider'] == 'openlist') != (b['provider'] == 'openlist')) {
        return a['provider'] == 'openlist' ? -1 : 1;
      }
      final priority = ((b['priority'] ?? 0) as int).compareTo(
        (a['priority'] ?? 0) as int,
      );
      if (priority != 0) return priority;
      final speed = (latency[a['id']] ?? 999999).compareTo(
        latency[b['id']] ?? 999999,
      );
      if (speed != 0) return speed;
      return (a['id'] as String).compareTo(b['id']);
    });
  }

  /// Never retain a playback grant or accept a result outside the voted episode.
  String? smartWinner(Map<String, dynamic> result) {
    final id = result['resourceId'];
    if (result['success'] != true ||
        id is! String ||
        !options.any((v) => v['id'] == id)) {
      return null;
    }
    if (result['probes'] case final List probes) {
      for (final probe in probes.whereType<Map>()) {
        final key = probe['resourceId'], ms = probe['latencyMs'];
        if (key is String &&
            ms is int &&
            ms >= 0 &&
            probe['available'] == true &&
            options.any((v) => v['id'] == key)) {
          latency[key] = ms;
        }
      }
    }
    return id;
  }

  bool choose(String id) {
    if (!options.any((f) => f['id'] == id)) return false;
    failed.clear();
    current = id;
    return true;
  }

  bool fallback() {
    if (options.length < 2) return false;
    failed.add(current);
    final next = options.where((e) => !failed.contains(e['id'])).firstOrNull;
    if (next == null) return false;
    current = next['id'];
    return true;
  }

  double get offset =>
      ((options.where((v) => v['id'] == current).firstOrNull?['delayMs'] ?? 0)
          as int) /
      1000;
  double toMedia(double room) => (room + offset).clamp(0.0, double.infinity);
  double toRoom(double media) => (media - offset).clamp(0.0, double.infinity);
}

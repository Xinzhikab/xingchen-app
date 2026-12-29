import 'package:flutter/foundation.dart';

import 'auth_service.dart';

/// Poster diagnostics contain only safe stages and short identifiers.
class ArtworkLog extends ChangeNotifier {
  ArtworkLog._();
  static final instance = ArtworkLog._();
  final _entries = <NetworkLogEntry>[];
  List<NetworkLogEntry> get entries => List.unmodifiable(_entries);
  int _generation = 0;
  int get generation => _generation;
  static String source(String value) {
    final uri = Uri.tryParse(value);
    if (uri?.host.isNotEmpty == true) return uri!.host;
    if (value.length > 24) return value.substring(0, 24);
    return value;
  }

  void add(String message, {NetworkLogLevel level = NetworkLogLevel.info}) {
    _entries.add(NetworkLogEntry(message, level));
    if (_entries.length > 120) _entries.removeAt(0);
    notifyListeners();
  }

  void clear() {
    _generation++;
    _entries.clear();
    notifyListeners();
  }
}

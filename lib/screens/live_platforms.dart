import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../live_service.dart';
import '../session.dart';
import '../widgets.dart';

/// Only controls the personal follow list. It never unbinds a room provider.
class LiveVisibility extends ChangeNotifier {
  LiveVisibility(this.session) {
    session.addListener(_sync);
    _sync();
  }
  final AppSession session;
  String? _key;
  int _generation = 0;
  bool busy = false, failed = false;
  Set<LivePlatform> hidden = const {};

  void _sync() {
    final name = session.me['username'],
        room = session.roomState['id'] ?? session.roomState['roomId'];
    final key =
        name is String &&
            name.isNotEmpty &&
            room != null &&
            session.me['guest'] != true
        ? 'live.hidden.v1.${jsonEncode([session.baseUrl, name, room])}'
        : null;
    if (key == _key) return;
    _key = key;
    hidden = const {};
    failed = false;
    busy = key != null;
    final id = ++_generation;
    notifyListeners();
    if (key != null) _read(key, id);
  }

  bool get editable => _key != null && !busy;
  Future<void> _read(String key, int id) async {
    try {
      final list =
          (await SharedPreferences.getInstance()).getStringList(key) ??
          const [];
      if (id == _generation) {
        hidden = Set.unmodifiable(
          list.map(LivePlatform.fromId).whereType<LivePlatform>(),
        );
      }
    } catch (_) {
      if (id == _generation) failed = true;
    } finally {
      if (id == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> show(LivePlatform platform, bool value) async {
    final key = _key;
    if (key == null || busy) return;
    final next = {...hidden};
    if (value) {
      next.remove(platform);
    } else {
      next.add(platform);
    }
    final id = ++_generation;
    busy = true;
    failed = false;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id != _generation) return;
      if (!await prefs.setStringList(key, next.map((e) => e.id).toList())) {
        throw StateError('write');
      }
      if (id == _generation) hidden = Set.unmodifiable(next);
    } catch (_) {
      if (id == _generation) failed = true;
    } finally {
      if (id == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    session.removeListener(_sync);
    super.dispose();
  }
}

class PersonalLivePlatforms extends StatefulWidget {
  const PersonalLivePlatforms({super.key});
  @override
  State<PersonalLivePlatforms> createState() => _PersonalPlatformsState();
}

class _PersonalPlatformsState extends State<PersonalLivePlatforms> {
  final visibility = LiveVisibility(AppSession.I);
  @override
  void dispose() {
    visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: visibility,
    builder: (_, _) => AppGroupedSection(
      title: '本机直播关注',
      footer: visibility.failed ? '偏好读写失败，请稍后重试' : '只调整你在本房看到的关注列表，关闭后保留已有关注。',
      children: [
        for (final p in LivePlatform.values)
          SwitchListTile(
            title: Text(p.label),
            value: !visibility.hidden.contains(p),
            onChanged: visibility.editable
                ? (enabled) => visibility.show(p, enabled)
                : null,
          ),
      ],
    ),
  );
}

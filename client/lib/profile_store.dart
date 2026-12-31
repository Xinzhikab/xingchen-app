import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters, ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'room.dart';

final _avatarPath = RegExp(r'^/api/avatars/[a-f0-9-]{36}\.(jpg|png|webp)$');

/// Accept only canonical avatar assets, including when reading older caches.
String? _avatarReference(Object? value) {
  if (value is! String) return null;
  if (_avatarPath.hasMatch(value)) return value;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      !_avatarPath.hasMatch(uri.path) ||
      value != '${uri.origin}${uri.path}') {
    return null;
  }
  return value;
}

Uri? resolveAvatarUrl(Object? value, Uri? serverOrigin) {
  if (serverOrigin == null ||
      serverOrigin.scheme != 'https' ||
      serverOrigin.host.isEmpty ||
      serverOrigin.userInfo.isNotEmpty) {
    return null;
  }
  final reference = _avatarReference(value);
  if (reference == null) return null;
  final uri = serverOrigin.resolve(reference);
  return uri.origin == serverOrigin.origin ? uri : null;
}

/// The enum names and avatar indices are stable wire values.
enum ProfileStatus {
  watching('一起看片中'),
  browsing('寻片中'),
  ready('随时开播'),
  away('暂离');

  const ProfileStatus(this.label);
  final String label;
}

class UserProfile {
  const UserProfile({
    this.displayName = '',
    this.bio = '',
    this.statusTag = ProfileStatus.ready,
    this.avatarPalette = 0,
    this.avatarGlyph = 0,
    this.avatarUrl,
    this.updatedAt,
    this.synced = false,
    this.pendingFields = const {},
  });

  static const maxNameLength = 20;
  static const maxBioLength = 40;
  static const avatarOptionCount = 8;

  /// An empty name uses the current account username when displayed.
  final String displayName;
  final String bio;
  final ProfileStatus statusTag;
  final int avatarPalette;
  final int avatarGlyph;
  final String? avatarUrl;
  final DateTime? updatedAt;
  final bool synced;
  // Only explicit edits are retried. Pre-sync local records were private.
  final Set<String> pendingFields;

  String nameFor(String? username) =>
      displayName.isNotEmpty ? displayName : (username ?? '星辰用户');

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final status = json['statusTag'];
    final updatedAt = json['updatedAt'];
    return UserProfile(
      displayName: _text(json['displayName'], maxNameLength),
      bio: _text(json['bio'], maxBioLength),
      statusTag:
          ProfileStatus.values.where((tag) => tag.name == status).firstOrNull ??
          ProfileStatus.ready,
      avatarPalette: _index(json['avatarPalette']),
      avatarGlyph: _index(json['avatarGlyph']),
      avatarUrl: _avatarReference(json['avatarUrl']),
      updatedAt: updatedAt is String
          ? DateTime.tryParse(updatedAt)?.toUtc()
          : null,
      synced: json['synced'] == true,
      pendingFields: json['pendingFields'] is List
          ? (json['pendingFields'] as List).whereType<String>().toSet()
          : const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'displayName': _text(displayName, maxNameLength),
    'bio': _text(bio, maxBioLength),
    'statusTag': statusTag.name,
    'avatarPalette': _index(avatarPalette),
    'avatarGlyph': _index(avatarGlyph),
    'avatarUrl': _avatarReference(avatarUrl),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'synced': synced,
    if (pendingFields.isNotEmpty) 'pendingFields': pendingFields.toList(),
  };

  static const _editable = [
    'displayName',
    'bio',
    'statusTag',
    'avatarPalette',
    'avatarGlyph',
  ];

  /// Preserve remote changes received while the editor was open.
  UserProfile edited(UserProfile original, UserProfile draft) {
    final before = original.toJson();
    final after = draft.toJson();
    final changed = _editable.where((k) => before[k] != after[k]).toSet();
    if (changed.isEmpty) return this;
    return UserProfile.fromJson({
      ...toJson(),
      for (final key in changed) key: after[key],
      'updatedAt': after['updatedAt'],
      'synced': false,
      'pendingFields': {...pendingFields, ...changed}.toList(),
    });
  }

  bool get isServerDefault =>
      updatedAt == null &&
      displayName.isEmpty &&
      bio.isEmpty &&
      avatarUrl == null &&
      avatarGlyph == 0 &&
      avatarPalette == 0 &&
      statusTag == ProfileStatus.ready;

  UserProfile mergeCloud(UserProfile cloud) {
    if (pendingFields.isEmpty) return cloud;
    final local = toJson();
    return UserProfile.fromJson({
      ...cloud.toJson(),
      for (final key in _editable)
        if (pendingFields.contains(key)) key: local[key],
      'updatedAt': local['updatedAt'],
      'synced': false,
      'pendingFields': pendingFields.toList(),
    });
  }

  UserProfile mergeAvatar(UserProfile cloud) {
    final local = toJson();
    return UserProfile.fromJson({
      ...local,
      'avatarUrl': cloud.avatarUrl,
      'avatarPalette': cloud.avatarPalette,
      'avatarGlyph': cloud.avatarGlyph,
      'updatedAt': cloud.updatedAt?.toUtc().toIso8601String(),
    });
  }

  static String _text(Object? value, int limit) =>
      value is String ? value.trim().characters.take(limit).toString() : '';

  static int _index(Object? value) =>
      value is int && value >= 0 && value < avatarOptionCount ? value : 0;
}

abstract interface class ProfileRepository {
  /// [scope] is the local account boundary, never sent to a server.
  /// A missing record leaves the caller free to use account defaults.
  Future<UserProfile?> load(String scope);

  Future<void> save(String scope, UserProfile profile);

  /// Counts local favorites for the current account and room.
  /// Null means unavailable. Zero represents a known empty collection.
  Future<int?> loadFavoriteCount(String? scope, Room room);
}

class LocalProfileRepository implements ProfileRepository {
  LocalProfileRepository({AuthService? auth})
    : _auth = auth ?? AuthService.instance;

  final AuthService _auth;

  String _key(String scope) {
    if (scope.isEmpty) throw ArgumentError('Account scope is required');
    return 'profile.local.v1.$scope';
  }

  // Reuse the already-open preferences for synchronous first-frame reads.
  static final _opened = Expando<SharedPreferences>();

  static final _revisions = Expando<ValueNotifier<int>>();
  ValueNotifier<int> get changes => _revisions[_auth] ??= ValueNotifier(0);

  UserProfile? cached(String scope) {
    final prefs = _opened[_auth];
    if (prefs == null) return null;
    try {
      final raw = prefs.getString(_key(scope));
      if (raw == null) return null;
      final json = jsonDecode(raw);
      return json is Map<String, dynamic> ? UserProfile.fromJson(json) : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<UserProfile?> load(String scope) async {
    _opened[_auth] = await SharedPreferences.getInstance();
    return cached(scope);
  }

  @override
  Future<void> save(String scope, UserProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    _opened[_auth] = prefs;
    try {
      if (!await prefs.setString(_key(scope), jsonEncode(profile.toJson()))) {
        throw StateError('Unable to save profile');
      }
      changes.value++;
    } catch (_) {
      // SharedPreferences updates its in-memory cache before disk confirms.
      await prefs.reload();
      rethrow;
    }
  }

  @override
  Future<int?> loadFavoriteCount(String? scope, Room room) async {
    final cacheScope = scope != null && scope == _auth.accountScope
        ? _auth.cacheScope(room)
        : null;
    if (cacheScope == null) return null;
    final prefs = await SharedPreferences.getInstance();
    if (scope != _auth.accountScope || cacheScope != _auth.cacheScope(room)) {
      return null;
    }
    final favorites = prefs.getStringList('library.local.$cacheScope');
    return favorites?.toSet().length ?? 0;
  }
}

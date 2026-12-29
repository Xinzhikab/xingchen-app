import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'room.dart';

/// The enum names and avatar indices are stable values for a future sync API.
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
      avatarUrl: _publicAvatarUrl(json['avatarUrl']),
      updatedAt: updatedAt is String
          ? DateTime.tryParse(updatedAt)?.toUtc()
          : null,
      synced: json['synced'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'displayName': _text(displayName, maxNameLength),
    'bio': _text(bio, maxBioLength),
    'statusTag': statusTag.name,
    'avatarPalette': _index(avatarPalette),
    'avatarGlyph': _index(avatarGlyph),
    'avatarUrl': _publicAvatarUrl(avatarUrl),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'synced': synced,
  };

  static String _text(Object? value, int limit) =>
      value is String ? value.trim().characters.take(limit).toString() : '';

  static int _index(Object? value) =>
      value is int && value >= 0 && value < avatarOptionCount ? value : 0;

  // Reserved for a public HTTPS asset. Never store a credential-bearing URL.
  static String? _publicAvatarUrl(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment
        ? uri.toString()
        : null;
  }
}

class ProfileStats {
  const ProfileStats({this.members, this.favorites, this.sources});

  ProfileStats.fromRoom(Room? room, {this.favorites})
    : members = room?.members.length,
      sources = room?.files.length;

  /// Null means not available. Zero represents an actual empty count.
  final int? members;
  final int? favorites;
  final int? sources;
}

abstract interface class ProfileRepository {
  /// [scope] is the local account boundary, never sent to a server.
  /// A missing record leaves the caller free to use account defaults.
  Future<UserProfile?> load(String scope);

  Future<void> save(String scope, UserProfile profile);

  /// Room stats use the caller's current room snapshot. Favorites are local.
  Future<ProfileStats> loadStats(String? scope, Room? room);
}

class LocalProfileRepository implements ProfileRepository {
  LocalProfileRepository({AuthService? auth})
    : _auth = auth ?? AuthService.instance;

  final AuthService _auth;

  String _key(String scope) {
    if (scope.isEmpty) throw ArgumentError('Account scope is required');
    return 'profile.local.v1.$scope';
  }

  @override
  Future<UserProfile?> load(String scope) async {
    final prefs = await SharedPreferences.getInstance();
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
  Future<void> save(String scope, UserProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setString(_key(scope), jsonEncode(profile.toJson()))) {
        throw StateError('Unable to save profile');
      }
    } catch (_) {
      // SharedPreferences updates its in-memory cache before disk confirms.
      await prefs.reload();
      rethrow;
    }
  }

  @override
  Future<ProfileStats> loadStats(String? scope, Room? room) async {
    if (room == null) return const ProfileStats();
    final cacheScope = scope != null && scope == _auth.accountScope
        ? _auth.cacheScope(room)
        : null;
    if (cacheScope == null) return ProfileStats.fromRoom(room);
    final prefs = await SharedPreferences.getInstance();
    if (scope != _auth.accountScope || cacheScope != _auth.cacheScope(room)) {
      return ProfileStats.fromRoom(room);
    }
    final favorites = prefs.getStringList('library.local.$cacheScope');
    return ProfileStats.fromRoom(
      room,
      favorites: favorites?.toSet().length ?? 0,
    );
  }
}

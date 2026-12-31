import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';

import 'auth_service.dart';
import 'profile_store.dart';

const _avatarLimit = 256 * 1024;

Future<Uint8List> _request(
  Uri uri, {
  String method = 'GET',
  String? token,
  Map<String, dynamic>? body,
  required int limit,
  bool Function()? current,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<Uint8List> send() async {
    final request = await client.openUrl(method, uri);
    request.followRedirects = false;
    if (current != null && !current()) throw StateError('Account changed');
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const HttpException('Profile request failed');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('Response too large');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  try {
    return await send().timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}

/// Public assets never receive session credentials or follow redirects.
Future<Uint8List> downloadAvatar(Uri uri, Uri serverOrigin) {
  if (resolveAvatarUrl(uri.toString(), serverOrigin) != uri) {
    throw const FormatException('Invalid avatar');
  }
  return _request(uri, limit: _avatarLimit);
}

class ProfileSyncService {
  ProfileSyncService({AuthService? auth})
    : _auth = auth ?? AuthService.instance;

  final AuthService _auth;

  Future<UserProfile> fetchProfile() => _profile('GET');

  // Avatar changes have their own endpoints. A stale editor must never reset
  // a photo uploaded on another device.
  Future<UserProfile> updateProfile(UserProfile profile) {
    final data = profile.toJson();
    return _profile(
      'PATCH',
      body: {
        'nickname': data['displayName'],
        'bio': data['bio'],
        'status': data['statusTag'],
        'avatarPalette': data['avatarPalette'],
        'avatarGlyph': data['avatarGlyph'],
      },
    );
  }

  Future<UserProfile> clearAvatar() =>
      _profile('PATCH', body: {'avatarUrl': null});

  Future<UserProfile> uploadAvatar(Uint8List bytes, String contentType) async {
    if (!const {
          'image/png',
          'image/jpeg',
          'image/webp',
        }.contains(contentType) ||
        bytes.isEmpty ||
        bytes.length > _avatarLimit) {
      throw const FormatException('Invalid avatar upload');
    }
    return _profile(
      'POST',
      body: {'contentType': contentType, 'dataBase64': base64Encode(bytes)},
    );
  }

  Future<UserProfile> _profile(
    String method, {
    Map<String, dynamic>? body,
  }) async {
    final page = _auth.adminPage;
    final username = _auth.username;
    final scope = _auth.accountScope;
    final token = _auth.sessionToken;
    if (page == null ||
        page.scheme != 'https' ||
        page.host.isEmpty ||
        page.userInfo.isNotEmpty ||
        token == null ||
        token.isEmpty ||
        username == null ||
        scope == null ||
        !_auth.signedIn.value) {
      throw StateError('Profile unavailable');
    }
    bool current() =>
        _auth.signedIn.value &&
        _auth.accountScope == scope &&
        _auth.adminPage == page &&
        _auth.username == username &&
        _auth.sessionToken == token;
    final upload = method == 'POST';
    final bytes = await _request(
      page.resolve(upload ? '/api/profile/avatar' : '/api/profile'),
      method: method,
      token: token,
      body: body,
      current: current,
      limit: 64 * 1024,
    );
    if (!current()) throw StateError('Account changed');
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map ||
        data['success'] != true ||
        data['profile'] is! Map ||
        data['profile']['username'] != username) {
      throw const FormatException('Invalid profile');
    }
    final profile = data['profile'] as Map;
    final avatar = resolveAvatarUrl(
      profile['avatarUrl'] ?? data['avatarUrl'],
      page,
    );
    if (upload && avatar == null) throw const FormatException('Invalid avatar');
    final updatedAt = profile['updatedAt'];
    return UserProfile.fromJson({
      'displayName': profile['nickname'],
      'bio': profile['bio'],
      'statusTag': profile['status'],
      'avatarPalette': profile['avatarPalette'],
      'avatarGlyph': profile['avatarGlyph'],
      'avatarUrl': avatar?.path,
      'updatedAt': updatedAt is int && updatedAt.abs() <= 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(
              updatedAt,
              isUtc: true,
            ).toIso8601String()
          : updatedAt,
      'synced': true,
    });
  }
}

Future<Uint8List?> pickAvatar() async {
  final result = await FilePicker.platform.pickFiles(type: FileType.image);
  if (result == null || result.files.isEmpty) return null;
  final file = result.files.single;
  return prepareAvatar(file.bytes ?? await file.xFile.readAsBytes());
}

/// Decode near the output size and strip metadata. Even incompressible RGBA
/// pixels at 192² fit well below the upload limit.
Future<Uint8List> prepareAvatar(Uint8List bytes) async {
  const side = 192;
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = (side / (width < height ? width : height)).clamp(0.0, 1.0);
      return ui.TargetImageSize(
        width: (width * scale).round().clamp(1, 2048),
        height: (height * scale).round().clamp(1, 2048),
      );
    },
  );
  late final ui.Image image;
  try {
    image = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
  final recorder = ui.PictureRecorder();
  final w = image.width.toDouble(), h = image.height.toDouble();
  final edge = w < h ? w : h;
  ui.Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH((w - edge) / 2, (h - edge) / 2, edge, edge),
    ui.Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  late final ui.Image cropped;
  try {
    cropped = await picture.toImage(side, side);
  } finally {
    picture.dispose();
    image.dispose();
  }
  try {
    final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > _avatarLimit) {
      throw const FormatException('Avatar encoding failed');
    }
    return Uint8List.sublistView(data);
  } finally {
    cropped.dispose();
  }
}

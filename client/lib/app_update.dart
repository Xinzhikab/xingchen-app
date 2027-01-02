import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'media_preview.dart';
import 'remote_diagnostics.dart';

const _repository = 'Xinzhikab/xingchen-app';
const _maxApkSize = 1024 * 1024 * 1024;
const _maxBuild = 2100000000;
const _maxMetadataSize = 512 * 1024;
const _core = r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)';
final _formalVersion = RegExp('^$_core\$');
final _releaseTag = RegExp(r'^client-release-[0-9]{8}-v' + _core + r'$');
final _digestPattern = RegExp(r'^[0-9a-fA-F]{64}$');

class UpdateVersion implements Comparable<UpdateVersion> {
  const UpdateVersion._(this.name, this.parts, this.build, this.prerelease);

  final String name;
  final List<int> parts;
  final int build;
  final bool prerelease;

  static UpdateVersion? parse(
    String name,
    int build, {
    bool allowPrerelease = false,
  }) {
    if (build <= 0 || build > _maxBuild) return null;
    final separator = name.indexOf('-');
    final core = separator < 0 ? name : name.substring(0, separator);
    final match = _formalVersion.firstMatch(core);
    if (match == null) return null;
    if (separator >= 0) {
      if (!allowPrerelease) return null;
      for (final id in name.substring(separator + 1).split('.')) {
        if (!RegExp(r'^[0-9A-Za-z-]+$').hasMatch(id) ||
            RegExp(r'^0[0-9]+$').hasMatch(id)) {
          return null;
        }
      }
    }
    final parts = <int>[];
    for (final part in core.split('.')) {
      final number = int.tryParse(part);
      if (number == null) return null;
      parts.add(number);
    }
    return UpdateVersion._(
      name,
      List.unmodifiable(parts),
      build,
      separator >= 0,
    );
  }

  @override
  int compareTo(UpdateVersion other) {
    for (var i = 0; i < parts.length; i++) {
      final order = parts[i].compareTo(other.parts[i]);
      if (order != 0) return order;
    }
    if (prerelease != other.prerelease) return prerelease ? -1 : 1;
    return build.compareTo(other.build);
  }

  bool canUpdate(UpdateVersion installed) =>
      !prerelease && build > installed.build && compareTo(installed) > 0;

  String get label => 'v$name (+$build)';
}

Uri? _httpsUrl(Object? value) {
  if (value is! String || RegExp(r'[\s\\]').hasMatch(value)) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      !RegExp(r'^[a-z0-9]+(?:[.-][a-z0-9]+)*$').hasMatch(uri.host) ||
      uri.port != 443 ||
      uri.authority.contains('@') ||
      uri.hasFragment) {
    return null;
  }
  return uri;
}

const _builtInMirrors = ['ghfast.top', 'gh-proxy.com'];
const _githubReleaseHosts = {
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

bool _isProjectHost(String host) => host.endsWith('.xzkb0703.xyz');

bool _isMirrorHost(String host) =>
    _isProjectHost(host) ||
    _builtInMirrors.contains(host) ||
    _githubReleaseHosts.contains(host);

class UpdateRelease {
  const UpdateRelease._({
    required this.version,
    required this.tag,
    required this.apkName,
    required this.apkSize,
    required this.sha256,
    required this.downloadUrl,
    required this.mirrors,
    required this.notes,
  });

  final UpdateVersion version;
  final String tag;
  final String apkName;
  final int apkSize;
  final String sha256;
  final Uri downloadUrl;
  final List<Uri> mirrors;
  final List<String> notes;

  static UpdateRelease? fromManifest(Map<String, dynamic> json) {
    final name = json['version'];
    final build = json['buildNumber'];
    final tag = json['tag'];
    final apk = 'xingchen-v$name-arm64-v8a.apk';
    final size = json['apkSize'];
    final hash = json['sha256'];
    final url = _httpsUrl(json['downloadUrl']);
    if (name is! String ||
        build is! int ||
        tag is! String ||
        _releaseTag.stringMatch(tag)?.endsWith('-v$name') != true ||
        json['apkName'] != apk ||
        size is! int ||
        size <= 0 ||
        size > _maxApkSize ||
        hash is! String ||
        !_digestPattern.hasMatch(hash) ||
        url == null ||
        !_officialUrl(url, tag, apk) ||
        json['prerelease'] == true ||
        json['draft'] == true) {
      return null;
    }
    final version = UpdateVersion.parse(name, build);
    if (version == null) return null;
    final mirrors = json['mirrors'];
    final notes = json['notes'];
    return UpdateRelease._(
      version: version,
      tag: tag,
      apkName: apk,
      apkSize: size,
      sha256: hash.toLowerCase(),
      downloadUrl: url,
      mirrors: List.unmodifiable(
        mirrors is List
            ? mirrors
                  .map(_httpsUrl)
                  .whereType<Uri>()
                  .where((uri) => _isMirrorHost(uri.host))
                  .take(8)
            : const <Uri>[],
      ),
      notes: List.unmodifiable(
        notes is List
            ? notes
                  .whereType<String>()
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .take(40)
                  .map((s) => s.length > 4000 ? s.substring(0, 4000) : s)
            : const <String>[],
      ),
    );
  }

  static UpdateRelease? fromGitHub(Map<String, dynamic> json) {
    final tag = json['tag_name'];
    final body = json['body'];
    final assets = json['assets'];
    if (json['draft'] != false ||
        json['prerelease'] != false ||
        tag is! String ||
        !_releaseTag.hasMatch(tag) ||
        body is! String ||
        assets is! List) {
      return null;
    }
    final version = tag.split('-v').last;
    // GitHub assets do not expose Android versionCode. The publisher
    // includes the real build number in the release body.
    final buildMarkers = <int>{};
    final versionMarker = RegExp(
      r'^星辰客户端\s+' + RegExp.escape(version) + r'\+([1-9][0-9]*)$',
    );
    final buildMarker = RegExp(r'^Build-Number:\s*([1-9][0-9]*)$');
    final notes = <String>[];
    for (final raw in const LineSplitter().convert(body)) {
      final line = raw.trim();
      final matched =
          versionMarker.firstMatch(line) ?? buildMarker.firstMatch(line);
      if (matched != null) {
        final build = int.tryParse(matched.group(1)!);
        if (build == null) return null;
        buildMarkers.add(build);
      } else if (line.isNotEmpty &&
          !line.startsWith('构建提交 ') &&
          !line.startsWith('SHA-256 ')) {
        notes.add(line.replaceFirst(RegExp(r'^(?:[-*]|#{1,6})\s+'), ''));
      }
    }
    if (buildMarkers.length != 1) return null;
    final name = 'xingchen-v$version-arm64-v8a.apk';
    final matches = assets.whereType<Map<String, dynamic>>().where(
      (asset) => asset['name'] == name,
    );
    if (matches.length != 1) return null;
    final asset = matches.single;
    final digest = asset['digest'];
    final url = _httpsUrl(asset['browser_download_url']);
    if (digest is! String ||
        !digest.startsWith('sha256:') ||
        (asset['state'] != null && asset['state'] != 'uploaded') ||
        url == null ||
        !_officialUrl(url, tag, name)) {
      return null;
    }
    return fromManifest({
      'version': version,
      'buildNumber': buildMarkers.single,
      'tag': tag,
      'apkName': name,
      'apkSize': asset['size'],
      'sha256': digest.substring(7),
      'downloadUrl': url.toString(),
      'notes': notes,
    });
  }

  static bool _officialUrl(Uri url, String tag, String name) =>
      url.host == 'github.com' &&
      url.port == 443 &&
      !url.hasQuery &&
      url.path == '/$_repository/releases/download/$tag/$name';

  List<Uri> get downloadCandidates => {
    ...mirrors.where((uri) => uri != downloadUrl),
    for (final host in _builtInMirrors) Uri.https(host, '/$downloadUrl'),
    downloadUrl,
  }.toList(growable: false);
}

class UpdatePreferences {
  static const _autoKey = 'update.auto_check';
  static const _skipKey = 'update.skipped_tag';

  Future<bool> autoCheck() async =>
      (await SharedPreferences.getInstance()).getBool(_autoKey) ?? true;
  Future<bool> setAutoCheck(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_autoKey, value);
  Future<String?> skippedTag() async =>
      (await SharedPreferences.getInstance()).getString(_skipKey);
  Future<bool> skip(String tag) async =>
      (await SharedPreferences.getInstance()).setString(_skipKey, tag);
}

class UpdatePlatform {
  const UpdatePlatform();

  static const _channel = MethodChannel('xingchen/update');

  Future<String> cacheDir() async =>
      (await _channel.invokeMethod<String>('getUpdateCacheDir'))!;
  Future<String> sha256(String path) async =>
      (await _channel.invokeMethod<String>('sha256File', {'path': path}))!;
  Future<bool> canInstall() async =>
      (await _channel.invokeMethod<bool>('canRequestPackageInstalls')) ?? false;
  Future<void> openInstallPermission() =>
      _channel.invokeMethod<void>('openInstallPermissionSettings');
  Future<void> install(String path, UpdateRelease release) async {
    try {
      await _channel.invokeMethod<void>('installApk', {
        'path': path,
        'sha256': release.sha256,
        'version': release.version.name,
        'buildNumber': release.version.build,
      });
    } on PlatformException catch (error) {
      if (error.code == 'INSTALL_CANCELLED') throw const UpdateCancelled();
      rethrow;
    }
  }

  Future<void> cancelInstall() => _channel.invokeMethod<void>('cancelInstall');
  Future<void> openBrowser(Uri url) =>
      _channel.invokeMethod<void>('openExternalUrl', {'url': url.toString()});
  Future<void> cleanup({String? keepFileName}) => _channel.invokeMethod<void>(
    'cleanupUpdates',
    {'keepFileName': keepFileName},
  );
}

class UpdateHttpResponse {
  const UpdateHttpResponse(
    this.contentLength,
    this.bytes, {
    this.status = HttpStatus.ok,
    this.location,
  });
  final int contentLength;
  final Stream<List<int>> bytes;
  final int status;
  final String? location;
}

abstract interface class UpdateHttp {
  Future<UpdateHttpResponse> get(Uri uri);
  void close();
}

class _IoUpdateHttp implements UpdateHttp {
  static const _headerTimeout = Duration(seconds: 7);
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..autoUncompress = false
    ..userAgent = 'Xingchen-Android-Updater';

  @override
  Future<UpdateHttpResponse> get(Uri uri) async {
    final request = await _client.getUrl(uri).timeout(_headerTimeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close().timeout(_headerTimeout);
    final locations = response.headers[HttpHeaders.locationHeader];
    return UpdateHttpResponse(
      response.contentLength,
      response,
      status: response.statusCode,
      location: locations?.length == 1 ? locations!.single : null,
    );
  }

  @override
  void close() => _client.close(force: true);
}

Future<UpdateHttpResponse> _getWithRedirects(
  UpdateHttp client,
  Uri initial, {
  bool download = false,
}) async {
  const redirectCodes = {301, 302, 303, 307, 308};
  var uri = initial;
  for (var hops = 0; hops <= 5; hops++) {
    final response = await client.get(uri);
    if (response.status == HttpStatus.ok) return response;
    await response.bytes.listen(null).cancel();
    final location = response.location;
    if (!redirectCodes.contains(response.status) ||
        location == null ||
        location.isEmpty ||
        RegExp(r'[\s\\]').hasMatch(location)) {
      throw SourceFailure('UPSTREAM_ERROR', status: response.status);
    }
    if (hops == 5) break;
    final next = _httpsUrl(uri.resolve(location).toString());
    if (next == null) throw const HttpException('Unsafe update redirect');
    final host = next.host;
    if (host != initial.host &&
        !(download &&
            (_githubReleaseHosts.contains(host) || _isProjectHost(host)))) {
      throw const HttpException('Untrusted update redirect');
    }
    uri = next;
  }
  throw const HttpException('Too many update redirects');
}

class UpdateCheck {
  const UpdateCheck(this.installed, this.release);
  final UpdateVersion installed;
  final UpdateRelease? release;
}

class UpdateDownloadProgress {
  const UpdateDownloadProgress({
    required this.received,
    required this.total,
    required this.line,
    required this.lineCount,
    required this.host,
    this.verifying = false,
  });

  final int received;
  final int total;
  final int line;
  final int lineCount;
  final String host;
  final bool verifying;
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

class UpdateDownload {
  bool _cancelled = false;
  void Function()? _interrupt;
  UpdateHttp? _http;
  late final Future<File> result;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _http?.close();
    _interrupt?.call();
  }

  void _throwIfCancelled() {
    if (_cancelled) throw const UpdateCancelled();
  }

  Future<T> _whileActive<T>(Future<T> work) {
    final ready = Completer<T>();
    work.then(
      (value) {
        if (!ready.isCompleted) ready.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    );
    void interrupt() {
      if (!ready.isCompleted) ready.completeError(const UpdateCancelled());
    }

    _interrupt = interrupt;
    if (_cancelled) interrupt();
    return ready.future.whenComplete(() {
      _interrupt = null;
    });
  }
}

class AppUpdate {
  AppUpdate({
    this.platform = const UpdatePlatform(),
    UpdatePreferences? preferences,
    Future<PackageInfo> Function()? packageInfo,
    UpdateHttp Function()? http,
  }) : preferences = preferences ?? UpdatePreferences(),
       _packageInfo = packageInfo ?? PackageInfo.fromPlatform,
       _http = http ?? _IoUpdateHttp.new;

  static final instance = AppUpdate();
  static bool get supported =>
      !kIsWeb && Platform.isAndroid && !sourcePreviewBuild;

  static final metadataSources = List<Uri>.unmodifiable([
    // Metadata redirects stay on the originating host. APK trust is separate.
    Uri.parse('https://watch.xin0703.xyz/api/app-update/latest'),
    Uri.parse('https://watch.xzkb0703.xyz/api/app-update/latest'),
    Uri.parse(
      'https://cdn.jsdelivr.net/gh/$_repository@feature/source-picker/updates/latest.json',
    ),
    Uri.parse(
      'https://fastly.jsdelivr.net/gh/$_repository@feature/source-picker/updates/latest.json',
    ),
    Uri.parse('https://api.github.com/repos/$_repository/releases/latest'),
  ]);

  final UpdatePlatform platform;
  final UpdatePreferences preferences;
  final Future<PackageInfo> Function() _packageInfo;
  final UpdateHttp Function() _http;
  final ValueNotifier<UpdateRelease?> available = ValueNotifier(null);
  Future<UpdateCheck>? _checking;
  UpdateDownload? _downloading;
  bool _installing = false;

  Future<void> install(File apk, UpdateRelease release) async {
    if (_installing) {
      throw const FileSystemException('Update installation already requested');
    }
    _installing = true;
    try {
      await platform.install(apk.path, release);
    } finally {
      _installing = false;
    }
  }

  Future<UpdateCheck> check() => _checking ??= _diagnose(
    '检查',
    _check,
  ).whenComplete(() => _checking = null);

  void _logFailure(int revision, String stage, Object error) {
    if (revision != RemoteDiagnostics.sessionRevision ||
        error is UpdateCancelled)
      return;
    NetworkLogController.instance.addFailure('应用更新 · $stage', error);
  }

  Future<T> _diagnose<T>(String stage, Future<T> Function() action) async {
    final revision = RemoteDiagnostics.sessionRevision;
    try {
      return await action();
    } catch (error) {
      _logFailure(revision, stage, error);
      rethrow;
    }
  }

  Future<UpdateCheck?> checkAutomatically() async {
    if (!await preferences.autoCheck()) return null;
    final result = await check();
    final release = result.release;
    if (!await preferences.autoCheck() ||
        release == null ||
        release.tag == await preferences.skippedTag()) {
      return null;
    }
    return result;
  }

  Future<UpdateCheck> _check() async {
    final revision = RemoteDiagnostics.sessionRevision;
    final info = await _packageInfo();
    final installed = UpdateVersion.parse(
      info.version,
      int.tryParse(info.buildNumber) ?? 0,
      allowPrerelease: true,
    );
    if (installed == null) throw const FormatException('Invalid local version');
    final releases = await Future.wait([
      for (final (index, source) in metadataSources.indexed)
        _checkSource(source, index, revision),
    ]);
    if (releases.every((release) => release == null)) {
      throw const HttpException('No update source available');
    }
    UpdateRelease? latest;
    for (final release in releases.whereType<UpdateRelease>()) {
      if (release.version.canUpdate(installed) &&
          (latest == null || release.version.build > latest.version.build)) {
        latest = release;
      }
    }
    available.value = latest;
    return UpdateCheck(installed, latest);
  }

  Future<UpdateRelease?> _checkSource(
    Uri source,
    int index,
    int revision,
  ) async {
    final client = _http();
    try {
      final data = await _fetchMetadata(
        client,
        source,
      ).timeout(const Duration(seconds: 5));
      final release = source.host == 'api.github.com'
          ? UpdateRelease.fromGitHub(data)
          : UpdateRelease.fromManifest(data);
      if (release == null) {
        throw const FormatException('Invalid update metadata');
      }
      return release;
    } on Exception catch (error) {
      _logFailure(revision, '检查来源 ${index + 1}', error);
      return null;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _fetchMetadata(
    UpdateHttp client,
    Uri uri,
  ) async {
    final response = await _getWithRedirects(client, uri);
    if (response.contentLength > _maxMetadataSize) {
      throw const FormatException('Update metadata is too large');
    }
    final bytes = <int>[];
    await for (final chunk in response.bytes) {
      if (bytes.length + chunk.length > _maxMetadataSize) {
        throw const FormatException('Update metadata is too large');
      }
      bytes.addAll(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid update metadata');
    }
    return decoded;
  }

  UpdateDownload download(
    UpdateRelease release, {
    void Function(UpdateDownloadProgress)? onProgress,
  }) {
    if (_downloading != null) {
      throw StateError('Update download already active');
    }
    final job = UpdateDownload();
    _downloading = job;
    job.result = _diagnose(
      '下载',
      () => _download(job, release, onProgress),
    ).whenComplete(() => _downloading = null);
    return job;
  }

  Future<File> _download(
    UpdateDownload job,
    UpdateRelease release,
    void Function(UpdateDownloadProgress)? onProgress,
  ) async {
    final revision = RemoteDiagnostics.sessionRevision;
    final directory = await platform.cacheDir();
    job._throwIfCancelled();
    final file = File('$directory/${release.apkName}');
    final part = File('${file.path}.part');
    await _deleteFile(part);
    if (await file.exists()) {
      var valid = false;
      try {
        valid =
            await file.length() == release.apkSize &&
            await job._whileActive(platform.sha256(file.path)) ==
                release.sha256;
      } on UpdateCancelled {
        rethrow;
      } on Exception {
        // Treat an unreadable cached APK as invalid.
      }
      job._throwIfCancelled();
      if (valid) return file;
      await _deleteFile(file);
    }
    final urls = release.downloadCandidates;
    for (final (index, url) in urls.indexed) {
      job._throwIfCancelled();
      final client = _http();
      job._http = client;
      void progress(int received, {bool verifying = false}) {
        onProgress?.call(
          UpdateDownloadProgress(
            received: received,
            total: release.apkSize,
            line: index + 1,
            lineCount: urls.length,
            host: url.host,
            verifying: verifying,
          ),
        );
      }

      try {
        progress(0);
        job._throwIfCancelled();
        final response = await job._whileActive(
          _getWithRedirects(
            client,
            url,
            download: true,
          ).timeout(const Duration(seconds: 20)),
        );
        if (response.contentLength >= 0 &&
            response.contentLength != release.apkSize) {
          throw const FormatException('APK size mismatch');
        }
        final output = await part.open(mode: FileMode.write);
        var received = 0;
        try {
          final chunks = StreamIterator(
            response.bytes.timeout(const Duration(seconds: 12)),
          );
          try {
            final elapsed = Stopwatch()..start();
            var lastProgress = 0;
            while (await job._whileActive(chunks.moveNext())) {
              job._throwIfCancelled();
              final chunk = chunks.current;
              received += chunk.length;
              if (received > release.apkSize ||
                  elapsed.elapsed > const Duration(minutes: 15)) {
                throw const FormatException('APK download limit exceeded');
              }
              await output.writeFrom(chunk);
              final now = elapsed.elapsedMilliseconds;
              if (now - lastProgress >= 80 || received == release.apkSize) {
                lastProgress = now;
                progress(received);
              }
            }
          } finally {
            await chunks.cancel();
          }
        } finally {
          await output.close();
        }
        job._throwIfCancelled();
        if (received != release.apkSize) {
          throw const FormatException('APK size mismatch');
        }
        progress(received, verifying: true);
        if (await job._whileActive(platform.sha256(part.path)) !=
            release.sha256) {
          throw const FormatException('APK checksum mismatch');
        }
        job._throwIfCancelled();
        return await part.rename(file.path);
      } on Exception catch (error) {
        job._throwIfCancelled();
        _logFailure(revision, '下载线路 ${index + 1}', error);
        // The next mirror starts with a clean partial file, even after a bad hash.
      } finally {
        if (!job._cancelled) client.close();
        job._http = null;
        await _deleteFile(part);
      }
    }
    throw const HttpException('All update download sources failed');
  }

  Future<void> _deleteFile(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      await Link(file.path).delete();
    } else if (type == FileSystemEntityType.file) {
      await file.delete();
    }
  }
}

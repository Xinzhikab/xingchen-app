import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'log.dart';

/// 单条 GitHub Release 信息
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.htmlUrl,
    this.apkUrl = '',
    this.apkName = '',
    this.apkSize = 0,
    this.prerelease = false,
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final String publishedAt;
  final String htmlUrl;
  final String apkUrl;
  final String apkName;
  final int apkSize;
  final bool prerelease;

  bool get hasApk => apkUrl.isNotEmpty;
}

/// 应用内检查更新、下载 APK（支持国内镜像加速）与调起系统安装器服务
class UpdateService {
  UpdateService._();
  static final UpdateService I = UpdateService._();

  static const _ch = MethodChannel('top.syncwe.sw_app/update');
  static const String defaultRepo = 'Xinzhikab/xingchen-app';
  static const String _prefUseMirror = 'update_use_mirror';
  static const List<String> _mirrorPrefixes = [
    'https://gh-proxy.com/',
    'https://ghfast.top/',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'XingChen-App',
      },
      validateStatus: (code) => code != null && code < 500,
    ),
  );

  String currentVersion = '';
  int currentBuild = 0;
  bool useMirror = true;
  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      useMirror = prefs.getBool(_prefUseMirror) ?? true;
    } catch (_) {}
    await loadCurrentVersion();
  }

  Future<void> setUseMirror(bool v) async {
    useMirror = v;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefUseMirror, v);
    } catch (_) {}
  }

  Future<({String version, int build})> loadCurrentVersion() async {
    try {
      final res = await _ch.invokeMapMethod<String, dynamic>('getAppVersion');
      if (res != null) {
        currentVersion = (res['versionName'] ?? '').toString().trim();
        currentBuild = (res['versionCode'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    if (currentVersion.isEmpty) {
      currentVersion = '3.7.0';
    }
    return (version: currentVersion, build: currentBuild);
  }

  /// 拉取 GitHub Releases 列表（第一条为最新版本，同时提供历史更新日志）
  Future<({List<AppReleaseInfo> releases, String error})> fetchReleases({
    String repo = defaultRepo,
  }) async {
    await ensureLoaded();
    try {
      final resp = await _dio.get<dynamic>(
        'https://api.github.com/repos/$repo/releases',
        queryParameters: {'per_page': 10},
      );
      if (resp.statusCode != 200 || resp.data is! List) {
        final msg = resp.data is Map
            ? ((resp.data as Map)['message'] ?? 'HTTP ${resp.statusCode}')
                .toString()
            : 'HTTP ${resp.statusCode}';
        Log.i('update', '拉取 Releases 失败: $msg');
        return (releases: const <AppReleaseInfo>[], error: '检查更新失败：$msg');
      }
      final list = <AppReleaseInfo>[];
      for (final raw in resp.data as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        if (m['draft'] == true) continue;
        final info = parseReleaseJson(m);
        if (info != null) list.add(info);
      }
      Log.i('update',
          '拉取 Releases 成功 count=${list.length} latest=${list.isNotEmpty ? list.first.tagName : "-"}');
      return (releases: list, error: '');
    } catch (e) {
      Log.i('update', '拉取 Releases 异常: $e');
      return (releases: const <AppReleaseInfo>[], error: '网络连接失败，请稍后重试');
    }
  }

  /// 解析单条 GitHub Release JSON（纯方法，便于单测）
  static AppReleaseInfo? parseReleaseJson(Map<String, dynamic> m) {
    final tag = (m['tag_name'] ?? '').toString().trim();
    if (tag.isEmpty) return null;
    final ver = normalizeVersion(tag);
    final name = (m['name'] ?? '').toString().trim();
    final body = (m['body'] ?? '').toString().trim();
    final pub = (m['published_at'] ?? '').toString().trim();
    final html = (m['html_url'] ?? '').toString().trim();
    final prerelease = m['prerelease'] == true;

    String apkUrl = '';
    String apkName = '';
    int apkSize = 0;
    final assets = m['assets'];
    if (assets is List) {
      for (final raw in assets) {
        if (raw is! Map) continue;
        final aName = (raw['name'] ?? '').toString().trim();
        final url = (raw['browser_download_url'] ?? '').toString().trim();
        if (aName.toLowerCase().endsWith('.apk') && url.isNotEmpty) {
          apkName = aName;
          apkUrl = url;
          apkSize = (raw['size'] as num?)?.toInt() ?? 0;
          break;
        }
      }
    }

    return AppReleaseInfo(
      tagName: tag,
      version: ver,
      name: name.isEmpty ? tag : name,
      body: body,
      publishedAt: pub,
      htmlUrl: html,
      apkUrl: apkUrl,
      apkName: apkName,
      apkSize: apkSize,
      prerelease: prerelease,
    );
  }

  /// 规范化版本号字符串（去掉前缀 `v`/`V` 与 `+build` 后缀）
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final dash = s.indexOf('-');
    if (dash >= 0) s = s.substring(0, dash);
    return s.trim();
  }

  /// 语义版本比较：返回 `> 0` 表示 `remote` 比 `local` 新，`0` 相同，`< 0` 更旧
  static int compareVersions(String remote, String local) {
    final rParts = normalizeVersion(remote)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final lParts = normalizeVersion(local)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final len = rParts.length > lParts.length ? rParts.length : lParts.length;
    for (var i = 0; i < len; i++) {
      final rv = i < rParts.length ? rParts[i] : 0;
      final lv = i < lParts.length ? lParts[i] : 0;
      if (rv != lv) return rv.compareTo(lv);
    }
    return 0;
  }

  /// 构建下载候选 URL 列表（开启国内加速时优先走镜像，失败自动回退 GitHub 直连）
  static List<String> buildDownloadUrls(String rawUrl, {required bool mirror}) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return const [];
    if (!mirror || !clean.startsWith('https://github.com/')) {
      return [clean];
    }
    return [
      for (final prefix in _mirrorPrefixes) '$prefix$clean',
      clean,
    ];
  }

  Future<File> _apkFileFor(AppReleaseInfo release) async {
    Directory? dir;
    try {
      final list = await getExternalCacheDirectories();
      if (list != null && list.isNotEmpty) dir = list.first;
    } catch (_) {}
    dir ??= await getTemporaryDirectory();
    final safeVer = release.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return File('${dir.path}/xingchen_v$safeVer.apk');
  }

  /// 检查某个版本是否已在本地下载完整
  Future<File?> findDownloadedApk(AppReleaseInfo release) async {
    try {
      final f = await _apkFileFor(release);
      if (!await f.exists()) return null;
      final len = await f.length();
      if (len <= 0) return null;
      if (release.apkSize > 0 && len != release.apkSize) return null;
      return f;
    } catch (_) {
      return null;
    }
  }

  /// 下载 APK 到缓存目录，支持进度回调、取消与国内镜像失败回退
  Future<({String? path, String error, bool cancelled})> downloadApk(
    AppReleaseInfo release, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    if (!release.hasApk) {
      return (path: null, error: '该版本暂未附带 APK 安装包', cancelled: false);
    }
    final target = await _apkFileFor(release);
    final tmp = File('${target.path}.part');
    final candidates = buildDownloadUrls(release.apkUrl, mirror: useMirror);
    String lastErr = '下载失败';

    final dlDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(minutes: 10),
        followRedirects: true,
        headers: const {'User-Agent': 'XingChen-App'},
      ),
    );

    for (final url in candidates) {
      if (cancelToken?.isCancelled == true) {
        return (path: null, error: '已取消下载', cancelled: true);
      }
      try {
        if (await tmp.exists()) await tmp.delete();
        Log.i('update', '开始下载 APK url=$url');
        await dlDio.download(
          url,
          tmp.path,
          cancelToken: cancelToken,
          onReceiveProgress: (rec, tot) {
            final effectiveTotal = tot > 0 ? tot : release.apkSize;
            onProgress(rec, effectiveTotal);
          },
        );
        final len = await tmp.length();
        if (len < 1024 * 1024) {
          lastErr = '下载文件不完整（仅 $len 字节）';
          continue;
        }
        if (await target.exists()) await target.delete();
        await tmp.rename(target.path);
        Log.i('update', '下载 APK 完成 path=${target.path} bytes=$len');
        return (path: target.path, error: '', cancelled: false);
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {}
          return (path: null, error: '已取消下载', cancelled: true);
        }
        lastErr = e.message ?? '下载失败';
        Log.i('update', '下载线路失败 url=$url err=$lastErr');
      } catch (e) {
        lastErr = '$e';
        Log.i('update', '下载异常 url=$url err=$e');
      }
    }

    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    return (path: null, error: '下载失败：$lastErr', cancelled: false);
  }

  /// 清理已下载的 APK 缓存
  Future<void> clearDownloadedApk(AppReleaseInfo release) async {
    try {
      final f = await _apkFileFor(release);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 调起 Android 系统安装器安装本地 APK
  Future<({bool ok, bool needPermission, String error})> installApk(
    String path,
  ) async {
    try {
      final res = await _ch.invokeMapMethod<String, dynamic>(
        'installApk',
        {'path': path},
      );
      if (res == null) {
        return (ok: false, needPermission: false, error: '调起安装器失败');
      }
      return (
        ok: res['ok'] == true,
        needPermission: res['needPermission'] == true,
        error: (res['error'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, needPermission: false, error: '调起安装器异常：$e');
    }
  }

  Future<bool> openUrl(String url) async {
    try {
      return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

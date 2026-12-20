import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'log.dart';
import 'smoke_config.dart';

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

/// 应用内检查更新、启动静默检测、下载 APK（国内镜像加速 + 绕开 GitHub API 限流）与调起系统安装器服务
class UpdateService extends ChangeNotifier {
  UpdateService._();
  static final UpdateService I = UpdateService._();

  static const _ch = MethodChannel('top.syncwe.sw_app/update');
  static const String defaultRepo = 'Xinzhikab/xingchen-app';
  static const String _prefUseMirror = 'update_use_mirror';
  static const String _prefIgnoredVersion = 'update_ignored_version';
  static const String _prefAutoCheck = 'update_auto_check';
  static const List<String> _mirrorPrefixes = [
    'https://gh-proxy.com/',
    'https://ghfast.top/',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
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
  bool autoCheckEnabled = !kSmokeBuild;
  String ignoredVersion = '';
  List<AppReleaseInfo> releases = const [];
  DateTime? lastCheckedAt;
  bool _loaded = false;
  bool _popupShownThisSession = false;

  AppReleaseInfo? get latestRelease =>
      releases.isNotEmpty ? releases.first : null;

  bool get hasUpdate {
    final latest = latestRelease;
    if (latest == null || currentVersion.isEmpty) return false;
    return compareVersions(latest.version, currentVersion) > 0;
  }

  /// 是否应在启动时弹出更新提示（存在新版本且未被用户标记忽略）
  bool get shouldPromptUpdate {
    if (!hasUpdate) return false;
    final latest = latestRelease!;
    if (ignoredVersion.isEmpty) return true;
    return normalizeVersion(latest.version) != normalizeVersion(ignoredVersion);
  }

  /// 标记本次启动弹窗已展示（返回 true 表示首次触发，false 表示本次启动已弹过）
  bool consumeStartupPrompt() {
    if (_popupShownThisSession) return false;
    _popupShownThisSession = true;
    return true;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      useMirror = prefs.getBool(_prefUseMirror) ?? true;
      autoCheckEnabled = !kSmokeBuild && (prefs.getBool(_prefAutoCheck) ?? true);
      ignoredVersion = (prefs.getString(_prefIgnoredVersion) ?? '').trim();
    } catch (_) {}
    await loadCurrentVersion();
    notifyListeners();
  }

  Future<void> setUseMirror(bool v) async {
    useMirror = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefUseMirror, v);
    } catch (_) {}
  }

  Future<void> setAutoCheckEnabled(bool v) async {
    if (kSmokeBuild) return;
    autoCheckEnabled = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefAutoCheck, v);
    } catch (_) {}
  }

  Future<void> ignoreVersion(String version) async {
    ignoredVersion = normalizeVersion(version);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefIgnoredVersion, ignoredVersion);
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

  /// 启动静默检查更新（10 分钟防抖；优先走稳定线路，不打扰正常使用）。
  /// 发现未忽略的新版本时返回对应 [AppReleaseInfo]，否则返回 `null`。
  Future<AppReleaseInfo?> checkSilently({
    bool force = false,
    String repo = defaultRepo,
  }) async {
    if (kSmokeBuild) return null;
    await ensureLoaded();
    if (!autoCheckEnabled && !force) return null;
    final last = lastCheckedAt;
    if (!force &&
        last != null &&
        releases.isNotEmpty &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return shouldPromptUpdate ? latestRelease : null;
    }
    final res = await fetchReleases(repo: repo);
    if (res.releases.isEmpty) return null;
    return shouldPromptUpdate ? latestRelease : null;
  }

  /// 拉取 GitHub Releases 列表（API 优先；遇到 403 限流或网络受限时自动切换
  /// 无速率限制的 `releases.atom` + 国内加速镜像兜底，保证国内也能稳定拉取）。
  Future<({List<AppReleaseInfo> releases, String error})> fetchReleases({
    String repo = defaultRepo,
  }) async {
    if (kSmokeBuild) return (releases: const <AppReleaseInfo>[], error: '小测包已停用公网更新');
    await ensureLoaded();
    String apiErr = '';

    // 1. 优先尝试 GitHub REST API（含精确 APK 字节数）
    try {
      final resp = await _dio.get<dynamic>(
        'https://api.github.com/repos/$repo/releases',
        queryParameters: {'per_page': 10},
      );
      if (resp.statusCode == 200 && resp.data is List) {
        final list = <AppReleaseInfo>[];
        for (final raw in resp.data as List) {
          if (raw is! Map) continue;
          final m = Map<String, dynamic>.from(raw);
          if (m['draft'] == true) continue;
          final info = parseReleaseJson(m);
          if (info != null) list.add(info);
        }
        if (list.isNotEmpty) {
          releases = list;
          lastCheckedAt = DateTime.now();
          notifyListeners();
          Log.i(
            'update',
            '拉取 Releases(API) 成功 count=${list.length} latest=${list.first.tagName}',
          );
          return (releases: list, error: '');
        }
      } else {
        apiErr = resp.data is Map
            ? ((resp.data as Map)['message'] ?? 'HTTP ${resp.statusCode}')
                .toString()
            : 'HTTP ${resp.statusCode}';
        Log.i('update', 'GitHub API 不可用($apiErr)，自动切换 Atom 零限流通道');
      }
    } catch (e) {
      apiErr = '$e';
      Log.i('update', 'GitHub API 异常($e)，自动切换 Atom 零限流通道');
    }

    // 2. 零限流兜底：拉取 GitHub releases.atom（支持国内镜像加速，彻底绕开 60次/小时 API 限流）
    final atomRawUrl = 'https://github.com/$repo/releases.atom';
    final atomUrls = buildDownloadUrls(atomRawUrl, mirror: useMirror);
    final atomDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        responseType: ResponseType.plain,
        followRedirects: true,
        headers: const {'User-Agent': 'XingChen-App'},
      ),
    );
    for (final url in atomUrls) {
      try {
        final resp = await atomDio.get<String>(url);
        if (resp.statusCode == 200 && (resp.data ?? '').contains('<entry>')) {
          final list = parseReleasesAtomXml(resp.data!, repo: repo);
          if (list.isNotEmpty) {
            releases = list;
            lastCheckedAt = DateTime.now();
            notifyListeners();
            Log.i(
              'update',
              '拉取 Releases(Atom) 成功 url=$url count=${list.length} latest=${list.first.tagName}',
            );
            return (releases: list, error: '');
          }
        }
      } catch (e) {
        Log.i('update', 'Atom 线路失败 url=$url err=$e');
      }
    }

    final friendly = apiErr.toLowerCase().contains('rate limit')
        ? 'GitHub 接口限流且备用通道超时，请稍后重试'
        : '网络连接失败，请稍后重试';
    return (releases: const <AppReleaseInfo>[], error: friendly);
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

  /// 解析 GitHub `releases.atom` XML（纯方法，零 API 限流，便于单测）
  static List<AppReleaseInfo> parseReleasesAtomXml(
    String xml, {
    String repo = defaultRepo,
  }) {
    final out = <AppReleaseInfo>[];
    final entryRe = RegExp(r'<entry>([\s\S]*?)</entry>');
    final hrefRe = RegExp(r'<link[^>]+href="([^"]+)"');
    final titleRe = RegExp(r'<title[^>]*>([\s\S]*?)</title>');
    final updatedRe = RegExp(r'<updated>([^<]+)</updated>');
    final contentRe = RegExp(r'<content[^>]*>([\s\S]*?)</content>');
    final apkNameRe = RegExp(r'([A-Za-z0-9._-]+\.apk)');

    for (final m in entryRe.allMatches(xml)) {
      final block = m.group(1) ?? '';
      final htmlUrl = _unescapeXml(hrefRe.firstMatch(block)?.group(1) ?? '');
      var tag = '';
      final tagIdx = htmlUrl.indexOf('/releases/tag/');
      if (tagIdx >= 0) {
        tag = Uri.decodeComponent(
          htmlUrl.substring(tagIdx + '/releases/tag/'.length).trim(),
        );
      }
      if (tag.isEmpty) continue;

      final ver = normalizeVersion(tag);
      final title = _unescapeXml(titleRe.firstMatch(block)?.group(1) ?? '').trim();
      final updated = (updatedRe.firstMatch(block)?.group(1) ?? '').trim();
      final rawContent = contentRe.firstMatch(block)?.group(1) ?? '';
      final body = _htmlToPlainReleaseNotes(_unescapeXml(rawContent));

      final matchedApk = apkNameRe.firstMatch(body)?.group(1) ??
          apkNameRe.firstMatch(_unescapeXml(rawContent))?.group(1);
      final apkName = (matchedApk != null && matchedApk.isNotEmpty)
          ? matchedApk
          : 'XingChen-$tag-arm64.apk';
      final apkUrl =
          'https://github.com/$repo/releases/download/$tag/$apkName';

      out.add(AppReleaseInfo(
        tagName: tag,
        version: ver,
        name: title.isEmpty ? tag : title,
        body: body,
        publishedAt: updated,
        htmlUrl: htmlUrl.isNotEmpty
            ? htmlUrl
            : 'https://github.com/$repo/releases/tag/$tag',
        apkUrl: apkUrl,
        apkName: apkName,
        apkSize: 0,
      ));
    }
    return out;
  }

  static String _unescapeXml(String s) {
    return s
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }

  static String _htmlToPlainReleaseNotes(String html) {
    if (html.trim().isEmpty) return '';
    var text = html
        .replaceAll(RegExp(r'<li[^>]*>'), '• ')
        .replaceAll(RegExp(r'</li>'), '\n')
        .replaceAll(RegExp(r'</h[1-6]>'), '\n')
        .replaceAll(RegExp(r'</p>'), '\n')
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = _unescapeXml(text);
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  /// 为启动更新弹窗提炼精简可读的更新日志（去掉 Markdown 符号与底部的 Full Changelog 链接）
  static String formatSummaryNotes(String rawBody) {
    if (rawBody.trim().isEmpty) return '包含新功能优化与体验提升，建议更新。';
    final lines = <String>[];
    for (final raw in rawBody.split('\n')) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('**Full Changelog**') ||
          line.startsWith('Full Changelog:')) {
        continue;
      }
      if (line.startsWith('## ')) continue;
      line = line
          .replaceFirst(RegExp(r'^#{1,6}\s*'), '')
          .replaceAll('**', '')
          .replaceAll('`', '');
      if (line.startsWith('- ')) {
        line = '• ${line.substring(2).trim()}';
      }
      lines.add(line);
    }
    return lines.isEmpty ? '包含新功能优化与体验提升，建议更新。' : lines.join('\n');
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
    if (kSmokeBuild) return null;
    try {
      final f = await _apkFileFor(release);
      if (!await f.exists()) return null;
      final len = await f.length();
      if (len < 1024 * 1024) return null;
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
    if (kSmokeBuild) return (path: null, error: '小测包已停用公网更新', cancelled: false);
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
    if (kSmokeBuild) return;
    try {
      final f = await _apkFileFor(release);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 调起 Android 系统安装器安装本地 APK
  Future<({bool ok, bool needPermission, String error})> installApk(
    String path,
  ) async {
    if (kSmokeBuild) return (ok: false, needPermission: false, error: '小测包已停用更新安装');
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
    if (kSmokeBuild) return false;
    try {
      return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

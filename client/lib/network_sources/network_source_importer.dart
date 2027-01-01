import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xingchen/kazumi/modules/plugin/plugin_http_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/plugins/plugins_controller.dart'
    show PluginCatalogLoader, PluginLoader;
import 'package:xingchen/kazumi/request/apis/plugin_catalog_api.dart';
import 'package:xingchen/kazumi/request/config/rules_repository_config.dart';

import 'network_source_models.dart';

export 'package:xingchen/kazumi/plugins/plugins_controller.dart'
    show PluginCatalogLoader, PluginLoader;

/// A trusted transport override for offline tests. Production transport checks
/// DNS, pins the validated address and validates every redirect before sending.
typedef NetworkRuleHttpFetcher = Future<Uint8List> Function(Uri uri);

class NetworkRuleParseResult {
  NetworkRuleParseResult({
    List<Plugin> plugins = const [],
    List<String> warnings = const [],
    List<String> errors = const [],
  }) : plugins = List.unmodifiable(plugins),
       warnings = List.unmodifiable(warnings),
       errors = List.unmodifiable(errors);

  final List<Plugin> plugins;
  final List<String> warnings;
  final List<String> errors;
}

class NetworkSourceImporter {
  NetworkSourceImporter({
    PluginCatalogLoader? catalogLoader,
    PluginLoader? pluginLoader,
    this.httpFetcher,
  }) : _catalogLoader = catalogLoader ?? PluginCatalogApi.getPluginList,
       _pluginLoader = pluginLoader ?? PluginCatalogApi.getPlugin;

  static const maxDownloadBytes = 5 * 1024 * 1024;
  static const downloadTimeout = Duration(seconds: 15);
  final PluginCatalogLoader _catalogLoader;
  final PluginLoader _pluginLoader;
  final NetworkRuleHttpFetcher? httpFetcher;

  NetworkRuleParseResult parseRulesText(String raw) {
    try {
      var text = raw.trim().replaceFirst(RegExp(r'^\uFEFF'), '').trim();
      if (text.isEmpty) return _failure('规则内容为空');
      if (text.startsWith('kazumi://')) text = text.substring(9);
      if (!text.startsWith('{') && !text.startsWith('[')) {
        try {
          text = utf8.decode(
            base64.decode(
              base64.normalize(text.replaceAll(RegExp(r'\s+'), '')),
            ),
          );
        } catch (_) {
          return _failure('规则内容不是有效的 JSON 或 Base64 编码');
        }
      }
      final decoded = jsonDecode(text);
      Object? entries = decoded;
      if (decoded is Map &&
          (decoded.containsKey('plugins') || decoded.containsKey('rules'))) {
        entries = decoded['plugins'] ?? decoded['rules'];
        if (entries is! List) return _failure('规则包装对象必须包含 plugins 或 rules 数组');
      }
      if (entries is Map) entries = [entries];
      if (entries is! List) return _failure('规则 JSON 必须是对象或数组');
      final plugins = <Plugin>[];
      final warnings = <String>[];
      final errors = <String>[];
      for (var i = 0; i < entries.length; i++) {
        final label = '第 ${i + 1} 条规则';
        try {
          final entry = entries[i];
          if (entry is! Map) throw const FormatException('必须是 JSON 对象');
          // A locally exported group carries wrapper metadata for each rule.
          final value = entry['plugin'] is Map ? entry['plugin'] as Map : entry;
          final plugin = Plugin.fromJson(Map<String, dynamic>.from(value));
          final issue = _validate(plugin);
          if (issue != null) {
            errors.add('$label：$issue');
            continue;
          }
          if (plugin.requiresNewerClient) {
            warnings.add('$label（${plugin.name}）：规则 API 版本过高，请升级客户端后导入');
            continue;
          }
          plugins.add(plugin);
        } catch (_) {
          errors.add('$label：字段类型或 API 版本格式无效');
        }
      }
      return NetworkRuleParseResult(
        plugins: plugins,
        warnings: warnings,
        errors: errors,
      );
    } catch (_) {
      return _failure('规则 JSON 格式损坏，无法解析');
    }
  }

  NetworkRuleParseResult parseRulesBytes(
    Uint8List bytes, {
    int maxBytes = maxDownloadBytes,
  }) {
    if (maxBytes < 0 || bytes.length > maxBytes) {
      return _failure('规则文件超过大小上限（$maxBytes 字节）');
    }
    try {
      return parseRulesText(utf8.decode(bytes));
    } on FormatException {
      return _failure('规则文件必须使用有效的 UTF-8 编码');
    }
  }

  Future<List<PluginHTTPItem>> fetchRepositoryCatalog(String repositoryUrl) {
    final repository = RulesRepositoryConfig.normalizeForStorage(repositoryUrl);
    return _catalogLoader(repository);
  }

  Future<NetworkRuleParseResult> downloadFromRepository(
    String repositoryUrl,
    List<String> pluginNames,
  ) async {
    final String repository;
    try {
      repository = RulesRepositoryConfig.normalizeForStorage(repositoryUrl);
    } on FormatException {
      return _failure('规则仓库地址无效，请输入 HTTP/HTTPS 规则目录地址');
    }
    final names = pluginNames
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    final results = List<NetworkRuleParseResult?>.filled(names.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < names.length) {
        final index = next++;
        try {
          final plugin = await _pluginLoader(repository, names[index]);
          results[index] = parseRulesText(
            jsonEncode(NetworkSourceRule.pluginJson(plugin)),
          );
        } catch (_) {
          results[index] = _failure('规则「${names[index]}」下载失败，请检查网络或仓库');
        }
      }
    }

    await Future.wait(List.generate(names.length.clamp(0, 4), (_) => worker()));
    return NetworkRuleParseResult(
      plugins: [for (final result in results) ...result!.plugins],
      warnings: [for (final result in results) ...result!.warnings],
      errors: [for (final result in results) ...result!.errors],
    );
  }

  Future<NetworkRuleParseResult> importFromUrl(String url) async {
    try {
      final uri = _publicUri(url);
      final bytes = await (httpFetcher?.call(uri) ?? _fetchPublic(uri)).timeout(
        downloadTimeout,
      );
      return parseRulesBytes(bytes);
    } on FormatException catch (error) {
      return _failure(error.message);
    } on TimeoutException {
      return _failure('规则下载超时（15 秒），请稍后重试');
    } catch (_) {
      return _failure('规则下载失败，请检查网络或 URL');
    }
  }

  String? _validate(Plugin plugin) {
    if (plugin.name.trim().isEmpty) return '规则名称 name 不能为空';
    if (int.tryParse(plugin.api) == null || int.parse(plugin.api) < 1) {
      return '规则 API 版本必须是正整数';
    }
    if (!_httpUrl(plugin.baseUrl)) return 'baseURL 必须是有效的 HTTP/HTTPS URL';
    final searchUrl = plugin.usesApiSearch
        ? plugin.searchApiConfig.request.url
        : plugin.searchURL;
    if (!_httpUrl(searchUrl)) {
      return plugin.usesApiSearch
          ? 'API 搜索地址 searchApiConfig.request.url 必须是有效的 HTTP/HTTPS URL'
          : 'searchURL 必须是有效的 HTTP/HTTPS URL';
    }
    return null;
  }

  static bool _httpUrl(String value) {
    if (value.trim().isEmpty || RegExp(r'\s').hasMatch(value)) return false;
    try {
      final uri = Uri.parse(value);
      return (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.hasAuthority &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          uri.port > 0 &&
          uri.port <= 65535;
    } on FormatException {
      return false;
    }
  }

  static Uri _publicUri(String value) {
    if (!_httpUrl(value.trim())) {
      throw const FormatException('规则地址必须是有效的 HTTP/HTTPS URL，且不能包含账号密码');
    }
    final uri = Uri.parse(value.trim());
    final host = uri.host
        .toLowerCase()
        .replaceAll(RegExp(r'^\[|\]$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    final address = InternetAddress.tryParse(host);
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        host.contains('%') ||
        (address != null && !_isPublic(address)) ||
        (address == null && RegExp(r'^[0-9.]+$').hasMatch(host))) {
      throw const FormatException('不允许从 localhost 或内网、私有 IP 地址导入规则');
    }
    return uri;
  }

  static bool _isPublic(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 16) {
      if (b.take(10).every((v) => v == 0) && b[10] == 255 && b[11] == 255) {
        return _isPublic(
          InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))),
        );
      }
      // Only global unicast, excluding tunnelling and documentation ranges.
      return b[0] & 0xe0 == 0x20 &&
          !(b[0] == 0x20 && b[1] == 0x02) &&
          !(b[0] == 0x20 &&
              b[1] == 0x01 &&
              (b[2] < 2 || (b[2] == 0x0d && b[3] == 0xb8)));
    }
    return !(b[0] == 0 ||
        b[0] == 10 ||
        b[0] == 127 ||
        b[0] >= 224 ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
        (b[0] == 169 && b[1] == 254) ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 &&
            (b[1] == 168 || (b[1] == 0 && (b[2] == 0 || b[2] == 2)))) ||
        (b[0] == 198 &&
            (b[1] == 18 || b[1] == 19 || (b[1] == 51 && b[2] == 100))) ||
        (b[0] == 203 && b[1] == 0 && b[2] == 113));
  }

  static Future<Uint8List> _fetchPublic(Uri initial) async {
    final client = HttpClient()..connectionTimeout = downloadTimeout;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      _publicUri(uri.toString());
      final host = uri.host.replaceAll(RegExp(r'^\[|\]$'), '');
      final literal = InternetAddress.tryParse(host);
      final addresses = literal == null
          ? await InternetAddress.lookup(host)
          : [literal];
      if (addresses.isEmpty ||
          addresses.any((address) => !_isPublic(address))) {
        throw const FormatException('规则域名解析到内网或非公共 IP 地址，已阻止下载');
      }
      return Socket.startConnect(addresses.first, uri.port);
    };
    Future<Uint8List> download() async {
      var uri = initial;
      for (var redirects = 0; redirects <= 5; redirects++) {
        _publicUri(uri.toString());
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final response = await request.close();
        if ({301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw const FormatException('规则下载重定向缺少地址');
          uri = _publicUri(uri.resolve(location).toString());
          // Do not drain an unbounded redirect body; close with the client.
          continue;
        }
        if (response.statusCode != HttpStatus.ok) {
          throw const FormatException('规则下载失败，服务器未返回 HTTP 200');
        }
        if (response.contentLength > maxDownloadBytes) {
          throw const FormatException('规则下载超过 5 MiB 大小上限');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (bytes.length + chunk.length > maxDownloadBytes) {
            throw const FormatException('规则下载超过 5 MiB 大小上限');
          }
          bytes.add(chunk);
        }
        return bytes.takeBytes();
      }
      throw const FormatException('规则下载重定向次数过多');
    }

    try {
      return await download().timeout(downloadTimeout);
    } finally {
      client.close(force: true);
    }
  }

  static NetworkRuleParseResult _failure(String message) =>
      NetworkRuleParseResult(errors: [message]);
}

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
import 'network_source_url.dart';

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
    this.dnsLookup = InternetAddress.lookup,
  }) : _catalogLoader = catalogLoader,
       _pluginLoader = pluginLoader;

  static const maxDownloadBytes = 5 * 1024 * 1024;
  static const downloadTimeout = Duration(seconds: 15);
  static const maxRules = 200;
  final PluginCatalogLoader? _catalogLoader;
  final PluginLoader? _pluginLoader;
  final NetworkSourceDnsLookup dnsLookup;
  final NetworkRuleHttpFetcher? httpFetcher;

  NetworkRuleParseResult parseRulesText(String raw) {
    try {
      if (raw.length > maxDownloadBytes ||
          utf8.encode(raw).length > maxDownloadBytes) {
        return _failure('规则内容超过 5 MiB 大小上限');
      }
      var text = raw.trim().replaceFirst(RegExp(r'^\uFEFF'), '').trim();
      if (text.isEmpty) return _failure('规则内容为空');
      if (text.startsWith('kazumi://')) text = text.substring(9);
      if (!text.startsWith('{') && !text.startsWith('[')) {
        try {
          final decodedBytes = base64.decode(
            base64.normalize(text.replaceAll(RegExp(r'\s+'), '')),
          );
          if (decodedBytes.length > maxDownloadBytes) {
            return _failure('解码后的规则内容超过 5 MiB 大小上限');
          }
          text = utf8.decode(decodedBytes);
        } catch (_) {
          return _failure('规则内容不是有效的 JSON 或 Base64 编码');
        }
      }
      if (utf8.encode(text).length > maxDownloadBytes) {
        return _failure('解码后的规则内容超过 5 MiB 大小上限');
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
      if (entries.length > maxRules) return _failure('单次最多导入 200 条规则');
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
    final uri = publicNetworkSourceUri(
      RulesRepositoryConfig.catalogUri(repository).toString(),
    );
    final loader = _catalogLoader;
    return loader != null
        ? loader(repository)
        : _fetchBytes(uri).then(
            (bytes) =>
                PluginCatalogApi.parsePluginList(utf8.decode(bytes)).items,
          );
  }

  Future<NetworkRuleParseResult> downloadFromRepository(
    String repositoryUrl,
    List<String> pluginNames,
  ) async {
    final String repository;
    try {
      repository = RulesRepositoryConfig.normalizeForStorage(repositoryUrl);
      publicNetworkSourceUri(
        RulesRepositoryConfig.catalogUri(repository).toString(),
      );
    } on FormatException {
      return _failure('规则仓库地址无效，请输入 HTTP/HTTPS 规则目录地址');
    }
    final names = pluginNames
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    if (names.length > maxRules) return _failure('单次最多导入 200 条规则');
    final results = List<NetworkRuleParseResult?>.filled(names.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < names.length) {
        final index = next++;
        try {
          final uri = publicNetworkSourceUri(
            RulesRepositoryConfig.ruleUri(repository, names[index]).toString(),
          );
          final loader = _pluginLoader;
          results[index] = loader == null
              ? parseRulesBytes(await _fetchBytes(uri))
              : parseRulesText(
                  jsonEncode(
                    NetworkSourceRule.pluginJson(
                      await loader(repository, names[index]),
                    ),
                  ),
                );
        } on FormatException catch (error) {
          results[index] = _failure(error.message);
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
      final uri = publicNetworkSourceUri(url.trim());
      final bytes = await _fetchBytes(uri);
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
    if (!_publicUrl(plugin.baseUrl)) return 'baseURL 必须是有效的公网 HTTP/HTTPS URL';
    final searchUrl = plugin.usesApiSearch
        ? plugin.searchApiConfig.request.url
        : plugin.searchURL;
    if (!_publicUrl(searchUrl)) {
      return plugin.usesApiSearch
          ? 'API 搜索地址 searchApiConfig.request.url 必须是有效的公网 HTTP/HTTPS URL'
          : 'searchURL 必须是有效的公网 HTTP/HTTPS URL';
    }
    if (plugin.usesApiSearch &&
        plugin.searchURL.isNotEmpty &&
        !_publicUrl(plugin.searchURL)) {
      return 'searchURL 必须是有效的公网 HTTP/HTTPS URL';
    }
    return null;
  }

  static bool _publicUrl(String value) {
    try {
      publicNetworkSourceUri(value);
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<Uint8List> _fetchBytes(Uri uri) async {
    final bytes = await (httpFetcher?.call(uri) ?? _fetchPublic(uri)).timeout(
      downloadTimeout,
    );
    if (bytes.length > maxDownloadBytes) {
      throw const FormatException('规则下载超过 5 MiB 大小上限');
    }
    return bytes;
  }

  Future<Uint8List> _fetchPublic(Uri initial) async {
    final client = HttpClient()..connectionTimeout = downloadTimeout;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      publicNetworkSourceUri(uri.toString());
      final host = uri.host.replaceAll(RegExp(r'^\[|\]$'), '');
      final literal = InternetAddress.tryParse(host);
      final addresses = literal == null ? await dnsLookup(host) : [literal];
      if (addresses.isEmpty ||
          addresses.any(
            (address) => !(literal == null
                ? isAllowedResolvedNetworkSourceAddress(address)
                : isPublicNetworkSourceAddress(address)),
          )) {
        throw const FormatException('规则域名解析到内网或非公共 IP 地址，已阻止下载');
      }
      return Socket.startConnect(addresses.first, uri.port);
    };
    Future<Uint8List> download() async {
      var uri = initial;
      for (var redirects = 0; redirects <= 5; redirects++) {
        publicNetworkSourceUri(uri.toString());
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final response = await request.close();
        if ({301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw const FormatException('规则下载重定向缺少地址');
          uri = publicNetworkSourceUri(uri.resolve(location).toString());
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

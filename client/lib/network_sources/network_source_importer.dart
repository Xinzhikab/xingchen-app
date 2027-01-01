import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:xingchen/kazumi/modules/plugin/plugin_http_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/plugins/plugins_controller.dart'
    show PluginCatalogLoader, PluginLoader;
import 'package:xingchen/kazumi/request/apis/plugin_catalog_api.dart';
import 'package:xingchen/kazumi/request/config/rules_repository_config.dart';
import 'package:xingchen/kazumi/request/config/api_endpoints.dart';

import 'network_source_diagnostics.dart';

import 'network_source_models.dart';
import 'network_source_url.dart';

export 'package:xingchen/kazumi/plugins/plugins_controller.dart'
    show PluginCatalogLoader, PluginLoader;

/// A trusted transport override for offline tests. Production transport checks
/// DNS, pins the validated address and validates every redirect before sending.
typedef NetworkRuleHttpFetcher = Future<Uint8List> Function(Uri uri);

/// Test seam for exercising the real connection factory without a TLS server.
typedef NetworkRuleSecureSocketUpgrader = Future<SecureSocket> Function(
  Socket socket, {
  required String host,
});

class NetworkRuleParseResult {
  NetworkRuleParseResult({
    List<Plugin> plugins = const [],
    List<String> warnings = const [],
    List<String> errors = const [],
    List<Object> failures = const [],
  }) : plugins = List.unmodifiable(plugins),
       warnings = List.unmodifiable(warnings),
       errors = List.unmodifiable(errors),
       failures = List.unmodifiable(failures);

  final List<Plugin> plugins;
  final List<String> warnings;
  final List<String> errors;

  /// Causes are consumed only by the redacted diagnostic classifier.
  final List<Object> failures;
}

class NetworkSourceImporter {
  NetworkSourceImporter({
    PluginCatalogLoader? catalogLoader,
    PluginLoader? pluginLoader,
    this.httpFetcher,
    this.dnsLookup = InternetAddress.lookup,
    this.secureSocketUpgrader = SecureSocket.secure,
  }) : _catalogLoader = catalogLoader,
       _pluginLoader = pluginLoader;

  static const maxDownloadBytes = 5 * 1024 * 1024;
  static const downloadTimeout = Duration(seconds: 15);
  static const maxRules = 200;
  final PluginCatalogLoader? _catalogLoader;
  final PluginLoader? _pluginLoader;
  final NetworkSourceDnsLookup dnsLookup;
  final NetworkRuleHttpFetcher? httpFetcher;
  @visibleForTesting
  final NetworkRuleSecureSocketUpgrader secureSocketUpgrader;

  String? _resolvedRoot;
  String? _resolvedRepository;
  String? _bundleRepository;
  List<Plugin> _bundle = const [];

  // Validate the original URL before rewriting; never discard unsafe user info.
  String _githubUrl(
    String input, {
    required bool directory,
    String ref = 'main',
  }) {
    if (input.trim().isEmpty) return '';
    final uri = publicNetworkSourceUri(input.trim());
    if (uri.host != 'github.com') return uri.toString();
    if (uri.hasQuery || uri.hasFragment || uri.hasPort) {
      throw const FormatException('GitHub 规则地址不能包含端口、查询参数或片段');
    }
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.length == 2) {
      return Uri.https(
        'raw.githubusercontent.com',
        '/${parts[0]}/${parts[1]}/$ref/',
      ).toString();
    }
    if (parts.length < 4 || !{'tree', 'blob', 'raw'}.contains(parts[2])) {
      throw const FormatException('请使用 GitHub 仓库、目录或规则文件链接');
    }
    final path = [parts[0], parts[1], ...parts.skip(3)];
    if (directory && path.last.toLowerCase() == 'index.json') path.removeLast();
    if (directory && parts[2] == 'tree') path.add('');
    return Uri(
      scheme: 'https',
      host: 'raw.githubusercontent.com',
      pathSegments: path,
    ).toString();
  }

  bool _bareGithub(String input) {
    final uri = Uri.tryParse(input.trim());
    return uri?.host == 'github.com' &&
        uri!.pathSegments.where((s) => s.isNotEmpty).length == 2;
  }

  String _repository(String input, {String ref = 'main'}) {
    final normalized = _githubUrl(input, directory: true, ref: ref);
    final uri = Uri.tryParse(normalized);
    if (uri != null &&
        uri.path.endsWith('.json') &&
        !uri.path.endsWith('/index.json')) {
      if (uri.hasQuery || uri.hasFragment) {
        throw const FormatException('规则仓库地址不能包含查询参数或片段');
      }
      return normalized;
    }
    return RulesRepositoryConfig.normalizeForStorage(normalized);
  }

  Uri _catalogUri(String repository) => repository.endsWith('.json')
      ? publicNetworkSourceUri(repository)
      : RulesRepositoryConfig.catalogUri(repository);

  NetworkRuleParseResult parseRulesText(String raw) {
    try {
      if (raw.length > maxDownloadBytes ||
          utf8.encode(raw).length > maxDownloadBytes) {
        return _failure('规则内容超过 5 MiB 大小上限');
      }
      var text = raw.trim().replaceFirst(RegExp(r'^\uFEFF'), '').trim();
      final fence = RegExp(
        r'^```(?:json)?\s*\n?([\s\S]*?)\s*```$',
        caseSensitive: false,
      ).firstMatch(text);
      if (fence != null) text = fence.group(1)!.trim();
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
      if (entries.isNotEmpty &&
          entries.every(
            (entry) =>
                entry is Map &&
                entry['name'] is String &&
                !entry.containsKey('plugin') &&
                !entry.containsKey('baseURL') &&
                !entry.containsKey('searchURL') &&
                !entry.containsKey('searchApiConfig'),
          )) {
        return _failure('该链接似乎是规则仓库索引（index.json），请改点「拉取规则目录」');
      }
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
          final normalized = Map<String, dynamic>.from(value);
          for (final key in ['baseURL', 'searchURL']) {
            if (normalized[key] is String) {
              normalized[key] = (normalized[key] as String).trim();
            }
          }
          if (normalized['searchApiConfig'] case final Map config) {
            final copy = Map<String, dynamic>.from(config);
            if (copy['request'] case final Map request) {
              final requestCopy = Map<String, dynamic>.from(request);
              if (requestCopy['url'] is String) {
                requestCopy['url'] = (requestCopy['url'] as String).trim();
              }
              copy['request'] = requestCopy;
            }
            normalized['searchApiConfig'] = copy;
          }
          final plugin = Plugin.fromJson(normalized);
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
    final repository = _repository(repositoryUrl);
    publicNetworkSourceUri(_catalogUri(repository).toString());
    return _loadCatalog(repositoryUrl, repository);
  }

  Future<List<PluginHTTPItem>> _loadCatalog(
    String input,
    String repository,
  ) async {
    try {
      final loader = _catalogLoader;
      final List<PluginHTTPItem> items;
      _bundleRepository = null;
      _bundle = const [];
      if (loader != null) {
        items = await loader(repository);
      } else {
        final bytes = await _fetchBytes(_catalogUri(repository));
        final raw = utf8.decode(bytes);
        final decoded = jsonDecode(raw);
        if (decoded is List &&
            decoded.any((e) => e is Map && e.containsKey('baseURL'))) {
          final parsed = parseRulesText(raw);
          if (parsed.plugins.isEmpty) {
            throw const FormatException('规则集合中没有有效规则，请检查规则格式');
          }
          _bundleRepository = repository;
          _bundle = parsed.plugins;
          items = [
            for (final plugin in parsed.plugins)
              PluginHTTPItem.fromJson(NetworkSourceRule.pluginJson(plugin)),
          ];
        } else {
          try {
            items = PluginCatalogApi.parsePluginList(raw).items;
          } on FormatException {
            throw const FormatException('规则仓库目录格式无效或没有有效规则');
          }
        }
      }
      if (_bareGithub(input)) {
        _resolvedRoot = input.trim();
        _resolvedRepository = repository;
      }
      return items;
    } on _RuleHttpStatus catch (error) {
      if (error.status == 404 &&
          _bareGithub(input) &&
          repository == _repository(input)) {
        return _loadCatalog(input, _repository(input, ref: 'master'));
      }
      rethrow;
    }
  }

  Future<NetworkRuleParseResult> downloadFromRepository(
    String repositoryUrl,
    List<String> pluginNames,
  ) async {
    final String repository;
    try {
      repository = _resolvedRoot == repositoryUrl.trim()
          ? _resolvedRepository!
          : _repository(repositoryUrl);
      publicNetworkSourceUri(_catalogUri(repository).toString());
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
          final loader = _pluginLoader;
          if (_bundleRepository == repository) {
            final matches = _bundle
                .where((p) => p.name == names[index])
                .toList();
            results[index] = matches.isEmpty
                ? _failure('所选规则不在规则集合中')
                : NetworkRuleParseResult(plugins: matches);
            continue;
          }
          final uri = publicNetworkSourceUri(
            RulesRepositoryConfig.ruleUri(repository, names[index]).toString(),
          );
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
          results[index] = _failure(
            safeNetworkImportMessage(error.message),
            cause: error,
          );
        } catch (error) {
          results[index] = _failure(_downloadError(error), cause: error);
        }
      }
    }

    await Future.wait(List.generate(names.length.clamp(0, 4), (_) => worker()));
    return NetworkRuleParseResult(
      plugins: [for (final result in results) ...result!.plugins],
      warnings: [for (final result in results) ...result!.warnings],
      errors: [for (final result in results) ...result!.errors],
      failures: [for (final result in results) ...result!.failures],
    );
  }

  Future<NetworkRuleParseResult> importFromUrl(String url) async {
    try {
      final uri = publicNetworkSourceUri(_githubUrl(url, directory: false));
      final bytes = await _fetchBytes(uri);
      return parseRulesBytes(bytes);
    } on FormatException catch (error) {
      return _failure(safeNetworkImportMessage(error.message), cause: error);
    } on TimeoutException catch (error) {
      return _failure('规则下载超时，请稍后重试', cause: error);
    } catch (error) {
      return _failure(_downloadError(error), cause: error);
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

  String _downloadError(Object error) =>
      error is IOException || error is TimeoutException
      ? networkSourceFailure(error).message
      : '规则下载失败，请检查网络或 URL';

  bool _transportFailure(Object error) =>
      error is SocketException ||
      error is HandshakeException ||
      error is TimeoutException ||
      error is HttpException;

  Future<Uint8List> _fetchBytes(Uri uri) async {
    Future<Uint8List> fetch(
      Uri target, {
      Duration timeout = downloadTimeout,
    }) async {
      publicNetworkSourceUri(target.toString());
      final bytes =
          await (httpFetcher?.call(target) ??
                  _fetchPublic(target, timeout: timeout))
              .timeout(timeout);
      if (bytes.length > maxDownloadBytes) {
        throw const FormatException('规则下载超过 5 MiB 大小上限');
      }
      return bytes;
    }

    try {
      return await fetch(uri);
    } catch (error) {
      // Security/format/HTTP errors must never cause another request.
      if (!_transportFailure(error) ||
          uri.host != 'raw.githubusercontent.com' ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.userInfo.isNotEmpty ||
          httpFetcher != null ||
          _catalogLoader != null ||
          _pluginLoader != null) {
        rethrow;
      }
      final original = uri.toString();
      final parts = uri.pathSegments;
      final mirrors = [
        '${ApiEndpoints.ghProxyMirror}$original',
        if (parts.length >= 4 &&
            parts.every((part) => part.isNotEmpty) &&
            !parts[2].contains('@'))
          Uri(
            scheme: 'https',
            host: 'cdn.jsdelivr.net',
            pathSegments: [
              'gh',
              parts[0],
              '${parts[1]}@${parts[2]}',
              ...parts.skip(3),
            ],
          ).toString(),
        '${ApiEndpoints.ghfastMirror}$original',
        if (original.startsWith(ApiEndpoints.pluginShop))
          '${ApiEndpoints.gitcodeMirror}${original.substring(ApiEndpoints.pluginShop.length)}',
      ];
      for (var i = 0; i < mirrors.length; i++) {
        try {
          return await fetch(
            publicNetworkSourceUri(mirrors[i]),
            timeout: const Duration(seconds: 6),
          );
        } catch (mirrorError) {
          if ((!_transportFailure(mirrorError) &&
                  mirrorError is! _RuleHttpStatus) ||
              i == mirrors.length - 1) {
            rethrow;
          }
        }
      }
      rethrow;
    }
  }

  Future<Uint8List> _fetchPublic(
    Uri initial, {
    Duration timeout = downloadTimeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    var closed = false;
    final pendingConnections = <void Function()>{};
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
      if (closed) throw const SocketException('规则下载已结束');
      // Keep IPv4 first on mobile dual-stack networks; validate ALL addresses
      // before connecting, then await socket establishment (not just task creation).
      final ordered = [
        ...addresses.where((a) => a.type == InternetAddressType.IPv4),
        ...addresses.where((a) => a.type != InternetAddressType.IPv4),
      ];
      ConnectionTask<Socket>? active;
      var cancelled = false;
      Socket? connectingSocket;
      void cancel() {
        cancelled = true;
        connectingSocket?.destroy();
        active?.cancel();
      }

      pendingConnections.add(cancel);
      Future<Socket> connect() async {
        for (var i = 0; i < ordered.length; i++) {
          if (cancelled || closed) throw const SocketException('规则下载已取消');
          var abandoned = false;
          try {
            active = await Socket.startConnect(ordered[i], uri.port);
            final socket = active!.socket.then((socket) {
              if (abandoned || cancelled || closed) {
                socket.destroy();
                throw const SocketException('规则下载已取消');
              }
              return socket;
            });
            // Cancellation can race task creation; observe errors even if the
            // client stopped before it could await this attempt.
            socket.ignore();
            if (cancelled || closed) {
              active!.cancel();
              throw const SocketException('规则下载已取消');
            }
            final rawSocket = await socket.timeout(const Duration(seconds: 3));
            connectingSocket = rawSocket;
            if (uri.scheme == 'https') {
              // A custom connectionFactory owns TLS as well as TCP. Keep the
              // original host for SNI and certificate verification, not the IP.
              final handshake = secureSocketUpgrader(rawSocket, host: host)
                  .then((secureSocket) {
                    if (abandoned || cancelled || closed) {
                      secureSocket.destroy();
                      throw const SocketException('规则下载已取消');
                    }
                    return secureSocket;
                  });
              connectingSocket = await handshake.timeout(
                const Duration(seconds: 5),
              );
            }
            if (cancelled || closed) {
              throw const SocketException('规则下载已取消');
            }
            final connected = connectingSocket!;
            connectingSocket = null;
            pendingConnections.remove(cancel);
            return connected;
          } catch (_) {
            abandoned = true;
            connectingSocket?.destroy();
            connectingSocket = null;
            active?.cancel();
            if (i == ordered.length - 1 || cancelled || closed) rethrow;
          }
        }
        throw const SocketException('网络连接失败');
      }

      final connection = connect().whenComplete(() {
        pendingConnections.remove(cancel);
      });
      return ConnectionTask.fromSocket(connection, cancel);
    };
    Future<Uint8List> download() async {
      var uri = initial;
      for (var redirects = 0; redirects <= 5; redirects++) {
        publicNetworkSourceUri(uri.toString());
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'XingChen/1.1');
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/json, text/plain, */*',
        );
        final response = await request.close();
        if ({301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw const FormatException('规则下载重定向缺少地址');
          uri = publicNetworkSourceUri(uri.resolve(location).toString());
          // Do not drain an unbounded redirect body; close with the client.
          continue;
        }
        if (response.statusCode != HttpStatus.ok) {
          throw _RuleHttpStatus(response.statusCode);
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
      return await download().timeout(timeout);
    } finally {
      closed = true;
      for (final cancel in pendingConnections.toList()) {
        cancel();
      }
      client.close(force: true);
    }
  }

  static NetworkRuleParseResult _failure(String message, {Object? cause}) =>
      NetworkRuleParseResult(errors: [message], failures: [?cause]);
}

// Preserve FormatException handling while distinguishing only actual HTTP 404.
class _RuleHttpStatus extends FormatException {
  _RuleHttpStatus(this.status) : super('规则下载失败（HTTP $status）');
  final int status;
}

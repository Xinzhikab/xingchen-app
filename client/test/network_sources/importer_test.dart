import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/modules/plugin/plugin_http_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/request/config/api_endpoints.dart';
import 'package:xingchen/kazumi/request/config/rules_repository_config.dart';
import 'package:xingchen/network_sources/network_source_importer.dart';
import 'package:xingchen/network_sources/network_source_models.dart';

Map<String, dynamic> ruleJson(String name) => {
  'name': name,
  'api': '1',
  'baseURL': 'https://rules.example',
  'searchURL': 'https://rules.example/search?wd=@keyword',
};
Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

// A complete in-memory HTTP transport. No socket, DNS or external request.
class MemoryClient extends Fake implements HttpClient {
  final responses = <MemoryResponse>[];
  final requested = <Uri>[];
  final connectedSockets = <Socket>[];
  bool closed = false;
  final failures = <int, Object>{};
  final requestHeaders = <MemoryHeaders>[];
  bool validateConnections = false;
  Future<void> Function()? beforeConnect;
  void Function(ConnectionTask<Socket>)? connectionStarted;
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? connect;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? factory,
  ) => connect = factory;
  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  set findProxy(String Function(Uri)? proxy) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requested.add(url);
    if (failures[requested.length] case final Object error) throw error;
    if (validateConnections) {
      await beforeConnect?.call();
      final task = await connect!(url, null, null);
      connectionStarted?.call(task);
      connectedSockets.add(await task.socket);
    }
    final request = MemoryRequest(responses.removeAt(0));
    requestHeaders.add(request.headers);
    return request;
  }

  @override
  void close({bool force = false}) {
    closed = force;
  }
}

class MemorySocket extends Fake implements Socket {
  bool destroyed = false;
  @override
  void destroy() {
    destroyed = true;
  }
}

class MemorySecureSocket extends MemorySocket implements SecureSocket {}

Future<SecureSocket> memoryTls(Socket socket, {required String host}) async =>
    MemorySecureSocket();

class MemoryRequest extends Fake implements HttpClientRequest {
  MemoryRequest(this.response);
  final MemoryResponse response;
  @override
  final MemoryHeaders headers = MemoryHeaders(null);
  @override
  set followRedirects(bool value) {}
  @override
  Future<HttpClientResponse> close() async => response;
}

class MemoryHeaders extends Fake implements HttpHeaders {
  MemoryHeaders(this.location);
  final String? location;
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  String? value(String name) =>
      name == HttpHeaders.locationHeader ? location : null;
}

class MemoryResponse extends Stream<List<int>> implements HttpClientResponse {
  MemoryResponse({
    this.statusCode = 200,
    this.contentLength = -1,
    this.location,
    this.chunks = const [],
  });
  @override
  final int statusCode;
  @override
  final int contentLength;
  final String? location;
  final List<List<int>> chunks;
  @override
  HttpHeaders get headers => MemoryHeaders(location);
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable(chunks).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<NetworkRuleParseResult> importWithSockets(
  NetworkSourceImporter importer,
  MemoryClient client,
  Socket Function(InternetAddress, int) connect, {
  String url = 'https://repo.example/rule.json',
}) => IOOverrides.runZoned(
  () => HttpOverrides.runZoned(
    () => importer.importFromUrl(url),
    createHttpClient: (_) => client,
  ),
  socketStartConnect: (host, port, {sourceAddress, sourcePort = 0}) async =>
      ConnectionTask.fromSocket(
        Future<Socket>.value(connect(host as InternetAddress, port)),
        () {},
      ),
);

MemoryClient connectedClient() => MemoryClient()
  ..validateConnections = true
  ..responses.add(MemoryResponse(chunks: [bytes(jsonEncode(ruleJson('TLS')))]));

void main() {
  test('目录字段可选、数字版本和字符串时间戳兼容，名称必须有效', () {
    final item = PluginHTTPItem.fromJson({
      'name': '合成',
      'version': 2.1,
      'author': 123,
      'lastUpdate': '1700000000',
      'useNativePlayer': 'false',
    });
    expect(item.version, '2.1');
    expect(item.author, '123');
    expect(item.lastUpdate, 1700000000);
    expect(item.useNativePlayer, isTrue);
    final minimal = PluginHTTPItem.fromJson({'name': '最小'});
    expect(minimal.version, '');
    expect(minimal.author, '');
    expect(minimal.lastUpdate, 0);
    for (final name in [null, '', '  ', 12]) {
      expect(
        () => PluginHTTPItem.fromJson({'name': name}),
        throwsFormatException,
      );
    }
  });

  test('Markdown 围栏与 HTML/API 搜索 URL 首尾空白自动修剪', () {
    final custom = NetworkSourceImporter();
    for (final api in [false, true]) {
      final rule = {
        ...ruleJson('合成'),
        'baseURL': ' https://rules.example ',
        'searchURL': ' https://rules.example/search ',
        if (api) ...{
          'searchMode': 'api',
          'searchApiConfig': {
            'request': {'url': ' https://api.example/search '},
          },
        },
      };
      final result = custom.parseRulesText('```json\n${jsonEncode(rule)}\n```');
      expect(result.errors, isEmpty);
      expect(result.plugins.single.baseUrl, 'https://rules.example');
      expect(result.plugins.single.searchURL, 'https://rules.example/search');
      if (api) {
        expect(
          result.plugins.single.searchApiConfig.request.url,
          'https://api.example/search',
        );
      }
    }
  });

  test('目录误点直链给出明确操作提示，完整规则集合可作为仓库选择下载', () async {
    final requested = <Uri>[];
    var collection = false;
    final custom = NetworkSourceImporter(
      httpFetcher: (uri) async {
        requested.add(uri);
        return bytes(
          jsonEncode(
            collection
                ? [ruleJson('合成')]
                : [
                    {'name': '合成'},
                  ],
          ),
        );
      },
    );
    final result = await custom.importFromUrl(
      'https://repo.example/index.json',
    );
    expect(result.errors.single, '该链接似乎是规则仓库索引（index.json），请改点「拉取规则目录」');
    collection = true;
    for (final suffix in ['index.json', 'all.json']) {
      final repository = 'https://repo.example/$suffix';
      expect(
        (await custom.fetchRepositoryCatalog(repository)).single.name,
        '合成',
      );
      final before = requested.length;
      expect(
        (await custom.downloadFromRepository(repository, [
          '合成',
        ])).plugins.single.name,
        '合成',
      );
      expect(requested.length, before);
    }
  });

  test('GitHub tree/blob/raw/裸仓目录和直链转换不修改配置契约', () async {
    final repositories = <String>[];
    final urls = <String>[];
    final custom = NetworkSourceImporter(
      catalogLoader: (repository) async {
        repositories.add(repository);
        return [];
      },
      pluginLoader: (repository, name) async {
        repositories.add(repository);
        return Plugin.fromJson(ruleJson(name));
      },
      httpFetcher: (uri) async {
        urls.add(uri.toString());
        return bytes(jsonEncode(ruleJson('合成')));
      },
    );
    for (final suffix in [
      'tree/dev/sub',
      'blob/dev/sub/index.json',
      'raw/dev/sub/index.json',
    ]) {
      await custom.fetchRepositoryCatalog(
        'https://github.com/owner/repo/$suffix',
      );
      expect(
        repositories.last,
        'https://raw.githubusercontent.com/owner/repo/dev/sub/',
      );
    }
    await custom.fetchRepositoryCatalog('https://github.com/owner/repo');
    expect(
      repositories.last,
      'https://raw.githubusercontent.com/owner/repo/main/',
    );
    for (final type in ['blob', 'raw']) {
      await custom.importFromUrl(
        'https://github.com/owner/repo/$type/dev/sub/rule.json',
      );
      expect(
        urls.last,
        'https://raw.githubusercontent.com/owner/repo/dev/sub/rule.json',
      );
    }
    expect(
      () => RulesRepositoryConfig.normalizeForStorage(
        'https://github.com/owner/repo',
      ),
      throwsFormatException,
    );
  });

  test('裸仓 main 仅在 HTTP 404 时回退 master，后续规则沿用 master', () async {
    final client = MemoryClient()
      ..responses.addAll([
        MemoryResponse(statusCode: 404),
        MemoryResponse(chunks: [bytes('[{"name":"合成"}]')]),
        MemoryResponse(chunks: [bytes(jsonEncode(ruleJson('合成')))]),
      ]);
    final custom = NetworkSourceImporter();
    await HttpOverrides.runZoned(() async {
      expect(
        (await custom.fetchRepositoryCatalog('https://github.com/owner/repo/'))
            .single
            .name,
        '合成',
      );
      expect(
        (await custom.downloadFromRepository('https://github.com/owner/repo/', [
          '合成',
        ])).plugins,
        hasLength(1),
      );
    }, createHttpClient: (_) => client);
    expect(
      client.requested.map((u) => u.path),
      [
        '/owner/repo/main/index.json',
        '/owner/repo/master/index.json',
        '/owner/repo/master/%E5%90%88%E6%88%90.json',
      ].map((p) => Uri.parse(p).path),
    );
  });

  test('Raw 传输失败按新顺序回退且跳过镜像 HTTP 502，官方保留 GitCode', () async {
    for (final official in [false, true]) {
      final url = official
          ? '${ApiEndpoints.pluginShop}index.json'
          : 'https://raw.githubusercontent.com/owner/repo/main/sub/index.json';
      final client = MemoryClient()
        ..failures.addAll({
          1: const SocketException('synthetic'),
          3: const HandshakeException('synthetic'),
          if (official) 4: TimeoutException('synthetic'),
        })
        ..responses.addAll([
          MemoryResponse(statusCode: 502),
          MemoryResponse(chunks: [bytes('[{"name":"合成"}]')]),
        ]);
      await HttpOverrides.runZoned(() async {
        expect(
          (await NetworkSourceImporter().fetchRepositoryCatalog(url))
              .single
              .name,
          '合成',
        );
      }, createHttpClient: (_) => client);
      expect(client.requested.map((u) => u.toString()), [
        url,
        'https://gh-proxy.org/$url',
        official
            ? 'https://cdn.jsdelivr.net/gh/Predidit/KazumiRules@main/index.json'
            : 'https://cdn.jsdelivr.net/gh/owner/repo@main/sub/index.json',
        'https://ghfast.top/$url',
        if (official) '${ApiEndpoints.gitcodeMirror}index.json',
      ]);
      expect(
        client.requestHeaders.last.values[HttpHeaders.userAgentHeader],
        'XingChen/1.1',
      );
      expect(
        client.requestHeaders.last.values[HttpHeaders.acceptHeader],
        'application/json, text/plain, */*',
      );
    }
  });

  test('Raw 查询凭据和片段的传输异常仅保留原站错误，用户信息在请求前拒绝', () async {
    for (final suffix in [
      '?token=synthetic-credential',
      '#synthetic-fragment',
      '?',
      '#',
    ]) {
      for (final error in <Object>[
        const SocketException('synthetic'),
        const HandshakeException('synthetic'),
        const HttpException('synthetic'),
        TimeoutException('synthetic'),
      ]) {
        final url = '${ApiEndpoints.pluginShop}rule.json$suffix';
        final client = MemoryClient()..failures[1] = error;
        final result = await HttpOverrides.runZoned(
          () => NetworkSourceImporter().importFromUrl(url),
          createHttpClient: (_) => client,
        );
        expect(client.requested, [Uri.parse(url)]);
        expect(result.plugins, isEmpty);
        expect(result.failures.single, same(error));
        expect(result.errors.single, isNot(contains('synthetic')));
      }
    }
    final client = MemoryClient()
      ..failures[1] = const SocketException('synthetic');
    final result = await HttpOverrides.runZoned(
      () => NetworkSourceImporter().importFromUrl(
        'https://synthetic:credential@raw.githubusercontent.com/o/r/main/rule.json',
      ),
      createHttpClient: (_) => client,
    );
    expect(client.requested, isEmpty);
    expect(result.errors, isNotEmpty);
  });

  test('Raw 的私网 DNS/404/超限/私网重定向禁止镜像，镜像也不能绕过 DNS 拦截', () async {
    for (final scenario in ['dns', '404', 'size', 'redirect', 'mirror_dns']) {
      final client = MemoryClient()
        ..validateConnections = ['dns', 'mirror_dns'].contains(scenario);
      if (scenario == 'mirror_dns') {
        client.failures[1] = const SocketException('synthetic');
      }
      client.responses.add(switch (scenario) {
        '404' => MemoryResponse(statusCode: 404),
        'size' => MemoryResponse(
          contentLength: NetworkSourceImporter.maxDownloadBytes + 1,
        ),
        'redirect' => MemoryResponse(
          statusCode: 302,
          location: 'http://127.0.0.1/a',
        ),
        _ => MemoryResponse(),
      });
      final custom = NetworkSourceImporter(
        secureSocketUpgrader: memoryTls,
        dnsLookup: (_) async => [InternetAddress('192.168.1.2')],
      );
      final result = await HttpOverrides.runZoned(
        () => custom.importFromUrl(
          'https://raw.githubusercontent.com/owner/repo/main/rule.json',
        ),
        createHttpClient: (_) => client,
      );
      expect(result.errors, isNotEmpty);
      if (scenario == '404') expect(result.errors.single, contains('HTTP 404'));
      expect(client.requested, hasLength(scenario == 'mirror_dns' ? 2 : 1));
    }
  });

  test('注入传输失败和普通域名传输失败保持单次请求', () async {
    var calls = 0;
    final custom = NetworkSourceImporter(
      httpFetcher: (_) async {
        calls++;
        throw const SocketException('synthetic');
      },
    );
    await custom.importFromUrl(
      'https://raw.githubusercontent.com/o/r/main/a.json',
    );
    expect(calls, 1);
    final client = MemoryClient()
      ..failures[1] = const HttpException('synthetic');
    await HttpOverrides.runZoned(
      () =>
          NetworkSourceImporter().importFromUrl('https://repo.example/a.json'),
      createHttpClient: (_) => client,
    );
    expect(client.requested, hasLength(1));
  });

  for (final scheme in ['https', 'http']) {
    test('$scheme 连接工厂仅 HTTPS 升级 TLS 且使用域名 SNI', () async {
      final raw = MemorySocket();
      final secure = MemorySecureSocket();
      var upgrades = 0;
      final client = connectedClient();
      final custom = NetworkSourceImporter(
        dnsLookup: (host) async {
          expect(host, 'repo.example');
          return [InternetAddress('8.8.8.8')];
        },
        secureSocketUpgrader: (socket, {required host}) async {
          upgrades++;
          expect(socket, same(raw));
          expect(host, 'repo.example');
          expect(InternetAddress.tryParse(host), isNull);
          return secure;
        },
      );
      final result = await importWithSockets(custom, client, (address, port) {
        expect(address.address, '8.8.8.8');
        expect(port, scheme == 'https' ? 443 : 80);
        return raw;
      }, url: '$scheme://repo.example/rule.json');
      expect(result.plugins.single.name, 'TLS');
      expect(upgrades, scheme == 'https' ? 1 : 0);
      expect(
        client.connectedSockets.single,
        same(scheme == 'https' ? secure : raw),
      );
      expect(raw.destroyed, isFalse);
      expect(secure.destroyed, isFalse);
    });
  }

  test('TLS 握手失败立即销毁 rawSocket 再尝试下一个已校验 IP', () async {
    final sockets = [MemorySocket(), MemorySocket()];
    final attempts = <String>[];
    var upgrades = 0;
    final custom = NetworkSourceImporter(
      dnsLookup: (_) async => [
        InternetAddress('8.8.8.8'),
        InternetAddress('1.1.1.1'),
      ],
      secureSocketUpgrader: (socket, {required host}) async {
        expect(host, 'repo.example');
        expect(socket, same(sockets[upgrades]));
        if (upgrades++ == 0) throw const HandshakeException('synthetic');
        expect(sockets.first.destroyed, isTrue);
        return MemorySecureSocket();
      },
    );
    final result = await importWithSockets(custom, connectedClient(), (ip, _) {
      attempts.add(ip.address);
      if (attempts.length == 2) expect(sockets.first.destroyed, isTrue);
      return sockets[attempts.length - 1];
    });
    expect(attempts, ['8.8.8.8', '1.1.1.1']);
    expect(upgrades, 2);
    expect(result.plugins.single.name, 'TLS');
    expect(sockets.last.destroyed, isFalse);
  });

  for (final end in ['timeout', 'cancel', 'close']) {
    testWidgets('TLS $end 清理底层连接与迟到 SecureSocket', (tester) async {
      final raw = MemorySocket();
      final lateSecure = MemorySecureSocket();
      final pending = Completer<SecureSocket>();
      var upgrades = 0;
      var attempts = 0;
      ConnectionTask<Socket>? task;
      final client = connectedClient()
        ..connectionStarted = (value) {
          task = value;
        }
        ..beforeConnect = end == 'close'
            ? () => Future<void>.delayed(const Duration(seconds: 13))
            : null;
      final custom = NetworkSourceImporter(
        dnsLookup: (_) async => [
          InternetAddress('8.8.8.8'),
          if (end == 'timeout') InternetAddress('1.1.1.1'),
        ],
        secureSocketUpgrader: (socket, {required host}) {
          expectSync(host, 'repo.example');
          if (upgrades++ == 0) return pending.future;
          expectSync(raw.destroyed, isTrue);
          return Future.value(MemorySecureSocket());
        },
      );
      final work = importWithSockets(custom, client, (_, _) {
        attempts++;
        return attempts == 1 ? raw : MemorySocket();
      });
      await tester.pump();
      if (end == 'close') await tester.pump(const Duration(seconds: 13));
      expect(
        upgrades,
        1,
        reason:
            'attempts=$attempts requested=${client.requested} closed=${client.closed}',
      );
      if (end == 'cancel') {
        task!.cancel();
        expect(raw.destroyed, isTrue);
      }
      await tester.pump(Duration(seconds: end == 'close' ? 3 : 6));
      expect(raw.destroyed, isTrue);
      final result = await work;
      expect(result.plugins, end == 'timeout' ? hasLength(1) : isEmpty);
      expect(attempts, end == 'timeout' ? 2 : 1);
      pending.complete(lateSecure);
      await tester.pump();
      expect(lateSecure.destroyed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  test('jsDelivr 路径必须完整且无空段，ref 含 @ 时跳过', () async {
    for (final path in [
      'o/r/main',
      'o/r/main//a.json',
      'o/r/dev%40ref/a.json',
    ]) {
      final url = 'https://raw.githubusercontent.com/$path';
      final client = MemoryClient()
        ..failures.addAll({
          1: const SocketException('synthetic'),
          2: const SocketException('synthetic'),
        })
        ..responses.add(
          MemoryResponse(chunks: [bytes(jsonEncode(ruleJson('备用')))]),
        );
      final result = await HttpOverrides.runZoned(
        () => NetworkSourceImporter().importFromUrl(url),
        createHttpClient: (_) => client,
      );
      expect(result.plugins.single.name, '备用');
      expect(client.requested.map((uri) => uri.toString()), [
        url,
        'https://gh-proxy.org/$url',
        'https://ghfast.top/$url',
      ]);
    }
  });

  test('原站传输失败后镜像超限或私网重定向仍立即中止', () async {
    for (final response in [
      MemoryResponse(contentLength: NetworkSourceImporter.maxDownloadBytes + 1),
      MemoryResponse(statusCode: 302, location: 'http://127.0.0.1/a'),
    ]) {
      final client = MemoryClient()
        ..failures[1] = const SocketException('synthetic')
        ..responses.add(response);
      final result = await HttpOverrides.runZoned(
        () => NetworkSourceImporter().importFromUrl(
          'https://raw.githubusercontent.com/o/r/main/a.json',
        ),
        createHttpClient: (_) => client,
      );
      expect(result.errors, isNotEmpty);
      expect(client.requested, hasLength(2));
      expect(client.requested.last.host, 'gh-proxy.org');
    }
  });

  test('多 IP 等待首个连接失败后尝试第二个，混入私网先整体拒绝', () async {
    for (final private in [false, true]) {
      final attempted = <String>[];
      final client = MemoryClient()
        ..validateConnections = true
        ..responses.add(
          MemoryResponse(chunks: [bytes(jsonEncode(ruleJson('合成')))]),
        );
      final custom = NetworkSourceImporter(
        secureSocketUpgrader: memoryTls,
        dnsLookup: (_) async => [
          InternetAddress('8.8.8.8'),
          InternetAddress(private ? '10.0.0.1' : '1.1.1.1'),
        ],
      );
      final result = await IOOverrides.runZoned(
        () => HttpOverrides.runZoned(
          () => custom.importFromUrl('https://repo.example/rule.json'),
          createHttpClient: (_) => client,
        ),
        socketStartConnect:
            (host, port, {sourceAddress, sourcePort = 0}) async {
              final address = (host as InternetAddress).address;
              attempted.add(address);
              return ConnectionTask.fromSocket(
                address == '8.8.8.8'
                    ? Future<Socket>.delayed(
                        Duration.zero,
                        () => throw const SocketException('synthetic'),
                      )
                    : Future<Socket>.value(MemorySocket()),
                () {},
              );
            },
      );
      expect(attempted, private ? isEmpty : ['8.8.8.8', '1.1.1.1']);
      expect(result.plugins, private ? isEmpty : hasLength(1));
    }
  });

  testWidgets('连接超时后尝试下一地址并销毁迟到 socket', (tester) async {
    final pending = Completer<Socket>();
    final lateSocket = MemorySocket();
    var attempts = 0;
    var cancellations = 0;
    final client = MemoryClient()
      ..validateConnections = true
      ..responses.add(
        MemoryResponse(chunks: [bytes(jsonEncode(ruleJson('合成')))]),
      );
    final custom = NetworkSourceImporter(
      secureSocketUpgrader: memoryTls,
      dnsLookup: (_) async => [
        InternetAddress('8.8.8.8'),
        InternetAddress('1.1.1.1'),
      ],
    );
    final work = IOOverrides.runZoned(
      () => HttpOverrides.runZoned(
        () => custom.importFromUrl('https://repo.example/rule.json'),
        createHttpClient: (_) => client,
      ),
      socketStartConnect: (host, port, {sourceAddress, sourcePort = 0}) async {
        attempts++;
        return ConnectionTask.fromSocket(
          attempts == 1 ? pending.future : Future<Socket>.value(MemorySocket()),
          () {
            cancellations++;
          },
        );
      },
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect((await work).plugins, hasLength(1));
    expect(attempts, 2);
    expect(cancellations, 1);
    pending.complete(lateSocket);
    await tester.pump();
    expect(lateSocket.destroyed, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final ip in [
    '198.18.0.1',
    '198.19.1.2',
    'fc00::1',
    '::ffff:198.19.1.2',
    '127.0.0.1',
    '10.0.0.1',
    '172.16.0.1',
    '192.168.1.1',
    '169.254.169.254',
    '100.64.0.1',
    '0.0.0.1',
    '::1',
    'fe80::1',
    'fc40::1',
    'fd00::1',
  ]) {
    for (final catalog in [false, true]) {
      test('默认${catalog ? '仓库' : 'URL'}传输校验 DNS $ip 且固定连接地址', () async {
        final allowed = [
          '198.18.0.1',
          '198.19.1.2',
          'fc00::1',
          '::ffff:198.19.1.2',
        ].contains(ip);
        final custom = NetworkSourceImporter(
          secureSocketUpgrader: memoryTls,
          dnsLookup: (host) async {
            expect(host, 'repo.example');
            return [InternetAddress(ip)];
          },
        );
        final client = MemoryClient()
          ..validateConnections = true
          ..responses.add(
            MemoryResponse(
              chunks: [
                bytes(
                  jsonEncode([
                    catalog
                        ? {
                            'name': '合成',
                            'version': '1',
                            'useNativePlayer': true,
                            'author': '合成',
                          }
                        : ruleJson('合成'),
                  ]),
                ),
              ],
            ),
          );
        var connections = 0;
        await IOOverrides.runZoned(
          () => HttpOverrides.runZoned(() async {
            if (catalog) {
              if (allowed) {
                expect(
                  await custom.fetchRepositoryCatalog('https://repo.example/'),
                  hasLength(1),
                );
              } else {
                await expectLater(
                  custom.fetchRepositoryCatalog('https://repo.example/'),
                  throwsFormatException,
                );
              }
            } else {
              final result = await custom.importFromUrl(
                'https://repo.example/rule.json',
              );
              expect(result.plugins, allowed ? hasLength(1) : isEmpty);
              expect(result.errors, allowed ? isEmpty : isNotEmpty);
            }
          }, createHttpClient: (_) => client),
          socketStartConnect:
              (host, port, {sourceAddress, sourcePort = 0}) async {
                connections++;
                expect(host, isA<InternetAddress>());
                expect(
                  (host as InternetAddress).rawAddress,
                  InternetAddress(ip).rawAddress,
                );
                expect(port, 443);
                return ConnectionTask.fromSocket(
                  Future<Socket>.value(MemorySocket()),
                  () {},
                );
              },
        );
        expect(connections, allowed ? 1 : 0);
        expect(client.closed, isTrue);
      });
    }
  }

  late NetworkSourceImporter importer;
  setUp(() {
    importer = NetworkSourceImporter();
  });

  test('单条 JSON、数组与两种包装格式', () {
    final a = ruleJson('甲');
    final b = ruleJson('乙');
    for (final input in [
      a,
      [a, b],
      {
        'plugins': [a, b],
      },
      {
        'rules': [a, b],
      },
    ]) {
      final result = importer.parseRulesText(jsonEncode(input));
      expect(result.errors, isEmpty);
      expect(result.warnings, isEmpty);
      expect(result.plugins.first.name, '甲');
      expect(result.plugins.length, identical(input, a) ? 1 : 2);
    }
  });

  test('完整本地分组与单规则导出可重新导入', () {
    final plugin = Plugin.fromJson(ruleJson('导出'));
    final group = NetworkSourceGroup(
      id: 'g',
      name: '组',
      rules: [NetworkSourceRule(id: 'r', plugin: plugin)],
    );
    expect(
      importer.parseRulesText(jsonEncode(group.toJson())).plugins.single.name,
      '导出',
    );
    expect(
      importer
          .parseRulesText(jsonEncode(NetworkSourceRule.pluginJson(plugin)))
          .plugins
          .single
          .name,
      '导出',
    );
  });

  test('标准及 URL-safe Base64、kazumi 前缀、缺少 padding 和空白换行', () {
    for (final value in [
      ruleJson('甲🌟'),
      [ruleJson('甲🌟'), ruleJson('乙')],
    ]) {
      final raw = utf8.encode(jsonEncode(value));
      for (final encoded in [
        base64.encode(raw),
        base64Url.encode(raw).replaceAll('=', ''),
      ]) {
        for (final prefix in ['', 'kazumi://']) {
          final spaced = encoded.split('').join(' \n');
          final result = importer.parseRulesText(' \n$prefix$spaced\n ');
          expect(result.errors, isEmpty);
          expect(result.plugins.first.name, '甲🌟');
        }
      }
    }
  });

  test('UTF-8 BOM 与有效 UTF-8 本地文件', () {
    final raw = '\uFEFF${jsonEncode(ruleJson('本地'))}';
    expect(importer.parseRulesBytes(bytes(raw)).plugins.single.name, '本地');
  });

  test('API 模式验证实际请求 URL，允许空 searchURL', () {
    final rule = {
      ...ruleJson('API'),
      'searchMode': 'api',
      'searchURL': '',
      'searchApiConfig': {
        'request': {
          'url': 'https://api.example/search',
          'method': 'POST',
          'bodyType': 'json',
          'body': {'wd': '@keyword'},
        },
        'listPath': r'$.data[*]',
      },
      'chapterMode': 'api',
      'chapterApiConfig': {
        'request': {'url': 'https://api.example/detail'},
      },
    };
    final result = importer.parseRulesText(jsonEncode(rule));
    expect(result.plugins.single.searchApiConfig.request.body, {
      'wd': '@keyword',
    });
    expect(result.errors, isEmpty);
    rule['searchApiConfig'] = {
      'request': {'url': '/relative'},
    };
    expect(
      importer.parseRulesText(jsonEncode(rule)).errors.single,
      contains('searchApiConfig.request.url'),
    );
  });

  test('过高 API 版本跳过并给出中文升级提示，其他规则可继续', () {
    final result = importer.parseRulesText(
      jsonEncode([
        {...ruleJson('未来'), 'api': '${ApiEndpoints.apiLevel + 1}'},
        ruleJson('兼容'),
      ]),
    );
    expect(result.plugins.single.name, '兼容');
    expect(result.warnings.single, contains('升级客户端'));
    expect(result.errors, isEmpty);
  });

  test('每条规则严格校验名称、HTTP URL、字段类型及版本', () {
    final result = importer.parseRulesText(
      jsonEncode([
        {...ruleJson(''), 'name': '  '},
        {...ruleJson('基址'), 'baseURL': 'file:///tmp/test'},
        {...ruleJson('搜索'), 'searchURL': '/search'},
        {...ruleJson('版本'), 'api': 'abc'},
        {...ruleJson('字段'), 'usePost': 'yes'},
        123,
        ruleJson('有效'),
      ]),
    );
    expect(result.plugins.single.name, '有效');
    expect(result.errors, hasLength(6));
    expect(result.errors[0], contains('name'));
    expect(result.errors[1], contains('baseURL'));
    expect(result.errors[2], contains('searchURL'));
    expect(result.errors[3], contains('API'));
  });

  test('损坏文本、空文本、错误根节点及包装结构给出明确错误', () {
    for (final text in [
      '',
      'garbage !',
      '{broken',
      'null',
      '42',
      '{"plugins":3}',
      'kazumi://!!!',
    ]) {
      final result = importer.parseRulesText(text);
      expect(result.plugins, isEmpty);
      expect(result.errors, isNotEmpty, reason: text);
    }
  });

  test('文件大小上限和非法 UTF-8', () {
    expect(
      importer.parseRulesBytes(Uint8List(9), maxBytes: 8).errors.single,
      contains('大小上限'),
    );
    expect(
      importer.parseRulesBytes(Uint8List(5 * 1024 * 1024 + 1)).errors.single,
      contains('大小上限'),
    );
    expect(
      importer.parseRulesBytes(Uint8List.fromList([0xff, 0xfe])).errors.single,
      contains('UTF-8'),
    );
  });

  test('规则仓库 URL 标准化、官方默认与目录拉取复用', () async {
    final repositories = <String>[];
    final catalog = [
      PluginHTTPItem(
        name: '测试',
        version: '1',
        useNativePlayer: true,
        author: '合成数据',
        lastUpdate: 0,
      ),
    ];
    final custom = NetworkSourceImporter(
      catalogLoader: (repository) async {
        repositories.add(repository);
        return catalog;
      },
    );
    expect(await custom.fetchRepositoryCatalog(''), same(catalog));
    await custom.fetchRepositoryCatalog(
      ' https://repo.example/rules/index.json ',
    );
    await custom.fetchRepositoryCatalog(ApiEndpoints.pluginShop);
    expect(repositories, ['', 'https://repo.example/rules/', '']);
    expect(
      () => custom.fetchRepositoryCatalog('ftp://repo.example/'),
      throwsFormatException,
    );
  });

  test('批量下载限制并发 4，保留选择顺序，隔离失败和高版本', () async {
    var active = 0;
    var peak = 0;
    var calls = 0;
    final custom = NetworkSourceImporter(
      pluginLoader: (repository, name) async {
        expect(
          repository,
          RulesRepositoryConfig.normalizeForStorage(
            'https://repo.example/index.json',
          ),
        );
        calls++;
        active++;
        if (active > peak) peak = active;
        try {
          await Future<void>.delayed(Duration.zero);
          if (name == '失败') throw StateError('synthetic');
          return Plugin.fromJson({
            ...ruleJson(name),
            'api': name == '高版本' ? '${ApiEndpoints.apiLevel + 1}' : '1',
          });
        } finally {
          active--;
        }
      },
    );
    final result = await custom.downloadFromRepository(
      'https://repo.example/index.json',
      ['1', '2', '3', '4', '5', '失败', '高版本', '1', '  '],
    );
    expect(peak, 4);
    expect(calls, 7);
    expect(result.plugins.map((p) => p.name), ['1', '2', '3', '4', '5']);
    expect(result.errors.single, contains('失败'));
    expect(result.warnings, hasLength(1));
    expect(
      (await custom.downloadFromRepository('bad', ['1'])).errors,
      isNotEmpty,
    );
    expect((await custom.downloadFromRepository('', [])).plugins, isEmpty);
  });

  test('直接 URL 导入单条及数组，HTTP 回调支持离线注入', () async {
    final requested = <Uri>[];
    final custom = NetworkSourceImporter(
      httpFetcher: (uri) async {
        requested.add(uri);
        return bytes(
          jsonEncode(
            uri.path.endsWith('all.json')
                ? [ruleJson('甲'), ruleJson('乙')]
                : ruleJson('单条'),
          ),
        );
      },
    );
    expect(
      (await custom.importFromUrl('https://public.example/rule.json'))
          .plugins
          .single
          .name,
      '单条',
    );
    expect(
      (await custom.importFromUrl('https://public.example/all.json'))
          .plugins
          .length,
      2,
    );
    expect(requested, hasLength(2));
  });

  for (final url in [
    'file:///tmp/rules.json',
    'ftp://example.com/a',
    'https://user:pass@example.com/a',
    'http://localhost/a',
    'http://foo.localhost/a',
    'http://device.local/a',
    'https://198.18.0.1/a.m3u8',
    'http://198.19.1.2/a',
    'http://[::ffff:198.18.0.1]/a',
    'http://127.0.0.1/a',
    'http://0.0.0.0/a',
    'http://10.1.2.3/a',
    'http://172.16.0.1/a',
    'http://172.31.255.255/a',
    'http://192.168.1.1/a',
    'http://169.254.169.254/a',
    'http://100.64.0.1/a',
    'http://224.0.0.1/a',
    'http://[::1]/a',
    'http://[::]/a',
    'http://[fc00::1]/a',
    'http://[fe80::1]/a',
    'http://[::ffff:192.168.1.1]/a',
    'http://127.1/a',
    'http://2130706433/a',
  ]) {
    test('SSRF 请求前拦截 $url', () async {
      var called = false;
      final custom = NetworkSourceImporter(
        httpFetcher: (_) async {
          called = true;
          return bytes('{}');
        },
      );
      expect((await custom.importFromUrl(url)).errors, isNotEmpty);
      expect(called, isFalse);
    });
  }

  testWidgets('URL 下载在 15 秒超时且迟到响应不会改变结果', (tester) async {
    final pending = Completer<Uint8List>();
    final custom = NetworkSourceImporter(httpFetcher: (_) => pending.future);
    final work = custom.importFromUrl('https://public.example/rule.json');
    await tester.pump(const Duration(seconds: 16));
    expect((await work).errors.single, contains('超时'));
    pending.complete(bytes(jsonEncode(ruleJson('迟到'))));
    await tester.pump();
  });

  test('公共 IPv4 与 IPv6 地址允许经受信任传输导入', () async {
    final custom = NetworkSourceImporter(
      httpFetcher: (_) async => bytes(jsonEncode(ruleJson('公网'))),
    );
    for (final url in [
      'https://8.8.8.8/rule.json',
      'https://[2606:4700:4700::1111]/rule.json',
    ]) {
      expect((await custom.importFromUrl(url)).plugins.single.name, '公网');
    }
  });

  test('下载大小上限与 HTTP 抓取异常转为中文错误', () async {
    final huge = NetworkSourceImporter(
      httpFetcher: (_) async =>
          Uint8List(NetworkSourceImporter.maxDownloadBytes + 1),
    );
    expect(
      (await huge.importFromUrl('https://public.example/a')).errors.single,
      contains('大小上限'),
    );
    final failing = NetworkSourceImporter(
      httpFetcher: (_) async => throw StateError('synthetic'),
    );
    expect(
      (await failing.importFromUrl('https://public.example/a')).errors.single,
      contains('下载失败'),
    );
  });

  test('默认传输拒绝私网重定向且立即关闭客户端', () async {
    final client = MemoryClient()
      ..responses.add(
        MemoryResponse(statusCode: 302, location: 'http://127.0.0.1/secret'),
      );
    final result = await HttpOverrides.runZoned(
      () => importer.importFromUrl('https://public.example/rule.json'),
      createHttpClient: (_) => client,
    );
    expect(result.errors.single, contains('私有 IP'));
    expect(client.requested, [Uri.parse('https://public.example/rule.json')]);
    expect(client.closed, isTrue);
    // Validate the production connection factory without opening any socket.
    await expectLater(
      client.connect!(Uri.parse('https://127.0.0.1/a'), null, null),
      throwsFormatException,
    );
  });

  test('默认传输支持相对重定向并收集流式数据', () async {
    final payload = bytes(jsonEncode(ruleJson('流式')));
    final client = MemoryClient()
      ..responses.addAll([
        MemoryResponse(statusCode: 302, location: '/next.json'),
        MemoryResponse(chunks: [payload.sublist(0, 8), payload.sublist(8)]),
      ]);
    final result = await HttpOverrides.runZoned(
      () => importer.importFromUrl('https://public.example/rule.json'),
      createHttpClient: (_) => client,
    );
    expect(result.plugins.single.name, '流式');
    expect(client.requested.last.path, '/next.json');
    expect(client.closed, isTrue);
  });

  test('默认传输拒绝声明或流式超限、HTTP 错误与重定向循环', () async {
    final scenarios = [
      [
        MemoryResponse(
          contentLength: NetworkSourceImporter.maxDownloadBytes + 1,
        ),
      ],
      [
        MemoryResponse(
          chunks: [
            Uint8List(NetworkSourceImporter.maxDownloadBytes),
            [0],
          ],
        ),
      ],
      [MemoryResponse(statusCode: 404)],
      [MemoryResponse(statusCode: 302)],
      List.generate(
        6,
        (_) => MemoryResponse(statusCode: 302, location: '/loop'),
      ),
    ];
    for (final responses in scenarios) {
      final client = MemoryClient()..responses.addAll(responses);
      final result = await HttpOverrides.runZoned(
        () => importer.importFromUrl('https://public.example/a'),
        createHttpClient: (_) => client,
      );
      expect(result.errors, isNotEmpty);
      expect(client.closed, isTrue);
    }
  });
  test('文本按 UTF-8 字节和 200 条规则双重限额', () {
    for (final text in [
      ' ' * (NetworkSourceImporter.maxDownloadBytes + 1),
      '星' * (NetworkSourceImporter.maxDownloadBytes ~/ 3 + 1),
      base64.encode(Uint8List(NetworkSourceImporter.maxDownloadBytes + 1)),
    ]) {
      expect(importer.parseRulesText(text).errors.single, contains('大小上限'));
    }
    expect(
      importer
          .parseRulesText(jsonEncode(List.generate(200, (i) => ruleJson('$i'))))
          .plugins,
      hasLength(200),
    );
    expect(
      importer
          .parseRulesText(jsonEncode(List.generate(201, (i) => ruleJson('$i'))))
          .errors
          .single,
      contains('200'),
    );
  });

  test('规则 baseURL、searchURL 与 API 搜索拒绝私网地址', () {
    for (final url in [
      'http://localhost/a',
      'http://192.168.1.1/a',
      'http://[::1]/a',
    ]) {
      for (final rule in [
        {...ruleJson('基址'), 'baseURL': url},
        {...ruleJson('搜索'), 'searchURL': url},
        {
          ...ruleJson('API'),
          'searchMode': 'api',
          'searchURL': '',
          'searchApiConfig': {
            'request': {'url': url},
          },
        },
        {
          ...ruleJson('API备用'),
          'searchMode': 'api',
          'searchURL': url,
          'searchApiConfig': {
            'request': {'url': 'https://api.example/search'},
          },
        },
      ]) {
        expect(importer.parseRulesText(jsonEncode(rule)).plugins, isEmpty);
        expect(importer.parseRulesText(jsonEncode(rule)).errors, isNotEmpty);
      }
    }
  });

  test('仓库目录和单规则默认走同一受限传输，支持官方与自定义 URL', () async {
    final requested = <Uri>[];
    final custom = NetworkSourceImporter(
      httpFetcher: (uri) async {
        requested.add(uri);
        return bytes(
          jsonEncode(
            uri.path.endsWith('index.json')
                ? [
                    {
                      'name': '合成',
                      'version': '1',
                      'useNativePlayer': true,
                      'author': 'test',
                    },
                  ]
                : ruleJson('合成'),
          ),
        );
      },
    );
    expect((await custom.fetchRepositoryCatalog('')).single.name, '合成');
    expect(
      (await custom.downloadFromRepository('', ['合成'])).plugins.single.name,
      '合成',
    );
    await custom.fetchRepositoryCatalog('https://repo.example/rules');
    await custom.downloadFromRepository('https://repo.example/rules', ['合成']);
    expect(requested, [
      RulesRepositoryConfig.catalogUri(''),
      RulesRepositoryConfig.ruleUri('', '合成'),
      Uri.parse('https://repo.example/rules/index.json'),
      RulesRepositoryConfig.ruleUri('https://repo.example/rules', '合成'),
    ]);
  });

  test('仓库路径请求前阻止私网，不能经注入回调绕过', () async {
    var calls = 0;
    final custom = NetworkSourceImporter(
      catalogLoader: (_) async {
        calls++;
        return [];
      },
      pluginLoader: (_, name) async {
        calls++;
        return Plugin.fromJson(ruleJson(name));
      },
    );
    for (final url in [
      'http://localhost/rules',
      'http://10.0.0.1/rules',
      'http://[::1]/rules',
    ]) {
      expect(() => custom.fetchRepositoryCatalog(url), throwsFormatException);
      expect(
        (await custom.downloadFromRepository(url, ['合成'])).errors,
        isNotEmpty,
      );
    }
    expect(calls, 0);
  });

  test('仓库目录与规则逐跳阻止私网、声明和流式 5 MiB 超限', () async {
    for (final catalog in [true, false]) {
      for (final response in [
        MemoryResponse(
          statusCode: 302,
          location: 'http://169.254.169.254/secret',
        ),
        MemoryResponse(
          contentLength: NetworkSourceImporter.maxDownloadBytes + 1,
        ),
        MemoryResponse(
          chunks: [
            Uint8List(NetworkSourceImporter.maxDownloadBytes),
            [0],
          ],
        ),
      ]) {
        final client = MemoryClient()..responses.add(response);
        await HttpOverrides.runZoned(() async {
          if (catalog) {
            await expectLater(
              importer.fetchRepositoryCatalog('https://repo.example/'),
              throwsFormatException,
            );
          } else {
            final result = await importer.downloadFromRepository(
              'https://repo.example/',
              ['合成'],
            );
            expect(result.errors, isNotEmpty);
            expect(result.plugins, isEmpty);
          }
        }, createHttpClient: (_) => client);
        expect(client.requested, hasLength(1));
        expect(client.closed, isTrue);
      }
    }
  });

  test('仓库默认连接工厂拒绝混合 DNS 地址而不打开 socket', () async {
    final custom = NetworkSourceImporter(
      secureSocketUpgrader: memoryTls,
      dnsLookup: (_) async => [
        InternetAddress('8.8.8.8'),
        InternetAddress('10.0.0.1'),
      ],
    );
    final client = MemoryClient()
      ..responses.add(MemoryResponse(chunks: [bytes('[]')]));
    await HttpOverrides.runZoned(
      () => custom.fetchRepositoryCatalog('https://repo.example/'),
      createHttpClient: (_) => client,
    );
    await expectLater(
      client.connect!(Uri.parse('https://repo.example/index.json'), null, null),
      throwsFormatException,
    );
  });
}

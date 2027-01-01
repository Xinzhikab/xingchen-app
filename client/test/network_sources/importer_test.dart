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
  bool closed = false;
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
    return MemoryRequest(responses.removeAt(0));
  }

  @override
  void close({bool force = false}) {
    closed = force;
  }
}

class MemoryRequest extends Fake implements HttpClientRequest {
  MemoryRequest(this.response);
  final MemoryResponse response;
  @override
  set followRedirects(bool value) {}
  @override
  Future<HttpClientResponse> close() async => response;
}

class MemoryHeaders extends Fake implements HttpHeaders {
  MemoryHeaders(this.location);
  final String? location;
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

void main() {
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
}

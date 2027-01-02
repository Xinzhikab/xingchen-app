import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart' show Cookie;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/network_sources/network_source_verify_page.dart';
import 'package:xingchen/network_sources/network_source_widgets.dart';

Plugin _plugin() => Plugin.fromJson({
  'name': '合成验证源',
  'baseURL': 'https://verify.example',
  'searchURL': '/search?wd=@keyword',
  'searchList': '//a[@class="result"]',
  'searchName': '/text()',
  'searchResult': '/@href',
});

class _WebView {
  late NetworkVerifyHooks hooks;
  Uri? initialUri;
  String? url = 'https://verify.example/search?wd=test';
  String documentCookie = 'visible=synthetic; shared=old';
  String userAgent = 'Synthetic-Verify-UA';
  String html = '<html><a class="result" href="/detail/1">合成影片</a></html>';
  List<Cookie> nativeCookies = [
    Cookie(name: 'http_only', value: 'synthetic', isHttpOnly: true),
    Cookie(name: 'shared', value: 'native'),
  ];
  final nativeUrls = <Uri>[];
  Completer<String>? pendingCookie;
  bool failRead = false;
  int reads = 0;
  int reloads = 0;

  Widget build(BuildContext context, Uri uri, NetworkVerifyHooks value) {
    initialUri = uri;
    hooks = value;
    hooks.readUrl = () async => url;
    hooks.readDocumentCookie = () {
      reads++;
      if (failRead) throw StateError('synthetic read failure');
      return pendingCookie?.future ?? Future.value(documentCookie);
    };
    hooks.readUserAgent = () async => userAgent;
    hooks.readHtml = () async => html;
    hooks.readCookies = (uri) async {
      nativeUrls.add(uri);
      return nativeCookies;
    };
    hooks.reload = () async => reloads++;
    return const ColoredBox(
      color: Colors.white,
      child: Center(child: Text('合成可见网页')),
    );
  }
}

Future<void> _open(
  WidgetTester tester,
  NetworkSourceVerifyPage page, {
  required ValueChanged<NetworkVerifyResult?> onResult,
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness, useMaterial3: true),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              onResult(
                await Navigator.of(context).push<NetworkVerifyResult>(
                  MaterialPageRoute(builder: (_) => page),
                ),
              );
            },
            child: const Text('打开验证'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开验证'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('buildVerifySearchUri', () {
    test('相对搜索页替换所有关键词并正确编码中文和分隔符', () {
      final plugin = _plugin()..searchURL = '/search?wd=@keyword&copy=@keyword';
      const keyword = '星辰 动画&x=#/?';
      final uri = buildVerifySearchUri(plugin, keyword);
      expect(uri.host, 'verify.example');
      expect(uri.path, '/search');
      expect(uri.queryParameters, {'wd': keyword, 'copy': keyword});
      expect(uri.toString(), contains(Uri.encodeComponent(keyword)));
      expect(
        NetworkSourceVerifyPage.buildVerifySearchUri(plugin, keyword),
        uri,
      );
    });

    test('绝对地址和协议相对地址复用规则 URL 拼接', () {
      for (final search in [
        'https://search.example/find/@keyword',
        '//search.example/find/@keyword',
      ]) {
        final uri = buildVerifySearchUri(_plugin()..searchURL = search, 'test');
        expect(uri.toString(), 'https://search.example/find/test');
      }
    });

    test('API 规则与空搜索页回退 baseUrl', () {
      final plugin = _plugin()..searchMode = 'api';
      expect(buildVerifySearchUri(plugin, 'test').toString(), plugin.baseUrl);
      plugin.searchMode = 'xpath';
      for (final empty in ['', '  ']) {
        plugin.searchURL = empty;
        expect(buildVerifySearchUri(plugin, 'test').toString(), plugin.baseUrl);
      }
    });

    test('拒绝私网、回环、非 HTTP 和含凭据的目标地址', () {
      for (final address in [
        'http://127.0.0.1/search',
        'http://10.0.0.1/search',
        'http://172.16.0.1/search',
        'http://192.168.1.1/search',
        'http://[::1]/search',
        'http://localhost/search',
        '//127.0.0.1/search',
        'file:///tmp/search',
        'javascript:alert(1)',
        'https://user:synthetic@verify.example/search',
      ]) {
        expect(
          () => buildVerifySearchUri(_plugin()..searchURL = address, 'test'),
          throwsFormatException,
          reason: address,
        );
      }
      for (final address in ['http://10.0.0.1', 'http://[::1]']) {
        expect(
          () => buildVerifySearchUri(_plugin()..baseUrl = address, 'test'),
          throwsFormatException,
        );
        expect(
          () => buildVerifySearchUri(
            _plugin()
              ..baseUrl = address
              ..searchMode = 'api',
            'test',
          ),
          throwsFormatException,
        );
      }
    });
  });

  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('提示、固定操作栏及 M3E 加载态 $brightness $size', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final web = _WebView();
        await _open(
          tester,
          NetworkSourceVerifyPage(
            plugin: _plugin(),
            keyword: '合成',
            webViewBuilder: web.build,
          ),
          onResult: (_) {},
          brightness: brightness,
        );
        expect(find.byType(NetworkSourceScaffold), findsOneWidget);
        expect(find.textContaining('请在下方网页中手动完成站点验证'), findsOneWidget);
        expect(find.textContaining('仅保存在本机当前会话内存，不会上传服务器'), findsOneWidget);
        expect(find.text('合成可见网页'), findsOneWidget);
        expect(find.byType(LoadingIndicator), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(web.reads, 0);
        expect(web.nativeUrls, isEmpty);
        expect(web.initialUri!.queryParameters['wd'], '合成');
        web.hooks.onLoadingChanged(false);
        await tester.pumpAndSettle();
        expect(find.byType(LoadingIndicator), findsNothing);
        await tester.tap(find.text('刷新网页'));
        await tester.pump();
        expect(web.reloads, 1);
        expect(web.reads, 0);
        expect(find.text('完成验证并重试').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final hasResults in [true, false]) {
    testWidgets('手动完成保存 Cookie、HttpOnly、UA 并返回结果：$hasResults', (tester) async {
      final web = _WebView();
      if (!hasResults) web.html = '<html><p>合成首页，无搜索结果</p></html>';
      final saved = <Object?>[];
      NetworkVerifyResult? result;
      await _open(
        tester,
        NetworkSourceVerifyPage(
          plugin: _plugin(),
          keyword: 'test',
          webViewBuilder: web.build,
          cookieSaver: (name, url, cookies, {userAgent}) async {
            saved.addAll([name, url, cookies, userAgent]);
          },
        ),
        onResult: (value) => result = value,
      );
      expect(saved, isEmpty);
      expect(web.reads, 0);
      await tester.tap(find.text('完成验证并重试'));
      await tester.pumpAndSettle();
      expect(saved, [
        '合成验证源',
        web.url,
        'visible=synthetic; shared=native; http_only=synthetic',
        web.userAgent,
      ]);
      expect(web.nativeUrls, [Uri.parse(web.url!)]);
      expect(result?.verified, isTrue);
      if (hasResults) {
        expect(result?.harvestedResponse?.pluginName, '合成验证源');
        expect(result?.harvestedResponse?.data.single.name, '合成影片');
        expect(result?.harvestedResponse?.data.single.src, '/detail/1');
      } else {
        expect(result?.harvestedResponse, isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('阻止不安全初始地址与后续导航，不保存不安全当前页', (tester) async {
    var builds = 0;
    await _open(
      tester,
      NetworkSourceVerifyPage(
        plugin: _plugin()..baseUrl = 'http://127.0.0.1',
        keyword: 'test',
        webViewBuilder: (_, _, _) {
          builds++;
          return const SizedBox();
        },
      ),
      onResult: (_) {},
    );
    expect(builds, 0);
    expect(find.text('该规则未提供有效的公网验证地址'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    final web = _WebView();
    var saves = 0;
    await _open(
      tester,
      NetworkSourceVerifyPage(
        plugin: _plugin(),
        keyword: 'test',
        webViewBuilder: web.build,
        cookieSaver: (_, _, _, {userAgent}) async => saves++,
      ),
      onResult: (_) {},
    );
    for (final url in [
      'http://localhost',
      'http://10.0.0.1',
      'file:///tmp/a',
    ]) {
      expect(web.hooks.allowNavigation(url), isFalse);
    }
    expect(web.hooks.allowNavigation('https://another.example/check'), isTrue);
    web.url = 'http://127.0.0.1';
    await tester.tap(find.text('完成验证并重试'));
    await tester.pump();
    expect(saves, 0);
    expect(find.byType(NetworkSourceVerifyPage), findsOneWidget);
    expect(find.text('读取验证信息失败，请刷新网页后重试'), findsOneWidget);
  });

  testWidgets('读取失败可重试，连续点击仅保存一次', (tester) async {
    final web = _WebView()..failRead = true;
    final saving = Completer<void>();
    var saves = 0;
    await _open(
      tester,
      NetworkSourceVerifyPage(
        plugin: _plugin(),
        keyword: 'test',
        webViewBuilder: web.build,
        cookieSaver: (_, _, _, {userAgent}) {
          saves++;
          return saving.future;
        },
      ),
      onResult: (_) {},
    );
    await tester.tap(find.text('完成验证并重试'));
    await tester.pump();
    expect(saves, 0);
    web.failRead = false;
    await tester.tap(find.text('完成验证并重试'));
    await tester.pump();
    await tester.tap(find.text('完成验证并重试'));
    await tester.pump();
    expect(saves, 1);
    saving.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final duringSave in [false, true]) {
    testWidgets('页面关闭后异步完成不崩溃：保存阶段 $duringSave', (tester) async {
      final web = _WebView();
      final reading = Completer<String>();
      final saving = Completer<void>();
      var saves = 0;
      if (!duringSave) web.pendingCookie = reading;
      await _open(
        tester,
        NetworkSourceVerifyPage(
          plugin: _plugin(),
          keyword: 'test',
          webViewBuilder: web.build,
          cookieSaver: (_, _, _, {userAgent}) {
            saves++;
            return saving.future;
          },
        ),
        onResult: (_) {},
      );
      await tester.tap(find.text('完成验证并重试'));
      await tester.pump();
      expect(saves, duringSave ? 1 : 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      reading.complete('visible=synthetic');
      saving.complete();
      // Late native callbacks must also be harmless after disposal.
      web.hooks.onLoadingChanged(false);
      await tester.pumpAndSettle();
      expect(saves, duringSave ? 1 : 0);
      expect(find.text('打开验证'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('读取中跳转放弃旧页数据，完成后允许重试', (tester) async {
    final web = _WebView()..pendingCookie = Completer<String>();
    var saves = 0;
    await _open(
      tester,
      NetworkSourceVerifyPage(
        plugin: _plugin(),
        keyword: 'test',
        webViewBuilder: web.build,
        cookieSaver: (_, _, _, {userAgent}) async => saves++,
      ),
      onResult: (_) {},
    );
    await tester.tap(find.text('完成验证并重试'));
    await tester.pump();
    web.hooks.onLoadingChanged(true);
    web.url = 'https://verify.example/redirected';
    web.pendingCookie!.complete('visible=synthetic');
    await tester.pump();
    expect(saves, 0);
    expect(find.text('网页已跳转，请待页面正常打开后重试'), findsOneWidget);
    web.pendingCookie = null;
    web.hooks.onLoadingChanged(false);
    await tester.tap(find.text('完成验证并重试'));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(tester.takeException(), isNull);
  });
}

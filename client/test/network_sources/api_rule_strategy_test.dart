import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/plugins/api_rule_config.dart';
import 'package:xingchen/kazumi/services/plugin/api_rule_strategy.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';

import 'resolver_test.dart' show rule, resolve;

void main() {
  final strategy = ApiRuleStrategy();
  ApiChapterConfig config() => ApiChapterConfig(
    format: ApiChapterFormat.delimited,
    roadNamesPath: r'$.vod_play_from',
    roadEpisodesPath: r'$.vod_play_url',
  );
  parse(String entries, {ApiChapterConfig? chapter}) => strategy.parseChapters(
    jsonEncode({'vod_play_from': '合成线路', 'vod_play_url': entries}),
    chapter ?? config(),
    source: '/detail/1',
    baseUrl: 'https://rules.example',
  );

  test('无分隔符电影直链命名正片，签名参数原样保留并绕过 WebView', () async {
    const url = 'https://media.example/movie.m3u8?sign=a%2Fb&expires=123';
    final result = parse(url);
    expect(result.diagnostics, isEmpty);
    expect(result.roads.single.identifier, ['正片']);
    expect(result.roads.single.data, [url]);
    final resolver = NetworkSourceResolver(
      poolFactory: () => throw StateError('不得创建 WebView'),
    );
    final stream = await resolve(
      resolver,
      plugin: rule('合成规则'),
      episodeUrl: result.roads.single.data.single,
      timeout: const Duration(microseconds: 1),
    );
    expect(stream.url, url);
  });

  test('多条无分隔符直链按顺序命名', () {
    final result = parse(
      'https://media.example/1.m3u8#https://media.example/2.mp4',
    );
    expect(result.roads.single.identifier, ['第1集', '第2集']);
    expect(result.roads.single.data, [
      'https://media.example/1.m3u8',
      'https://media.example/2.mp4',
    ]);
  });

  for (final entry in [
    '//media.example/movie.m3u8',
    '/movie.m3u8',
    'http://media.example/movie.m3u8',
  ]) {
    test('无分隔符路径可规范化：$entry', () {
      final result = parse(entry);
      expect(result.roads.single.identifier, ['正片']);
      expect(
        result.roads.single.data.single,
        Uri.parse('https://rules.example').resolve(entry).toString(),
      );
    });
  }

  test('普通非 URL 条目仍跳过，保留原始序号与命名条目', () {
    final result = parse(
      r'非URL#https://media.example/2.m3u8#第三集$https://media.example/3.m3u8',
    );
    expect(result.roads.single.identifier, ['第2集', '第三集']);
    expect(result.diagnostics.single, contains('缺少字段分隔符'));
    expect(parse('非URL').roads, isEmpty);
  });

  test('无分隔符 URL 仍通过 episodePage 模板', () {
    final chapter = config()
      ..episodePage = ApiEpisodePageConfig(
        url: 'https://rules.example/player',
        query: {'url': '@episodeUrl'},
      );
    final result = parse('https://media.example/movie.m3u8', chapter: chapter);
    expect(
      Uri.parse(result.roads.single.data.single).queryParameters['url'],
      'https://media.example/movie.m3u8',
    );
  });
}

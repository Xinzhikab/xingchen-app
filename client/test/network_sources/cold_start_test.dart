import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';
import 'package:xingchen/kazumi/request/core/dio_factory.dart';
import 'package:xingchen/kazumi/request/core/network_config.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';

import 'resolver_test.dart' show BridgePlugin;

class ColdPlugin extends BridgePlugin {
  @override
  Future<PluginSearchResponse> queryBangumi(
    String keyword, {
    bool shouldRethrow = false,
    RuleCancelToken? cancelToken,
  }) {
    expect(GStorage.isInitialized, isTrue);
    return super.queryBangumi(
      keyword,
      shouldRethrow: shouldRethrow,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<List<Road>> queryChapterRoads(
    String source, {
    RuleCancelToken? cancelToken,
  }) {
    expect(GStorage.isInitialized, isTrue);
    return super.queryChapterRoads(source, cancelToken: cancelToken);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  var calls = 0;
  var failPath = true;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('kazumi-cold-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      if (failPath) throw PlatformException(code: 'synthetic');
      return directory.path;
    });
  });
  tearDownAll(() async {
    DioFactory.reset();
    await Hive.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test('未进播放页时设置与网络配置返回安全默认值，Dio 可创建', () {
    expect(GStorage.isInitialized, isFalse);
    expect(GStorage.getSetting(SettingsKeys.proxyEnable), isFalse);
    expect(
      GStorage.getSetting(SettingsKeys.proxyUrl),
      SettingsKeys.proxyUrl.defaultValue,
    );
    expect(GStorage.getStringListSettingByName('synthetic'), isEmpty);
    final config = NetworkConfig.fromSettings();
    expect(config.hasProxy, isFalse);
    expect(config.allowBadCertificates, isFalse);
    expect(config.connectTimeout, const Duration(seconds: 12));
    final dio = DioFactory.pluginDio;
    expect(dio, same(DioFactory.pluginDio));
    expect(dio.options.receiveTimeout, const Duration(seconds: 12));
    expect(calls, 0);
  });

  test('初始化失败并发共享错误，默认设置仍可用且可重试', () async {
    final first = GStorage.init();
    final second = GStorage.init();
    expect(first, same(second));
    await Future.wait([
      expectLater(first, throwsA(isA<PlatformException>())),
      expectLater(second, throwsA(isA<PlatformException>())),
    ]);
    expect(calls, 1);
    expect(GStorage.isInitialized, isFalse);
    expect(NetworkConfig.fromSettings().hasProxy, isFalse);
    failPath = false;
  });

  test('并发初始化只打开一次 Hive，重复调用保留设置和 Box', () async {
    final first = GStorage.init();
    expect(first, same(GStorage.init()));
    final plugin = ColdPlugin();
    final resolver = NetworkSourceResolver();
    final search = resolver.searchGroup(
      NetworkSourceGroup(
        id: 'cold',
        name: '合成组',
        rules: [NetworkSourceRule(id: 'r', plugin: plugin)],
      ),
      '合成片名',
    );
    final roads = resolver.loadRoads(plugin, '/detail');
    await first;
    expect((await search).single.error, isNull);
    expect(await roads, hasLength(1));
    expect(calls, 2);
    expect(GStorage.isInitialized, isTrue);
    final histories = GStorage.histories;
    await GStorage.putSetting(SettingsKeys.proxyEnable, true);
    await GStorage.putSetting(SettingsKeys.proxyUrl, 'http://127.0.0.1:7890');
    await Future.wait(List.generate(14, (_) => GStorage.init()));
    expect(GStorage.histories, same(histories));
    expect(calls, 2);
    expect(NetworkConfig.fromSettings().proxyPort, 7890);
    expect(File('${directory.path}/hive/setting.hive').existsSync(), isTrue);
  });

  test('默认搜片与选集共享初始化入口，无需 RoomVideo', () async {
    final plugin = ColdPlugin();
    final resolver = NetworkSourceResolver();
    final states = await resolver.searchGroup(
      NetworkSourceGroup(
        id: 'cold',
        name: '合成组',
        rules: [NetworkSourceRule(id: 'r', plugin: plugin)],
      ),
      '合成片名',
    );
    expect(states.single.error, isNull);
    expect(states.single.hits, hasLength(1));
    expect(await resolver.loadRoads(plugin, '/detail'), hasLength(1));
    expect(calls, 2);
  });
}

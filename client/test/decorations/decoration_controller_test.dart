import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/decorations/decoration_controller.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_service.dart';

import 'decoration_fixtures.dart';

DecorationItem _remoteItem({
  String id = 'frame:sakura_petal',
  int price = 30,
  String? asset = 'https://example.org/decorations/assets/a.png',
}) => DecorationItem.fromJson({
  ...indexRow(id: id, price: price, asset: asset),
  'name': '远端樱风花环',
});

void main() {
  late Directory temp;
  late FakeDecorationServer server;
  late FakeDecorationStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('decorations-controller-');
    server = FakeDecorationServer(stardust: 100);
    store = FakeDecorationStore(temp, items: [_remoteItem()]);
  });
  tearDown(() => temp.delete(recursive: true));

  DecorationController make({DecorationService? service}) =>
      DecorationController(
        service: service ?? server.service(),
        store: store,
        assetRetryDelay: const Duration(minutes: 1),
      );

  test('resolveItem 同时查远端清单与内置兜底，远端同 ID 优先', () async {
    final c = make();
    addTearDown(c.dispose);
    expect(c.resolveItem(null), isNull);
    expect(c.resolveItem('frame:nope'), isNull);
    expect(
      c.resolveItem('bubble:cloud_soft')!.name,
      '云朵轻语',
      reason: '断网前也有内置兜底',
    );
    expect(c.catalog.length, 12);
    await c.refresh();
    expect(c.resolveItem('frame:sakura_petal')!.name, '远端樱风花环');
    expect(c.catalog.length, 12, reason: '远端替换内置同 ID，不重复');
    expect(c.catalogFor(DecorationCategory.avatarFrame).length, 4);
  });

  test('refresh 并行拉取钱包与清单，加载状态正确，重复刷新被合并', () async {
    server
      ..stardust = 77
      ..owned.add('card:sakura_pearl');
    final c = make();
    addTearDown(c.dispose);
    final states = <bool>[];
    c.addListener(() => states.add(c.loading));
    final first = c.refresh();
    final second = c.refresh();
    expect(c.loading, isTrue);
    await Future.wait([first, second]);
    expect(c.loading, isFalse);
    expect(states.first, isTrue);
    expect(c.walletState.stardust, 77);
    expect(c.isOwned(c.resolveItem('card:sakura_pearl')!), isTrue);
    expect(store.fetchCount, 1);
    expect(
      server.requests.where((r) => r.url.path.endsWith('/state')).length,
      1,
    );
    await c.refresh();
    expect(store.fetchCount, 1, reason: '默认不重复拉清单');
    await c.refresh(forceCatalog: true);
    expect(store.fetchCount, 2);
  });

  test('断网时保留缓存状态并给出错误提示，清单失败不报错', () async {
    final first = make();
    await first.refresh();
    await first.equip(DecorationCategory.avatarFrame, 'frame:starlight_ring');
    first.dispose();

    server.offline = true;
    store.items = null;
    final c = make();
    addTearDown(c.dispose);
    await c.initialize();
    expect(
      c.equipped.avatarFrame,
      'frame:starlight_ring',
      reason: '冷启动即恢复，不闪烁',
    );
    expect(c.walletState.stardust, 100);
    await c.refresh();
    expect(c.error, '网络不可用，请稍后重试');
    expect(c.walletState.stardust, 100);
    expect(c.catalog, isNotEmpty);
  });

  test('钱包与佩戴持久化，损坏缓存被忽略；storageScope 隔离账号', () async {
    final a = DecorationController(
      service: server.service(),
      store: store,
      storageScope: ':u1',
    );
    await a.refresh();
    await a.checkIn();
    a.dispose();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('decorations.wallet.v1:u1'), isNotNull);
    expect(prefs.getString('decorations.wallet.v1'), isNull);

    final other = DecorationController(store: store, storageScope: ':u2');
    await other.initialize();
    expect(other.walletState.stardust, 0);
    other.dispose();

    SharedPreferences.setMockInitialValues({
      'decorations.wallet.v1': '{bad json',
      'decorations.equipped.v1': jsonEncode({
        'chatBubble': 'bubble:cloud_soft',
      }),
    });
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await c.initialize();
    expect(c.equipped.chatBubble, 'bubble:cloud_soft');
    expect(c.ready, isTrue);
  });

  test('签到：成功累加星尘并记录奖励，重复签到不再请求', () async {
    final c = make();
    addTearDown(c.dispose);
    await c.refresh();
    final flags = <bool>[];
    c.addListener(() => flags.add(c.checkingIn));
    final reward = await c.checkIn();
    expect(reward, 10);
    expect(c.lastCheckInReward, 10);
    expect(c.walletState.stardust, 110);
    expect(c.walletState.checkedInToday, isTrue);
    expect(flags, contains(true));
    expect(c.checkingIn, isFalse);
    final before = server.requests.length;
    expect(await c.checkIn(), isNull);
    expect(server.requests.length, before);
  });

  test('签到被服务端判定重复时同步为已签到', () async {
    final c = make();
    addTearDown(c.dispose);
    await c.refresh();
    server.checkedIn = true;
    expect(await c.checkIn(), isNull);
    expect(c.walletState.checkedInToday, isTrue);
    expect(c.error, '今天已经签到过了');
  });

  test('购买：成功后扣星尘并拥有；免费装扮视为已拥有', () async {
    final c = make();
    addTearDown(c.dispose);
    await c.refresh();
    final item = c.resolveItem('frame:sakura_petal')!;
    expect(c.isOwned(item), isFalse);
    final future = c.purchase(item);
    expect(c.purchasingIds, {item.id});
    expect(await future, isTrue);
    expect(c.purchasingIds, isEmpty);
    expect(c.walletState.stardust, 70);
    expect(c.isOwned(item), isTrue);
    expect(await c.purchase(item), isTrue, reason: '已拥有直接成功');
    expect(c.isOwned(c.resolveItem('bubble:cloud_soft')!), isTrue);
    expect(
      server.requests.where((r) => r.url.path.endsWith('/purchase')).length,
      1,
    );
  });

  test('星尘不足：不发请求并提示；服务端拒绝时同样明确', () async {
    server.stardust = 10;
    final c = make();
    addTearDown(c.dispose);
    await c.refresh();
    final item = c.resolveItem('frame:golden_film')!;
    expect(await c.purchase(item), isFalse);
    expect(c.error, '星尘不足');
    expect(
      server.requests.where((r) => r.url.path.endsWith('/purchase')),
      isEmpty,
    );

    // 本地余额已过期（缓存 100，服务端实际 5）时由服务端兜底拒绝。
    server.stardust = 100;
    final stale = make();
    addTearDown(stale.dispose);
    await stale.refresh();
    server.stardust = 5;
    final cheap = stale.resolveItem('frame:sakura_petal')!;
    expect(await stale.purchase(cheap), isFalse);
    expect(stale.error, '星尘不足');
    expect(stale.isOwned(cheap), isFalse);
    expect(stale.purchasingIds, isEmpty);
  });

  test('佩戴乐观更新，成功后持久化；失败回滚并提示', () async {
    final c = make();
    addTearDown(c.dispose);
    await c.refresh();
    final item = c.resolveItem('frame:sakura_petal')!;
    expect(
      await c.equip(DecorationCategory.avatarFrame, item.id),
      isFalse,
      reason: '未拥有不能佩戴',
    );
    expect(c.error, '尚未拥有该装扮');
    await c.purchase(item);

    final seen = <String?>[];
    c.addListener(() => seen.add(c.equipped.avatarFrame));
    final future = c.equip(DecorationCategory.avatarFrame, item.id);
    expect(c.equippingCategory, DecorationCategory.avatarFrame);
    expect(c.equipped.avatarFrame, item.id, reason: '界面立即响应');
    expect(await future, isTrue);
    expect(c.equippingCategory, isNull);
    expect(server.equipped['avatarFrame'], item.id);
    expect(
      (await SharedPreferences.getInstance()).getString(
        'decorations.equipped.v1',
      ),
      contains(item.id),
    );

    server.failStatus = 500;
    server.failCode = 'server_error';
    expect(await c.equip(DecorationCategory.avatarFrame, null), isFalse);
    expect(c.equipped.avatarFrame, item.id, reason: '失败回滚');
    server.failStatus = null;
    expect(await c.equip(DecorationCategory.avatarFrame, null), isTrue);
    expect(c.equipped.avatarFrame, isNull);
    expect(
      await c.equip(DecorationCategory.chatBubble, 'frame:sakura_petal'),
      isFalse,
      reason: '分类不符',
    );
  });

  test('ensureAssetCached 并发去重、完成后通知刷新，失败进入冷却', () async {
    final c = make();
    addTearDown(c.dispose);
    final item = _remoteItem();
    var notified = 0;
    c.addListener(() => notified++);
    expect(c.cachedAssetFile(item), isNull);
    final results = await Future.wait([
      c.ensureAssetCached(item),
      c.ensureAssetCached(item),
      c.ensureAssetCached(item),
    ]);
    expect(store.downloadCount, 1);
    expect(results.every((f) => f != null), isTrue);
    expect(c.cachedAssetFile(item), results.first);
    expect(notified, greaterThan(0));
    await c.ensureAssetCached(item);
    expect(store.downloadCount, 1, reason: '命中内存');

    final broken = _remoteItem(
      id: 'frame:broken_one',
      asset: 'https://example.org/b.png',
    );
    store.failDownloads = true;
    expect(await c.ensureAssetCached(broken), isNull);
    expect(await c.ensureAssetCached(broken), isNull);
    expect(store.downloadCount, 2, reason: '失败后冷却期内不重复请求');
    expect(
      await c.ensureAssetCached(_remoteItem(id: 'frame:no_asset', asset: null)),
      isNull,
    );
  });

  test('无服务时仅离线渲染，操作给出未连接提示；reset 清除账号状态', () async {
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await c.refresh();
    expect(await c.checkIn(), isNull);
    expect(c.error, '尚未连接服务器');
    expect(await c.purchase(c.resolveItem('frame:sakura_petal')!), isFalse);
    expect(
      await c.equip(DecorationCategory.chatBubble, 'bubble:cloud_soft'),
      isFalse,
    );

    final online = make();
    addTearDown(online.dispose);
    await online.refresh();
    await online.equip(DecorationCategory.chatBubble, 'bubble:cloud_soft');
    await online.reset();
    expect(online.walletState.stardust, 0);
    expect(online.equipped.chatBubble, isNull);
    expect(
      (await SharedPreferences.getInstance()).getString(
        'decorations.wallet.v1',
      ),
      isNull,
    );
  });
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/bilibili/bili_favorite_store.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_parser.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/bilibili/bili_watch_page.dart';
import 'package:xingchen/party_favorite_button.dart';
import 'package:xingchen/party_source.dart';

const _bv = 'BV1xx411c7mD';
const _url = 'https://www.bilibili.com/video/$_bv';
const _detail = BiliVideoDetail(
  bvid: _bv,
  title: '月面漫步',
  author: '星辰',
  description: '',
  cover: 'https://i0.hdslb.com/bfs/cover.jpg',
  pages: [BiliPage(cid: 88, page: 1, part: '正片', duration: 60)],
);

class _Service extends BiliService {
  String? parsed;
  @override
  Future<BiliVideoId?> parse(String input) {
    parsed = input;
    return BiliParser((_) async => null).parse(input);
  }

  @override
  Future<BiliVideoDetail> detail({String? bvid, int? aid}) async => _detail;
  @override
  Future<List<BiliPlaySource>> playSources({
    required String bvid,
    required int cid,
    bool mp4Only = false,
  }) async => [
    BiliPlaySource(
      bvid: bvid,
      quality: 80,
      label: '高清',
      codec: 'AVC',
      videoUrl: 'https://media.test/1.mp4',
    ),
  ];
}

void main() {
  final store = BiliFavoriteStore.instance;
  final entry = BiliFavoriteEntry(
    url: 'https://m.bilibili.com/video/$_bv/?p=2&from=share',
    title: '月面漫步',
    upName: '星辰',
    savedAtMs: 123,
  );
  Future<void> reset() async {
    SharedPreferences.setMockInitialValues({});
    await store.load(null);
    await store.load('A');
  }

  test('按 BV 规范化和去重，按账号恢复，解绑后禁止写入', () async {
    await reset();
    expect(entry.url, _url);
    await store.toggle(entry);
    expect(store.isFavorite(_bv), isTrue);
    expect(store.isFavorite('$_url/?p=3'), isTrue);
    expect(store.isFavorite('https://example.org/video/$_bv'), isFalse);
    await store.load('B');
    expect(store.entries, isEmpty);
    await store.load('A');
    expect(store.entries.single.toJson(), entry.toJson());
    await store.toggle(
      BiliFavoriteEntry(bvid: _bv, title: '分 P', savedAtMs: 124),
    );
    expect(store.entries, isEmpty);
    await store.load(null);
    expect(await store.toggle(entry), isFalse);
    await store.load('A');
    expect(store.entries, isEmpty);
  });

  test('并发读取和写入不会把旧数据带到新账号，损坏条目独立丢弃', () async {
    await reset();
    await store.toggle(entry);
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().single;
    await prefs.setStringList(key, [
      'invalid',
      ...prefs.getStringList(key)!,
      '{}',
    ]);
    await store.load(null);
    final first = store.load('A');
    final old = store.remove(_url);
    await store.load('B');
    await first;
    expect(await old, isFalse);
    expect(store.entries, isEmpty);
    await store.load('A');
    expect(store.entries.single.url, _url);
  });

  testWidgets('收藏页明文选择和复制 URL、填入解析、取消及空状态', (t) async {
    await reset();
    final service = _Service();
    addTearDown(service.close);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await store.toggle(entry);
    await t.pumpWidget(
      MaterialApp(
        home: BiliWatchPage(service: service, onSelectVideo: (_) {}),
      ),
    );
    await t.tap(find.byTooltip('B 站收藏'));
    await t.pumpAndSettle();
    expect(t.widget<SelectableText>(find.byType(SelectableText)).data, _url);
    expect(find.text('UP 主 · 星辰'), findsOneWidget);
    await t.tap(find.text('复制链接'));
    await t.pumpAndSettle();
    expect(copied, _url);
    await t.tap(find.text('填入解析'));
    await t.pumpAndSettle();
    expect(service.parsed, _url);
    expect(find.text('选集与画质'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, _url);
    await t.tap(find.byTooltip('B 站收藏'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('取消收藏'));
    await t.pumpAndSettle();
    expect(store.entries, isEmpty);
    expect(find.text('在播放 B 站视频时点击顶部爱心即可收藏'), findsOneWidget);
  });

  Widget player(Future<BiliVideoDetail> detail) => MaterialApp(
    home: Scaffold(
      body: PartyFavoriteButton(
        source: PartySource.video(_detail.episodes.first.payload),
        current: () => true,
        videoDetail: () => detail,
        liveDetail: () => null,
      ),
    ),
  );

  testWidgets('顶栏收藏复用视频详情、同步爱心和轻提示', (t) async {
    await reset();
    await t.pumpWidget(player(Future.value(_detail)));
    await t.tap(find.byTooltip('收藏视频'));
    await t.pumpAndSettle();
    expect(find.text('已收藏，可在 B 站片源页右上角查看链接'), findsOneWidget);
    final item = store.entries.single;
    expect(
      (item.url, item.title, item.upName, item.cover),
      (_url, '月面漫步', '星辰', _detail.cover),
    );
    await t.tap(find.byTooltip('取消收藏'));
    await t.pumpAndSettle();
    expect(find.text('已取消收藏'), findsOneWidget);
    expect(store.entries, isEmpty);
  });

  testWidgets('等待视频详情时切号，迟到的收藏失效', (t) async {
    await reset();
    final pending = Completer<BiliVideoDetail>();
    await t.pumpWidget(player(pending.future));
    await t.tap(find.byTooltip('收藏视频'));
    await store.load('B');
    pending.complete(_detail);
    await t.pumpAndSettle();
    expect(store.entries, isEmpty);
    expect(find.byTooltip('收藏视频'), findsNothing);
    await store.load('A');
    expect(store.entries, isEmpty);
  });
}

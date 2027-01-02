import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/douyin/douyin_account.dart';
import 'package:xingchen/douyin/douyin_auth.dart';
import 'package:xingchen/douyin/douyin_favorite_store.dart';
import 'package:xingchen/douyin/douyin_models.dart';
import 'package:xingchen/douyin/douyin_service.dart';
import 'package:xingchen/douyin/douyin_watch_page.dart';

import 'fixtures.dart';

class StubService extends DouyinService {
  Future<DouyinVideoDetail>? pending;
  bool fail = false;
  final ids = <String>[], keywords = <String>[];
  @override
  Future<DouyinVideoDetail> fetchVideoDetail(String id) async {
    ids.add(id);
    if (fail) throw const DouyinException('请使用网页内解析');
    return pending ?? videoDetail;
  }

  @override
  Future<List<DouyinSearchResult>> searchVideos(String keyword) async {
    keywords.add(keyword);
    return [
      const DouyinSearchResult(
        awemeId: videoId,
        title: '搜索合成作品',
        author: '作者',
        cover: '',
        durationSec: 15,
      ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const vault = MethodChannel('xingchen/douyin');
  final store = DouyinFavoriteStore.instance;
  late DouyinAuth auth;
  late StubService service;
  String? stored, copied;
  DouyinSelectionResult? selected;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    stored = copied = null;
    selected = null;
    messenger.setMockMethodCallHandler(vault, (call) async {
      if (call.method == 'read') return stored;
      if (call.method == 'write') stored = call.arguments as String;
      if (call.method == 'clear') stored = null;
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': '7.43 复制打开抖音 $videoUrl 合成口令'};
      }
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    service = StubService();
  });
  tearDown(() {
    auth.dispose();
    service.close();
    messenger.setMockMethodCallHandler(vault, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  Future<void> prepare() async {
    auth = DouyinAuth();
    await store.load(null);
    await store.load('A');
    await auth.bind('A');
  }

  Widget page(Brightness brightness) => MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: DouyinWatchPage(
      auth: auth,
      service: service,
      onSelectVideo: (value) => selected = value,
    ),
  );
  Future<void> scrollTo(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('$brightness 绑定弹窗、遮掩切换、加密保存和退出', (t) async {
      await prepare();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(body: DouyinAccount(auth)),
        ),
      );
      expect(find.text('登录绑定 Cookie（片源与直播通用）'), findsOneWidget);
      await t.tap(find.text('绑定'));
      await t.pumpAndSettle();
      expect(find.text('网页登录抖音（推荐）'), findsOneWidget);
      await t.tap(find.text('粘贴 Cookie（备用）'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), '合成昵称');
      await t.enterText(fields.at(1), 'sessionid=synthetic; ignored=no');
      expect(t.widget<TextField>(fields.at(1)).obscureText, isTrue);
      await t.tap(find.byTooltip('显示 Cookie'));
      await t.pump();
      expect(t.widget<TextField>(fields.at(1)).obscureText, isFalse);
      await t.tap(find.text('加密保存'));
      await t.pumpAndSettle();
      expect(stored, contains('synthetic'));
      expect(stored, isNot(contains('ignored')));
      expect(find.text('合成昵称'), findsOneWidget);
      expect(find.text('本机保存 · 片源与直播可用'), findsOneWidget);
      await t.tap(find.text('退出抖音登录'));
      await t.pumpAndSettle();
      expect(auth.isLoggedIn, isFalse);
      expect(stored, isNull);
      expect(t.takeException(), isNull);
    });
    testWidgets('$brightness 竖屏粘贴解析、同房选择、收藏复制与移除', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 800);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await prepare();
      await t.pumpWidget(page(brightness));
      await t.tap(find.byTooltip('粘贴'));
      await t.pumpAndSettle();
      expect(service.ids, [videoId]);
      expect(find.text('合成作品'), findsOneWidget);
      await scrollTo(t, find.text('同房一起看'));
      await t.tap(find.text('同房一起看'));
      await t.pumpAndSettle();
      expect(selected?.source.url, playSource.url);
      await t.tap(find.byTooltip('收藏视频'));
      await t.pumpAndSettle();
      expect(store.entries, hasLength(1));
      await t.tap(find.byTooltip('抖音收藏'));
      await t.pumpAndSettle();
      expect(find.text('作者 · 合成作者'), findsOneWidget);
      await t.tap(find.text('复制链接'));
      await t.pumpAndSettle();
      expect(copied, videoUrl);
      await t.tap(find.text('填入解析'));
      await t.pumpAndSettle();
      expect(service.ids, [videoId, videoId]);
      await t.tap(find.byTooltip('抖音收藏'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('取消收藏'));
      await t.pumpAndSettle();
      expect(store.entries, isEmpty);
      expect(t.takeException(), isNull);
    });
    testWidgets('$brightness 横屏关键词搜索与结果选择', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(800, 360);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await prepare();
      await t.pumpWidget(page(brightness));
      await t.enterText(find.byType(TextField), '合成风景');
      await scrollTo(t, find.text('解析 / 搜索'));
      await t.tap(find.text('解析 / 搜索'));
      await t.pumpAndSettle();
      expect(service.keywords, ['合成风景']);
      await scrollTo(t, find.text('搜索合成作品'));
      await t.tap(find.text('搜索合成作品'));
      await t.pumpAndSettle();
      expect(service.ids, [videoId]);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('切号自动关闭 Cookie 弹窗并清空输入，旧页禁止继续操作', (t) async {
    await prepare();
    await t.pumpWidget(page(Brightness.light));
    await t.tap(find.text('绑定'));
    await t.pumpAndSettle();
    await t.tap(find.text('粘贴 Cookie（备用）'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'sessionid=old-account');
    await auth.bind('B');
    await t.pumpAndSettle();
    expect(find.text('绑定本机抖音账号'), findsNothing);
    expect(find.text('账号已切换，请重新打开抖音片源'), findsOneWidget);
    expect(auth.isLoggedIn, isFalse);
    expect(t.takeException(), isNull);
  });
  testWidgets('迟到解析结果不会跨账号回填', (t) async {
    final pending = Completer<DouyinVideoDetail>();
    service.pending = pending.future;
    await prepare();
    await t.pumpWidget(page(Brightness.dark));
    await t.tap(find.byTooltip('粘贴'));
    await t.pump();
    await t.pump();
    await auth.bind('B');
    pending.complete(videoDetail);
    await t.pumpAndSettle();
    expect(find.text('合成作品'), findsNothing);
    expect(find.text('账号已切换，请重新打开抖音片源'), findsOneWidget);
  });
  testWidgets('直播链提示去直播广场；失败显示明确点击的网页兜底', (t) async {
    await prepare();
    await t.pumpWidget(page(Brightness.light));
    await t.enterText(find.byType(TextField), 'https://live.douyin.com/123');
    await t.tap(find.text('解析 / 搜索'));
    await t.pumpAndSettle();
    expect(find.text(douyinLiveLinkMessage), findsOneWidget);
    expect(service.ids, isEmpty);
    service.fail = true;
    await t.enterText(find.byType(TextField), videoUrl);
    await t.tap(find.text('解析 / 搜索'));
    await t.pumpAndSettle();
    expect(find.text('网页内解析'), findsOneWidget);
    expect(find.text('请使用网页内解析'), findsOneWidget);
  });
  testWidgets('无效 Cookie 保留校验提示并且不会写入槽', (t) async {
    await prepare();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DouyinAccount(auth))));
    await t.tap(find.text('绑定'));
    await t.pumpAndSettle();
    await t.tap(find.text('粘贴 Cookie（备用）'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'not_a_cookie=value');
    await t.tap(find.text('加密保存'));
    await t.pumpAndSettle();
    expect(stored, isNull);
    expect(find.textContaining('未找到有效会话'), findsOneWidget);
  });
}

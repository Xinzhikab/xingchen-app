import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';
import 'package:xingchen/watch_album.dart';
import 'package:xingchen/watch_album_page.dart';

class _AlbumTheme extends ThemePackController {
  @override
  ResolvedThemePack resolve(Brightness brightness) => const ResolvedThemePack(
    data: ThemePackData(
      colors: {'card': Color(0xffddeeff)},
      surfaces: {'cardBorderColor': Color(0xff336699), 'cardRadius': 24.0},
    ),
  );
}

WatchAlbumPhoto _photo(int n, String title, {String? work, String? source}) =>
    WatchAlbumPhoto.capture(
      path: '/tmp/watch_album/12345678-1234-1234-1234-00000000000$n.jpg',
      width: 1920,
      height: 1080,
      title: title,
      roomId: 'A',
      positionMs: 1000,
      createdAt: DateTime(2026, 1, n),
      workTitle: work,
      sourceKind: source,
    );

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, List<WatchAlbumPhoto> photos) async {
  SharedPreferences.setMockInitialValues({});
  final store = WatchAlbumStore(deleteFrame: (_) async {});
  final theme = _AlbumTheme();
  addTearDown(store.dispose);
  addTearDown(theme.dispose);
  for (final photo in photos) {
    await store.add('alice', photo);
  }
  await tester.pumpWidget(
    ThemePackScope(
      controller: theme,
      child: MaterialApp(
        home: WatchAlbumPage(accountScope: 'alice', store: store),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('窄屏长片名可横向滑动至末尾分类，筛选后仍能展开照片', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.reset);
    await _open(tester, [
      _photo(1, 'P1 · 开场'),
      _photo(2, '第二部影片'),
      _photo(3, '长片名' * 20),
    ]);
    expect(find.text('B 站 (1)').hitTestable(), findsNothing);
    await tester.drag(find.text('全部 (3)'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await _tap(tester, 'B 站 (1)');
    expect(find.text('第二部影片'), findsNothing);
    await _tap(tester, 'P1 · 开场');
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部按分类最新时间排列，胶囊可筛选单一来源或影片并返回全部', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1100);
    addTearDown(tester.view.reset);
    await _open(tester, [
      _photo(1, 'P1 · 片头'),
      _photo(2, '远行 S01E01'),
      _photo(3, '赛场', source: 'live'),
      _photo(4, 'P4 · 花絮'),
      _photo(5, '重逢', work: '远行', source: 'drive'),
    ]);
    expect(find.text('全部 (5)'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    expect(find.byType(SliverGrid), findsNWidgets(3));
    expect(find.text('2 张'), findsNWidgets(2));
    expect(find.text('1 张'), findsOneWidget);
    expect(find.byIcon(Icons.movie_filter_rounded), findsOneWidget);
    expect(find.byIcon(Icons.tv_rounded), findsOneWidget);
    expect(find.byIcon(Icons.sensors_rounded), findsOneWidget);
    Offset at(String text) => tester.getTopLeft(find.text(text));
    expect(at('重逢').dy, at('远行 S01E01').dy);
    expect(at('重逢').dx, lessThan(at('远行 S01E01').dx));
    expect(at('重逢').dy, lessThan(at('P4 · 花絮').dy));
    expect(at('P4 · 花絮').dy, lessThan(at('赛场').dy));
    await _tap(tester, 'B 站 (2)');
    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.text('重逢'), findsNothing);
    expect(find.text('赛场'), findsNothing);
    expect(at('P4 · 花絮').dx, lessThan(at('P1 · 片头').dx));
    await _tap(tester, '直播 (1)');
    expect(find.text('赛场'), findsOneWidget);
    expect(find.text('P1 · 片头'), findsNothing);
    await _tap(tester, '远行 (2)');
    expect(find.text('重逢'), findsOneWidget);
    expect(find.text('远行 S01E01'), findsOneWidget);
    expect(find.text('赛场'), findsNothing);
    await _tap(tester, '全部 (5)');
    await tester.tap(find.byTooltip('照片排序'));
    await tester.pumpAndSettle();
    await _tap(tester, '最早拍摄');
    expect(at('赛场').dy, lessThan(at('P1 · 片头').dy));
    expect(at('P1 · 片头').dy, lessThan(at('重逢').dy));
    expect(at('远行 S01E01').dx, lessThan(at('重逢').dx));
  });

  testWidgets('主题背景、卡片填色与边框生效，全屏可分享，移除最后一张后回到全部', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () =>
          messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, null),
    );
    final live = _photo(2, '晚会直播');
    await _open(tester, [_photo(1, '远行'), live]);
    expect(
      tester.widget<ThemePackBackground>(find.byType(ThemePackBackground)).slot,
      ThemeAssetSlot.otherBg,
    );
    expect(find.text('B 站 (0)'), findsNothing);
    await _tap(tester, '直播 (1)');
    final card = tester
        .widgetList<Material>(find.byType(Material))
        .singleWhere((m) => m.color == const Color(0xffddeeff));
    final shape = card.shape! as RoundedRectangleBorder;
    expect(shape.side.color, const Color(0xff336699));
    expect(shape.borderRadius, BorderRadius.circular(24));
    await _tap(tester, '晚会直播');
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('保存到手机相册'), findsOneWidget);
    await tester.tap(find.byTooltip('分享照片'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'shareFrame');
    expect(calls.single.arguments, {'path': live.path});
    await tester.tap(find.byTooltip('照片操作'));
    await tester.pumpAndSettle();
    expect(find.text('编辑配文'), findsOneWidget);
    await _tap(tester, '删除照片');
    await _tap(tester, '删除');
    expect(find.text('直播 (1)'), findsNothing);
    expect(find.text('全部 (1)'), findsOneWidget);
    expect(find.text('远行'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byType(ChoiceChip).first).selected,
      isTrue,
    );
    await tester.tap(find.byTooltip('清空相册'));
    await tester.pumpAndSettle();
    await _tap(tester, '清空');
    expect(find.text('0 张照片'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('在放映室播放时点击截图，即可记录精彩瞬间'), findsOneWidget);
  });
}

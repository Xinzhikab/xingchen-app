import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/screens/source_hub.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart';

void main() {
  test('旧网盘探测/原生红果/离线缓存保留源码但没有UI调用入口', () {
    final source = File('lib/screens/source.dart').readAsStringSync();
    final hub = File('lib/screens/source_hub.dart').readAsStringSync();
    final library = File('lib/screens/library.dart').readAsStringSync();
    expect('$source$hub', isNot(contains("import 'quark.dart'")));
    expect('$source$hub', isNot(contains("import 'hongguo.dart'")));
    expect(RegExp(r'\b_legacyPlay\s*\(').allMatches(library), hasLength(1));
    expect(
      RegExp(r'\b_showBatchCacheSheet\s*\(').allMatches(library),
      hasLength(1),
    );
    for (final value in ['clear', 'diagplay', 'repair', 'sample']) {
      expect(library, isNot(contains("value: '$value'")));
    }
    expect(library, isNot(contains("_menuItem(ctx, 'cache_download'")));
    expect(library, isNot(contains("_menuItem(ctx, 'cache_cancel'")));
    expect(library, isNot(contains('onTap: () => _play(')));
  });

  testWidgets('直播分类提供房间资源入口并保留本机关注', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const MediaSourceCategoryScreen(
          category: MediaSourceCategory.live,
        ),
      ),
    );
    expect(find.text('本机直播关注'), findsOneWidget);
    await tester.tap(find.text('房间直播'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前服务端尚未开放片源能力'), findsOneWidget);
    expect(find.text('刷新房间直播'), findsNothing);
  });

  testWidgets('片源仅四类配置卡，找片保留在片库分类组件', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(body: SourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    for (final category in MediaSourceCategory.values) {
      expect(
        find.byKey(ValueKey('source-config-${category.name}')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('source-${category.name}')), findsNothing);
    }
    expect(find.text('找片'), findsNothing);
    expect(find.byType(LongPressDraggable<String>),findsNWidgets(4));
    expect(find.text('片源配置与探测'),findsNothing);
    final row = find
        .ancestor(
          of: find.byKey(const ValueKey('source-config-drive')),
          matching: find.byType(AppGlassSurface),
        )
        .first;
    final rect = tester.getRect(row);
    // 标题与状态胶囊之间的空白区域也属于整行配置命中。
    await tester.tapAt(
      Offset(rect.left + rect.width * .55, rect.top + rect.height * .28),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前服务端尚未开放片源能力'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
  testWidgets('App 入口仅保留B站同步，缺授权适配不造播放按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const MediaSourceCategoryScreen(
          category: MediaSourceCategory.apps,
        ),
      ),
    );
    expect(find.text('红果同步'), findsNothing);
    expect(find.text('B站同步'), findsOneWidget);
    expect(find.text('抖音一起刷'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byIcon(Icons.play_arrow), findsNothing);
    await tester.tap(find.text('B站同步'));
    await tester.pumpAndSettle();
    expect(find.text('App同步内容'), findsOneWidget);
    expect(find.textContaining('当前服务端尚未开放片源能力'), findsOneWidget);
    expect(find.text('刷新房间同步内容'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

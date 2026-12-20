import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/home_playback_card.dart';
import 'package:sw_app/screens/couple_accent_setting.dart';
import 'package:sw_app/screens/glass_intensity_setting.dart';
import 'package:sw_app/screens/profile.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/theme.dart';

void main() {
  testWidgets('360原稿主卡比例与PNG封面结构保持单一主动作', (tester) async {
    tester.view.physicalSize = const Size(360, 752);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 17),
      child: HomePlaybackCard(room: const {'id': 'A'},
        playback: const {'fileId': 'synthetic', 'currentTime': 21, 'isPlaying': true},
        files: const [{'id': 'synthetic', 'title': '本房合成影片'}],
        onEnter: () {}, onPick: () {}, onJoin: () {}),
    ))));
    final size = tester.getSize(find.byType(HomePlaybackCard));
    expect(size.width, 326);
    expect(size.height, closeTo(size.width * .73, 1));
    final image = tester.widget<Image>(find.byType(Image));
    expect((image.image as AssetImage).assetName, 'assets/ui/tide.png');
    expect(image.fit, BoxFit.cover);
    expect(find.text('房间正在播放'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('超出电影总时长的旧时钟不能显示成正在播放或已看完', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomePlaybackCard(
      room: const {'id':'A'}, playback: const {'roomId':'A', 'fileId':'f',
        'currentTime':37256, 'duration':6120, 'isPlaying':true},
      files: const [{'id':'f', 'title':'合成电影'}],
      onEnter: () {}, onPick: () {}, onJoin: () {},
    ))));
    expect(find.text('房间正在播放'), findsNothing);
    expect(find.text('1:42:00 / 1:42:00'), findsNothing);
    expect(find.text('进度待同步'), findsOneWidget);
  });

  testWidgets('主卡长时进度统一小时格式且主按钮高对比可进入', (tester) async {
    var enters = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePlaybackCard(
            room: const {'id': 'A'},
            playback: const {
              'roomId': 'A',
              'fileId': 'synthetic',
              'currentTime': 3600,
              'duration': 6120,
              'isPlaying': true,
            },
            files: const [
              {'id': 'synthetic', 'roomId': 'A', 'title': '合成影片'},
            ],
            onEnter: () => enters++,
            onPick: () {},
            onJoin: () {},
          ),
        ),
      ),
    );
    expect(find.text('1:00:00 / 1:42:00'), findsOneWidget);
    expect(find.text('房间正在播放'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    final foreground = button.style!.foregroundColor!.resolve({})!;
    final gradient = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).map((w) => w.decoration).whereType<BoxDecoration>().map((d) => d.gradient).whereType<LinearGradient>().firstWhere((g) => g.colors.contains(const Color(0xFFB0CAFF)));
    final background = gradient.colors[1];
    final contrast =
        (background.computeLuminance() + .05) /
        (foreground.computeLuminance() + .05);
    expect(contrast, greaterThan(4.5));
    await tester.tap(find.text('进入房间'));
    expect(enters, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('光环星球窄屏不挤文字，暖粉关闭与快速切换遵从公共语义色', (tester) async {
    tester.view.physicalSize = const Size(280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = AppThemeColor.coupleAccentMode;
    addTearDown(() => AppThemeColor.setCoupleAccentMode(previous));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const Expanded(child: Text('当前房间的相册、日记与心情暂未开放')),
                const SizedBox(width: 8),
                const CoupleOrbitDecoration(),
              ],
            ),
          ),
        ),
      ),
    );
    for (final mode in [
      AppCoupleAccentMode.expanded,
      AppCoupleAccentMode.none,
      AppCoupleAccentMode.accents,
      AppCoupleAccentMode.none,
    ]) {
      AppThemeColor.setCoupleAccentMode(mode);
      await tester.pump();
      final painted = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(CoupleOrbitDecoration),
          matching: find.byType(CustomPaint),
        ),
      );
      final painter = painted.painter! as CoupleOrbitPainter;
      expect(painter.tint, P.couple);
      if (mode == AppCoupleAccentMode.none) expect(painter.tint, P.primary);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('播放卡窄屏长名、缺总时长仍展示真实进度，仅一个主入口', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var entered = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomePlaybackCard(
              room: const {'id': 'A'},
              playback: const {
                'roomId': 'A',
                'fileId': 'film',
                'currentTime': 72,
                'isPlaying': false,
              },
              files: [
                {'id': 'film', 'roomId': 'A', 'title': '合成的很长影片标题' * 8},
              ],
              onEnter: () => entered++,
              onPick: () {},
              onJoin: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('当前进度 1:12'), findsOneWidget);
    expect(find.text('房间已暂停'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    await tester.tap(find.text('进入房间'));
    expect(entered, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同id跨房文件和链接不泄露，空房仍可进入现场', (tester) async {
    Widget card(Map<String, dynamic> pb, List<Map<String, dynamic>> files) =>
        MaterialApp(
          home: Scaffold(
            body: HomePlaybackCard(
              room: const {'id': 'A'},
              playback: pb,
              files: files,
              onEnter: () {},
              onPick: () {},
              onJoin: () {},
            ),
          ),
        );
    await tester.pumpWidget(
      card(
        {'roomId': 'A', 'fileId': 'film'},
        [
          {'id': 'film', 'roomId': 'B', 'title': '其他房私密片名'},
        ],
      ),
    );
    expect(find.text('其他房私密片名'), findsNothing);
    await tester.pumpWidget(
      card(
        {'roomId': 'A', 'fileId': 'film'},
        [
          {
            'id': 'film',
            'roomId': 'A',
            'title': 'https://synthetic.test/private?token=value',
          },
        ],
      ),
    );
    expect(find.textContaining('synthetic.test'), findsNothing);
    await tester.pumpWidget(card({'roomId': 'B', 'fileId': 'film'}, []));
    expect(find.text('去片库选片'), findsOneWidget);
    expect(find.text('进入房间'), findsOneWidget);
    expect(find.text('房间正在播放'), findsNothing);
  });

  testWidgets('暖粉与玻璃三档窄屏可操作，暖粉失败可快速重试', (tester) async {
    tester.view.physicalSize = const Size(280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = AppThemeColor.coupleAccentMode;
    final glass = AppSession.I.liquidGlassMode;
    addTearDown(() async {
      AppThemeColor.setCoupleAccentMode(previous);
      await AppSession.I.setLiquidGlassMode(glass);
    });
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                CoupleAccentSetting(
                  save: (mode) async {
                    if (++calls == 1) throw StateError('do not echo');
                    AppThemeColor.setCoupleAccentMode(mode);
                  },
                ),
                const GlassIntensitySetting(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('扩展'));
    await tester.pumpAndSettle();
    expect(find.text('外观偏好保存失败，请重试'), findsOneWidget);
    await tester.tap(find.text('扩展'));
    await tester.pumpAndSettle();
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.expanded);
    await tester.tap(find.text('关闭').first);
    await tester.pumpAndSettle();
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.none);
    for (final mode in AppLiquidGlassMode.values) {
      await tester.tap(find.text(mode.label).last);
      await tester.pumpAndSettle();
      expect(AppSession.I.liquidGlassMode, mode);
      expect(AppThemeColor.liquidGlassMode, mode);
    }
    expect(tester.takeException(), isNull);
  });
}

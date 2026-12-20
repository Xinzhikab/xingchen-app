import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/banner.dart' as prism;
import 'package:prism_ui/color.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/measure.dart' as prism;
import 'package:prism_ui/navigation_dock.dart' as prism;
import 'package:prism_ui/surface.dart' as prism;
import 'package:prism_ui/switch.dart' as prism;
import 'package:prism_ui/theme_cross_fade.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart';

void _resetThemeDefaults() {
  AppThemeColor.nightMode = false;
  AppThemeColor.select(AppThemeColor.defaultIndex);
  AppThemeColor.setColorStyle(prism.ColorStyle.vivid);
  AppThemeColor.setPureBlack(false);
  AppThemeColor.setLiquidGlassMode(AppLiquidGlassMode.standard);
}

Widget _wrapPrismMaterialApp({
  required bool dark,
  required AppLiquidGlassMode glassMode,
  required Widget home,
}) {
  AppThemeColor.nightMode = dark;
  AppThemeColor.setLiquidGlassMode(glassMode);
  return MaterialApp(
    theme: buildTheme(),
    darkTheme: buildTheme(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: (ctx, child) {
      final prismTheme = buildPrismTheme(dark: dark);
      return prism.Theme(
        data: prismTheme,
        child: prism.ThemeCrossFade(
          child: Builder(
            builder: (prismCtx) {
              final scale = MediaQuery.textScalerOf(prismCtx).scale(1.0);
              return prism.MeasureScope(
                measure: prism.Measure.of(prismCtx, scale),
                child: prism.LiquidGlassScope(
                  enabled: glassMode.enabled,
                  quality:
                      glassMode.quality ?? prism.LiquidGlassQuality.standard,
                  child: prism.LiquidGlassHost(
                    enabled: glassMode.enabled,
                    child: prism.BannerHost(
                      stacked: false,
                      topInset: 0,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
    home: home,
  );
}

void main() {
  setUp(() {
    _resetThemeDefaults();
  });

  tearDown(() {
    _resetThemeDefaults();
  });

  test('一期星空表面、暖粉语义色、系统字体和线性入口', () {
    final light = buildPrismTheme(dark: false).colorScheme;
    final dark = buildPrismTheme(dark: true).colorScheme;
    expect(light.surface, const Color(0xFFF8FBFF));
    expect(prism.SurfaceLevel.page.colorOf(light), const Color(0xFFEBF2FC));
    expect(dark.surface, const Color(0xFF101437));
    expect(D.bg, Colors.black);
    expect(light.onSurface.computeLuminance(), lessThan(0.1));
    expect(dark.onSurface.computeLuminance(), greaterThan(0.8));
    expect(kFont, isNull);
    expect(t(17).fontFamily, isNull);
    expect(buildTheme().textTheme.bodyMedium!.fontFamily, isNot('subfont'));
    expect(AppThemeColor.liquidGlassMode, AppLiquidGlassMode.standard);
    expect(CapsuleTabBar.items.first.$1, AppIcons.watchTogether);
    expect(AppIcons.couple, Icons.favorite_border);
    for (final night in [false, true]) {
      AppThemeColor.nightMode = night;
      for (final pair in [
        (P.couple, P.onCouple),
        (P.coupleContainer, P.onCoupleContainer),
      ]) {
        final luminances = [pair.$1.computeLuminance(), pair.$2.computeLuminance()]..sort();
        expect((luminances.last + 0.05) / (luminances.first + 0.05), greaterThan(4.5));
      }
    }
    AppThemeColor.select(2);
    expect(buildPrismTheme(dark: true).colorScheme.surface, dark.surface);
    expect(AppThemeColor.primary, const Color(0xFFFF2D55));
  });

  test('交错亮暗复用主题与 elevated，外观变化使有界缓存失效', () {
    final light = buildPrismTheme(dark: false);
    final dark = buildPrismTheme(dark: true);
    for (var i = 0; i < 20; i++) {
      expect(identical(buildPrismTheme(dark: false), light), isTrue);
      expect(identical(buildPrismTheme(dark: true), dark), isTrue);
      expect(identical(buildPrismTheme(dark: true).elevatedColorScheme,
          dark.elevatedColorScheme), isTrue);
    }
    expect(identical(P.prismScheme, light.colorScheme), isTrue);
    AppThemeColor.nightMode = true;
    expect(identical(P.prismScheme, dark.colorScheme), isTrue);
    AppThemeColor.setLiquidGlassMode(AppLiquidGlassMode.ultra);
    expect(identical(buildPrismTheme(dark: false), light), isTrue);
    AppThemeColor.select(1);
    final blue = buildPrismTheme(dark: true);
    expect(blue.colorScheme.primary, isNot(dark.colorScheme.primary));
    AppThemeColor.setColorStyle(prism.ColorStyle.monochrome);
    final mono = buildPrismTheme(dark: true);
    expect(mono.colorScheme.primary, isNot(blue.colorScheme.primary));
    AppThemeColor.setPureBlack(true);
    final black = buildPrismTheme(dark: true);
    expect(black.colorScheme.surface, Colors.black);
    expect(black.elevatedColorScheme!.surface, black.colorScheme.surfaceContainer);
    expect(identical(black, mono), isFalse);
    _resetThemeDefaults();
    // 回到旧配置会创建新对象，历史配置未累积在缓存里。
    expect(identical(buildPrismTheme(dark: false), light), isFalse);
  });

  group('局部玻璃主题与半透明 tint 回归', () {
    Color fillOf(WidgetTester tester, Finder surface, AppLiquidGlassMode mode) {
      if (mode.enabled) {
        return tester
            .widget<prism.LiquidGlass>(
              find
                  .descendant(
                    of: surface,
                    matching: find.byType(prism.LiquidGlass),
                  )
                  .first,
            )
            .style
            .tint;
      }
      return (tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: surface,
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as ShapeDecoration)
          .color!;
    }

    for (final mode in AppLiquidGlassMode.values) {
      for (final dark in [true, false]) {
        testWidgets('${mode.name} 局部 ${dark ? "深" : "浅"}色覆盖相反全局主题', (
          tester,
        ) async {
          final localTheme = buildPrismTheme(dark: dark);
          final cs = localTheme.colorScheme;
          const whiteTint = Color(0x24FFFFFF);
          const greenTint = Color(0x1834C759);
          const seed = Color(0xFF007AFF);
          const fallback = Color(0xCC182234);
          const border = BorderSide(color: Colors.orange, width: 2);
          var tapped = false;
          await tester.pumpWidget(
            _wrapPrismMaterialApp(
              dark: !dark,
              glassMode: mode,
              home: Scaffold(
                body: prism.Theme(
                  data: localTheme,
                  child: Column(
                    children: [
                      AppGlassButton(
                        key: const ValueKey('white'),
                        icon: Icons.play_arrow,
                        preset: AppGlassPreset.tinted,
                        tintColor: whiteTint,
                        onTap: () => tapped = true,
                      ),
                      const AppGlassPill(
                        key: ValueKey('green'),
                        preset: AppGlassPreset.tinted,
                        tintColor: greenTint,
                        child: Text(
                          '选中',
                          style: TextStyle(color: Colors.green),
                        ),
                      ),
                      const AppGlassSurface(
                        key: ValueKey('seed'),
                        preset: AppGlassPreset.tinted,
                        tintColor: seed,
                        child: SizedBox(width: 44, height: 44),
                      ),
                      const AppGlassSurface(
                        key: ValueKey('fallback'),
                        fallbackColor: fallback,
                        fallbackBorder: border,
                        child: SizedBox(width: 44, height: 44),
                      ),
                      const AppGlassButton(
                        key: ValueKey('regular'),
                        icon: Icons.close,
                        foregroundColor: Colors.amber,
                      ),
                      const AppGlassDialogSurface(child: Text('局部弹窗')),
                      for (final tint in const [Color(0xE6FFFFFF), Color(0xE6000000)])
                        AppGlassButton(
                          key: ValueKey(tint),
                          preset: AppGlassPreset.tinted,
                          tintColor: tint,
                          icon: Icons.pause,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final tint in const [Color(0xE6FFFFFF), Color(0xE6000000)]) {
            final button = find.byKey(ValueKey(tint));
            final foreground = tester.widget<Icon>(find.descendant(
              of: button, matching: find.byType(Icon),
            )).color!;
            final background = Color.alphaBlend(fillOf(tester, button, mode), cs.chromeSurface);
            final luminances = [foreground.computeLuminance(), background.computeLuminance()]..sort();
            expect((luminances.last + 0.05) / (luminances.first + 0.05), greaterThan(4.5));
            expect(foreground, tint == const Color(0xE6FFFFFF) ? Colors.black : Colors.white);
          }
          for (final entry in {
            'white': whiteTint,
            'green': greenTint,
          }.entries) {
            final fill = fillOf(tester, find.byKey(ValueKey(entry.key)), mode);
            final composite = Color.alphaBlend(entry.value, cs.chromeSurface);
            expect(
              fill,
              mode.enabled ? composite.withValues(alpha: 0.82) : composite,
            );
            // 验证白色视频图标与绿色选中标记实际使用的底色未被提亮成白/纯绿。
            if (dark) {
              final foreground = entry.key == 'white'
                  ? Colors.white
                  : Colors.green;
              final background = Color.alphaBlend(fill, cs.chromeSurface);
              final contrast =
                  (foreground.computeLuminance() + 0.05) /
                  (background.computeLuminance() + 0.05);
              expect(contrast, greaterThan(3));
            }
          }
          expect(
            fillOf(tester, find.byKey(const ValueKey('seed')), mode),
            mode.enabled ? seed.withValues(alpha: 0.82) : seed,
          );
          final icon = tester.widget<Icon>(
            find.descendant(
              of: find.byKey(const ValueKey('white')),
              matching: find.byType(Icon),
            ),
          );
          expect(icon.color, dark ? Colors.white : Colors.black);
          final regular = find.byKey(const ValueKey('regular'));
          expect(
            tester
                .widget<Icon>(
                  find.descendant(of: regular, matching: find.byType(Icon)),
                )
                .color,
            Colors.amber,
          );
          if (mode.enabled) {
            expect(
              fillOf(tester, regular, mode),
              prism.LiquidGlassStyle.regular(cs).tint,
            );
          } else {
            expect(fillOf(tester, regular, mode), cs.chromeSurface);
            final decorated = tester.widget<DecoratedBox>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('fallback')),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            );
            final decoration = decorated.decoration as ShapeDecoration;
            expect(decoration.color, fallback);
            expect(
              (decoration.shape as RoundedSuperellipseBorder).side,
              border,
            );
          }
          final dialogSurface = tester.widget<AppGlassSurface>(
            find.descendant(
              of: find.byType(AppGlassDialogSurface),
              matching: find.byType(AppGlassSurface),
            ),
          );
          expect(dialogSurface.rim!.side, prism.LiquidGlassRim.alert(cs).side);
          expect(dialogSurface.shadows, prism.menuShadows(cs));
          expect(
            DefaultTextStyle.of(tester.element(find.text('局部弹窗'))).style.color,
            cs.onSurface,
          );
          await tester.tap(find.byKey(const ValueKey('white')));
          await tester.pumpAndSettle();
          expect(tapped, isTrue);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('缺少 prism.Theme 和玻璃 Scope 时沿用全局深色实色回退', (tester) async {
      AppThemeColor.nightMode = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(child: AppGlassButton(icon: Icons.close)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        fillOf(tester, find.byType(AppGlassButton), AppLiquidGlassMode.none),
        P.prismScheme.chromeSurface,
      );
      expect(
        tester.widget<Icon>(find.byType(Icon)).color,
        P.prismScheme.onSurface,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('AppThemeColor 8 色调色板、默认值与旧 10 色迁移', () {
    test('8 个系统种子色顺序与一期默认蓝色正确', () {
      expect(AppThemeColor.palette.length, 8);
      expect(AppThemeColor.paletteNames, ['蓝', '紫', '粉', '红', '橙', '黄', '绿', '灰']);
      expect(AppThemeColor.defaultIndex, 0);
      expect(AppThemeColor.palette[0], const Color(0xFF007AFF));
      expect(AppThemeColor.palette[1], const Color(0xFFCB30E0));
      expect(AppThemeColor.palette[2], const Color(0xFFFF2D55));
      expect(AppThemeColor.palette[3], const Color(0xFFFF383C));
      expect(AppThemeColor.palette[4], const Color(0xFFFF8D28));
      expect(AppThemeColor.palette[5], const Color(0xFFFFCC00));
      expect(AppThemeColor.palette[6], const Color(0xFF34C759));
      expect(AppThemeColor.palette[7], const Color(0xFF8E8E93));

      expect(AppThemeColor.index, 0);
      expect(AppThemeColor.primary, const Color(0xFF007AFF));
      expect(AppThemeColor.colorStyle, prism.ColorStyle.vivid);
      expect(AppThemeColor.pureBlack, isFalse);
      expect(AppThemeColor.liquidGlassMode, AppLiquidGlassMode.standard);
      expect(AppThemeColor.liquidGlassEnabled, isTrue);
      expect(
        AppThemeColor.liquidGlassQuality,
        prism.LiquidGlassQuality.standard,
      );
    });

    test('旧 10 色索引一次性准确映射到新 8 色且越界安全兜底', () {
      const expected = [0, 1, 6, 4, 2, 0, 0, 3, 5, 0];
      for (var oldIdx = 0; oldIdx < expected.length; oldIdx++) {
        expect(
          AppThemeColor.mapLegacyIndex(oldIdx),
          expected[oldIdx],
          reason: 'legacy index $oldIdx',
        );
      }
      // 旧默认 4（玫红）→ 新 2（#FF2D55 粉）
      final migrated = AppThemeColor.selectLegacyOrIndex(4, migrated: false);
      expect(migrated, 2);
      expect(AppThemeColor.primary, const Color(0xFFFF2D55));

      // 已迁移且越界 → 回落一期默认蓝色。
      expect(AppThemeColor.selectLegacyOrIndex(9, migrated: true), 0);
      expect(AppThemeColor.selectLegacyOrIndex(-1, migrated: true), 0);
    });

    test('AppSession loadPrefs 持久化与旧 theme_index 迁移', () async {
      SharedPreferences.setMockInitialValues({
        'theme_index': 4, // 旧版玫红
      });
      await AppSession.I.loadPrefs();

      expect(AppThemeColor.index, 2);
      expect(AppThemeColor.primary, const Color(0xFFFF2D55));
      expect(AppSession.I.colorStyle, prism.ColorStyle.vivid);
      expect(AppSession.I.pureBlack, isFalse);
      expect(AppSession.I.liquidGlassMode, AppLiquidGlassMode.standard);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('theme_palette_v2'), isTrue);
      expect(prefs.getInt('theme_index'), 2);

      // 修改外观项并再次 loadPrefs 验证持久化落盘
      await AppSession.I.setThemeIndex(0);
      await AppSession.I.setColorStyle(prism.ColorStyle.tinted);
      await AppSession.I.setPureBlack(true);
      await AppSession.I.setLiquidGlassMode(AppLiquidGlassMode.ultra);

      expect(prefs.getInt('theme_index'), 0);
      expect(prefs.getString('color_style'), 'tinted');
      expect(prefs.getBool('pure_black'), isTrue);
      expect(prefs.getString('liquid_glass_mode'), 'ultra');

      _resetThemeDefaults();
      await AppSession.I.loadPrefs();
      expect(AppThemeColor.index, 0);
      expect(AppThemeColor.colorStyle, prism.ColorStyle.tinted);
      expect(AppThemeColor.pureBlack, isTrue);
      expect(AppThemeColor.liquidGlassMode, AppLiquidGlassMode.ultra);
    });
  });

  group('theme.dart prism_ui 桥接、SurfaceLevel、pureBlack、字阶与圆角', () {
    test('P.prismScheme 与 Flutter P.scheme 1:1 桥接且 SurfaceLevel 对齐规范', () {
      // 浅色
      AppThemeColor.nightMode = false;
      expect(P.scheme.primary, P.prismScheme.primary);
      expect(P.bg, P.prismScheme.surfaceContainer);
      expect(P.surface, P.prismScheme.surfaceBright);
      expect(P.surfaceHigh, P.prismScheme.surfaceContainer);
      expect(P.surfaceHighest, P.prismScheme.surfaceContainerHighest);
      expect(P.destructive, const Color(0xFFFF383C));
      expect(P.modalScrim.a, closeTo(0.2, 0.02));
      expect(P.cardShadowsE1.length, 3);
      expect(P.cardShadowsE2.length, 3);
      expect(buildPrismTheme(dark: false).elevatedColorScheme, isNull);

      // 深色
      AppThemeColor.nightMode = true;
      expect(P.scheme.brightness, Brightness.dark);
      expect(P.bg, P.prismScheme.surface);
      expect(P.surface, P.prismScheme.surfaceContainer);
      expect(P.surfaceHigh, P.prismScheme.surfaceContainerHigh);
      expect(P.surfaceHighest, P.prismScheme.surfaceContainerHighest);
      expect(P.destructive, const Color(0xFFFF4245));
      expect(P.modalScrim.a, closeTo(0.48, 0.02));
      expect(P.cardShadowsE1.length, 2);
      expect(P.cardShadowsE2.length, 2);
      expect(buildPrismTheme(dark: true).elevatedColorScheme, isNotNull);
    });

    test('pureBlack 仅作用于深色且保留表面层级差', () {
      AppThemeColor.nightMode = true;
      AppThemeColor.setPureBlack(true);
      expect(P.prismScheme.surface, Colors.black);
      expect(P.prismScheme.surfaceDim, Colors.black);
      expect(P.prismScheme.surfaceContainerLowest, Colors.black);
      expect(P.surface, isNot(Colors.black));
      expect(P.surfaceHigh, isNot(P.surface));

      // 浅色下 pureBlack 不破坏浅色背景
      AppThemeColor.nightMode = false;
      expect(P.prismScheme.surface, isNot(Colors.black));
    });

    test('4 种 ColorStyle 生成区分度正常的配色方案', () {
      AppThemeColor.select(2); // #FF2D55
      AppThemeColor.setColorStyle(prism.ColorStyle.vivid);
      final vividPrimary = P.primary;
      final vividBg = P.bg;

      AppThemeColor.setColorStyle(prism.ColorStyle.tinted);
      final tintedBg = P.bg;

      AppThemeColor.setColorStyle(prism.ColorStyle.monochrome);
      final monoPrimary = P.primary;

      expect(vividPrimary, isNot(monoPrimary));
      expect(vividBg, isNot(tintedBg));
    });

    test('iOS Dynamic Type 字阶与超椭圆圆角令牌符合规范', () {
      expect(T2.display.fontSize, 40);
      expect(T2.display.fontWeight, FontWeight.w700);
      expect(T2.largeTitle.fontSize, 34);
      expect(T2.title1.fontSize, 28);
      expect(T2.pageTitle.fontSize, 24);
      expect(T2.title2.fontSize, 22);
      expect(T2.title3.fontSize, 20);
      expect(T2.headline.fontSize, 17);
      expect(T2.headline.fontWeight, FontWeight.w600);
      expect(T2.body.fontSize, 17);
      expect(T2.callout.fontSize, 16);
      expect(T2.subheadline.fontSize, 15);
      expect(T2.footnote.fontSize, 13);
      expect(T2.caption1.fontSize, 12);
      expect(T2.caption2.fontSize, 11);

      expect(P.rCard, 26.0);
      expect(P.rCardLg, 34.0);
      expect(P.rBlock, 22.0);
      expect(P.rTile, 16.0);
      expect(P.rField, 16.0);
      expect(P.rSheet, 28.0);
      expect(P.rChip, 12.0);
      expect(P.rCta, 1000.0);
      expect(P.squircle(P.rCard), isA<RoundedSuperellipseBorder>());
    });
  });

  group('widgets.dart 液态玻璃原语、NavigationDock、AppSwitch 与优雅降级', () {
    for (final mode in AppLiquidGlassMode.values) {
      testWidgets('全套原语在 ${mode.name} 模式下稳定渲染且交互正常', (tester) async {
        var tab = 0;
        var switched = false;
        var glassButtonTapped = false;
        double? bottomSpace;

        await tester.pumpWidget(
          _wrapPrismMaterialApp(
            dark: mode == AppLiquidGlassMode.ultra,
            glassMode: mode,
            home: StatefulBuilder(
              builder: (context, setState) {
                bottomSpace = CapsuleTabBar.floatingBottomSpace(context);
                return Scaffold(
                  body: ListView(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomSpace!),
                    children: [
                      const SectionHeader(title: '外观设置', trailing: '查看全部'),
                      const SizedBox(height: 12),
                      AppGroupedSection(
                        title: '显示与玻璃',
                        footer: '仅用于 Chrome 层',
                        children: [
                          ListTile(
                            title: const Text('液态玻璃'),
                            trailing: AppSwitch(
                              value: switched,
                              onChanged: (v) => setState(() => switched = v),
                            ),
                          ),
                          const ListTile(title: Text('纯黑模式')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          AppGlassButton(
                            icon: Icons.search,
                            label: '搜索',
                            onTap: () {
                              glassButtonTapped = true;
                              showToast(
                                context,
                                '已触发玻璃通知',
                                level: AppToastLevel.success,
                              );
                            },
                          ),
                          const SizedBox(width: 12),
                          const AppGlassPill(child: Text('在线 2 人')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const AppGlassDialogSurface(
                        child: Text('弹窗玻璃表面'),
                      ),
                      const SizedBox(height: 12),
                      AppSquircleCard(
                        elevated: true,
                        padding: const EdgeInsets.all(16),
                        child: PillButton(
                          label: '开始一起看',
                          onTap: () {},
                        ),
                      ),
                    ],
                  ),
                  bottomNavigationBar: CapsuleTabBar(
                    index: tab,
                    showProfileDot: true,
                    onChanged: (i) => setState(() => tab = i),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(bottomSpace, greaterThan(70));
        expect(find.byType(prism.NavigationDock), findsOneWidget);
        expect(find.byType(prism.Switch), findsOneWidget);
        expect(find.text('一起看'), findsWidgets);
        expect(find.text('片库'), findsWidgets);
        expect(find.text('片源'), findsWidgets);
        expect(find.text('我的'), findsWidgets);

        // 点击 AppSwitch
        await tester.tap(find.byType(AppSwitch));
        await tester.pumpAndSettle();
        expect(switched, isTrue);

        // 点击 AppGlassButton 并弹出 BannerHost 通知
        await tester.tap(find.byType(AppGlassButton));
        await tester.pump(const Duration(milliseconds: 250));
        expect(glassButtonTapped, isTrue);
        expect(find.text('已触发玻璃通知'), findsOneWidget);

        // 点击 NavigationDock 切换到「片库」
        await tester.tap(find.text('片库').first);
        await tester.pumpAndSettle();
        expect(tab, 1);

        // 等通知横幅自动消失（清空定时器避免 WidgetTest pending timer）
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      });
    }
  });
}

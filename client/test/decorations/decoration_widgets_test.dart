import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/decorations/decoration_controller.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_widgets.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

import 'decoration_fixtures.dart';

Widget _app(
  Widget child, {
  DecorationController? controller,
  ThemePackController? theme,
  Brightness brightness = Brightness.light,
}) {
  Widget body = Scaffold(body: Center(child: child));
  if (controller != null) {
    body = DecorationScope(controller: controller, child: body);
  }
  if (theme != null) {
    body = ThemePackScope(controller: theme, child: body);
  }
  return MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: body,
  );
}

class _ThemeWithFrame extends ThemePackController {
  _ThemeWithFrame(this.frame) : super(store: ThemePackStore());
  final File frame;
  @override
  ResolvedThemePack resolve(Brightness brightness) =>
      ResolvedThemePack(assets: {ThemeAssetSlot.avatarFrame: frame});
}

void main() {
  late Directory temp;
  late FakeDecorationStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('decoration-widgets-');
    store = FakeDecorationStore(temp, items: const []);
  });
  tearDown(() => temp.delete(recursive: true));

  const avatar = CircleAvatar(radius: 20, child: Icon(Icons.person));

  testWidgets('头像框：已佩戴且无缓存时用矢量兜底，尺寸不变且不裁切', (t) async {
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await t.runAsync(c.initialize);
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(
          radius: 20,
          frameIdOverride: 'frame:starlight_ring',
          child: avatar,
        ),
        controller: c,
      ),
    );
    final box = t.getSize(find.byType(DecoratedAvatarFrame));
    expect(box, const Size(40, 40));
    final paints = t.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(DecoratedAvatarFrame),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      paints.any(
        (p) => p.painter.runtimeType.toString() == '_FrameVectorPainter',
      ),
      isTrue,
    );
    final stack = t.widget<Stack>(
      find
          .descendant(
            of: find.byType(DecoratedAvatarFrame),
            matching: find.byType(Stack),
          )
          .first,
    );
    expect(stack.clipBehavior, Clip.none);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('头像框：缓存 PNG 后无感切换为图片，缓存下载完成自动刷新', (t) async {
    final item = DecorationItem.fromJson(
      indexRow(id: 'frame:png_frame', asset: 'https://example.org/f.png'),
    );
    store.items = [item];
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await t.runAsync(() async {
      await c.initialize();
      await c.refresh();
    });
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(
          radius: 24,
          frameIdOverride: 'frame:png_frame',
          child: avatar,
        ),
        controller: c,
      ),
    );
    expect(find.byType(Image), findsNothing);
    await t.pump(const Duration(milliseconds: 10));
    await t.pump();
    final image = t.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    expect(image.fit, BoxFit.contain);
    expect(store.downloadCount, 1);
  });

  testWidgets('头像框：未佩戴时回退主题 avatar_frame；关闭回退则只显示头像', (t) async {
    final file = File('${temp.path}/theme_frame.png')
      ..writeAsBytesSync(tinyPng);
    final theme = _ThemeWithFrame(file);
    addTearDown(theme.dispose);
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await t.runAsync(c.initialize);
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(radius: 20, child: avatar),
        controller: c,
        theme: theme,
      ),
    );
    expect(find.byType(ThemePackAvatarFrame), findsOneWidget);
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(
          radius: 20,
          fallbackToTheme: false,
          child: avatar,
        ),
        controller: c,
        theme: theme,
      ),
    );
    expect(find.byType(ThemePackAvatarFrame), findsNothing);
    expect(find.byType(CircleAvatar), findsOneWidget);
  });

  testWidgets('头像框：同房好友不会误用自己佩戴的装扮；离线显示灰态', (t) async {
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await t.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        'decorations.equipped.v1': '{"avatarFrame":"frame:golden_film"}',
      });
      await c.initialize();
    });
    expect(c.equipped.avatarFrame, 'frame:golden_film');
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(
          radius: 20,
          useOwnEquipped: false,
          fallbackToTheme: false,
          offline: true,
          child: avatar,
        ),
        controller: c,
      ),
    );
    expect(
      t
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byType(DecoratedAvatarFrame),
              matching: find.byType(CustomPaint),
            ),
          )
          .where(
            (p) => p.painter.runtimeType.toString() == '_FrameVectorPainter',
          ),
      isEmpty,
      reason: '好友未佩戴时不显示本人的鎏金胶片',
    );
    expect(find.byType(ColorFiltered), findsOneWidget);
    expect(t.widget<Opacity>(find.byType(Opacity).first).opacity, lessThan(1));
  });

  testWidgets('头像框：无作用域时仍可按内置兜底表渲染', (t) async {
    await t.pumpWidget(
      _app(
        const DecoratedAvatarFrame(
          radius: 16,
          frameIdOverride: 'frame:aurora_prism',
          child: avatar,
        ),
      ),
    );
    expect(t.getSize(find.byType(DecoratedAvatarFrame)), const Size(32, 32));
    expect(t.takeException(), isNull);
  });

  testWidgets('聊天气泡：未佩戴保持默认样式，佩戴后浅深色文字色与渐变正确', (t) async {
    const plain = BoxDecoration(color: Color(0xFFEEEEEE));
    await t.pumpWidget(
      _app(
        const DecoratedChatBubble(
          defaultDecoration: plain,
          defaultTextColor: Color(0xFF123456),
          child: Text('你好', key: Key('msg')),
        ),
      ),
    );
    var box = t.widget<DecoratedBox>(find.byType(DecoratedBox).first);
    expect(box.decoration, plain);
    expect(
      DefaultTextStyle.of(t.element(find.byKey(const Key('msg')))).style.color,
      const Color(0xFF123456),
    );

    for (final brightness in Brightness.values) {
      await t.pumpWidget(
        _app(
          const DecoratedChatBubble(
            bubbleId: 'bubble:sakura_whisper',
            child: Text('你好', key: Key('msg')),
          ),
          brightness: brightness,
        ),
      );
      await t.pumpAndSettle();
      box = t.widget<DecoratedBox>(find.byType(DecoratedBox).first);
      final decoration = box.decoration as BoxDecoration;
      final gradient = decoration.gradient as LinearGradient;
      final expected = kBuiltInStarterDecorations
          .firstWhere((i) => i.id == 'bubble:sakura_whisper')
          .style
          .resolve(brightness);
      expect(gradient.colors, expected.gradient);
      expect(
        DefaultTextStyle.of(t.element(find.byKey(const Key('msg'))))
            .style
            .color,
        expected.textColor,
      );
      expect(decoration.border, isNotNull);
      expect(decoration.boxShadow, isNotEmpty);
    }
  });

  testWidgets('聊天气泡：自己与对方的小尾角方向相反；分类不符的 ID 被忽略', (t) async {
    BorderRadius radius(WidgetTester t) =>
        ((t.widget<DecoratedBox>(find.byType(DecoratedBox).first)).decoration
                    as BoxDecoration)
                .borderRadius!
            as BorderRadius;
    await t.pumpWidget(
      _app(
        const DecoratedChatBubble(
          bubbleId: 'bubble:cloud_soft',
          child: Text('a'),
        ),
      ),
    );
    expect(radius(t).bottomRight.x, lessThan(radius(t).bottomLeft.x));
    await t.pumpWidget(
      _app(
        const DecoratedChatBubble(
          bubbleId: 'bubble:cloud_soft',
          isMine: false,
          child: Text('a'),
        ),
      ),
    );
    expect(radius(t).bottomLeft.x, lessThan(radius(t).bottomRight.x));
    await t.pumpWidget(
      _app(
        const DecoratedChatBubble(
          bubbleId: 'frame:starlight_ring',
          child: Text('a'),
        ),
      ),
    );
    expect(
      find.byType(DecoratedBox),
      findsNothing,
      reason: '头像框 ID 不能当气泡用，且无默认装饰',
    );
  });

  testWidgets('个人卡面：108dp 高，渐变与矢量兜底，无 ID 时返回 fallback', (t) async {
    await t.pumpWidget(
      _app(
        const DecoratedProfileCardCanvas(
          cardId: 'card:midnight_cinema',
          child: Text('昵称'),
        ),
      ),
    );
    expect(t.getSize(find.byType(DecoratedProfileCardCanvas)).height, 108);
    expect(find.text('昵称'), findsOneWidget);
    expect(find.byType(ClipRRect), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(
      t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .any((p) => p.painter.runtimeType.toString() == '_CardMotifPainter'),
      isTrue,
    );

    await t.pumpWidget(
      _app(const DecoratedProfileCardCanvas(fallback: Text('主题封面'))),
    );
    expect(find.text('主题封面'), findsOneWidget);
    expect(find.byType(ClipRRect), findsNothing);
    await t.pumpWidget(
      _app(const DecoratedProfileCardCanvas(cardId: 'card:none_such')),
    );
    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('个人卡面：缓存封面后叠加 PNG 并保留渐变底', (t) async {
    final item = DecorationItem.fromJson(
      indexRow(
        id: 'card:png_card',
        category: 'profileCard',
        asset: 'https://example.org/c.png',
      ),
    );
    store.items = [item];
    final c = DecorationController(store: store);
    addTearDown(c.dispose);
    await t.runAsync(() async {
      await c.initialize();
      await c.refresh();
    });
    await t.pumpWidget(
      _app(
        const DecoratedProfileCardCanvas(cardId: 'card:png_card'),
        controller: c,
      ),
    );
    await t.pump(const Duration(milliseconds: 10));
    await t.pump();
    final image = t.widget<Image>(find.byType(Image));
    expect(image.fit, BoxFit.cover);
    expect(find.byType(DecoratedBox), findsWidgets);
  });

  testWidgets('DecorationPreview 三类装扮均可渲染，不使用环形进度条', (t) async {
    for (final item in kBuiltInStarterDecorations) {
      await t.pumpWidget(
        _app(
          SizedBox(
            width: 280,
            height: 160,
            child: DecorationPreview(item: item),
          ),
        ),
      );
      expect(t.takeException(), isNull, reason: item.id);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }
  });
}

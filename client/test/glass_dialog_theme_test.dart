import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/info/info_page.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/library_work_info.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_dialog.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

class _Owner extends AuthService {
  _Owner() : super.forTest(const MethodChannel('test/rename')) {
    signedIn.value = true;
    room.value = Room.parse({
      'id': 'TEST',
      'ownerUsername': 'owner',
      'generation': 2,
    });
  }
  @override
  String username = 'owner';
  @override
  String accountScope = 'owner';
  final calls = <(String, String, Map)>[];

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    calls.add((r.id, event, fields));
    return {'success': true};
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Widget home(_Owner auth) => Scaffold(
    body: RoomHomePage(
      watchAuth: auth,
      room: auth.room.value,
      isAuthenticated: true,
      onJoinRoom: () {},
      onLogin: () {},
      onCardTap: () {},
    ),
  );

  for (final brightness in Brightness.values) {
    Widget app(Widget child) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: child,
    );
    void check(WidgetTester t, String label) {
      final glass = find.ancestor(
        of: find.text(label),
        matching: find.byType(GlassSurface),
      );
      expect(t.widget<GlassSurface>(glass).radius, 24);
      final foreground = DefaultTextStyle.of(t.element(find.text(label)))
          .style
          .color!;
      final layers = t
          .widgetList<DecoratedBox>(
            find.descendant(of: glass, matching: find.byType(DecoratedBox)),
          )
          .take(2);
      final tint = layers.fold(
        Colors.transparent,
        (color, layer) =>
            Color.alphaBlend((layer.decoration as BoxDecoration).color!, color),
      );
      expect(tint.a, lessThan(1));
      expect(tint.computeLuminance() > .5, brightness == Brightness.light);
      // Check the opposite backdrop too, even without a dimming scrim.
      final background = Color.alphaBlend(
        tint,
        brightness == Brightness.light ? Colors.black : Colors.white,
      );
      final luminances = [
        Color.alphaBlend(foreground, background).computeLuminance(),
        background.computeLuminance(),
      ]..sort();
      expect(
        (luminances.last + .05) / (luminances.first + .05),
        greaterThanOrEqualTo(4.5),
      );
    }

    testWidgets('$brightness 房主菜单悬浮、改名校验并只提交去空白后的名称', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      final auth = _Owner();
      await t.pumpWidget(app(home(auth)));
      await tap(t, find.text('房间 TEST').first);
      check(t, '修改房间名称');
      final bounds = t.getRect(find.byType(GlassSurface));
      expect(bounds.left, 12);
      expect(bounds.right, 348);
      expect(bounds.bottom, 728);
      await tap(t, find.text('修改房间名称'));
      check(t, '修改房间名称');
      expect(t.widget<TextField>(find.byType(TextField)).maxLength, 40);
      await t.enterText(find.byType(TextField), '   ');
      await tap(t, find.text('保存'));
      expect(find.text('请输入 1–40 字的房间名称'), findsOneWidget);
      expect(auth.calls, isEmpty);
      await t.enterText(find.byType(TextField), '  夜航  ');
      await tap(t, find.text('保存'));
      expect(auth.calls.single.$1, 'TEST');
      expect(auth.calls.single.$2, 'room-rename');
      expect(auth.calls.single.$3, {'name': '夜航'});
      expect(find.text('房间名称已更新'), findsOneWidget);
    });

    testWidgets('$brightness 详情菜单刷新与搜索输入共用玻璃表面', (t) async {
      final requests = <bool>[];
      var corrected = false;
      await t.pumpWidget(
        app(
          InfoPage(
            item: LibraryEntry([
              {'work': 'w', 'workTitle': '旅程'},
            ], const {}),
            room: Room.parse({'id': 'TEST'})!,
            playback: (_, _) => const SizedBox(),
            lookup: (force) async {
              requests.add(force);
              return {};
            },
            correct: () => corrected = true,
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('资料操作'));
      expect(find.byType(GlassPopup), findsOneWidget);
      check(t, '刷新本机资料');
      check(t, '纠正本机匹配');
      await tap(t, find.text('刷新本机资料'));
      expect(requests, [false, true]);
      expect(corrected, isFalse);
      await t.pumpWidget(app(const Scaffold(body: Text('入口'))));
      final query = showWorkMatchSearch(t.element(find.text('入口')));
      await t.pumpAndSettle();
      check(t, '纠正本机匹配');
      await t.enterText(find.byType(TextField), '  旅程  ');
      await tap(t, find.text('搜索'));
      expect(await query, '旅程');
    });

    testWidgets('$brightness 外部房间表单只显示一层玻璃，可避开键盘', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const Scaffold(body: Text('入口'))));
      showGlassDialog<void>(
        context: t.element(find.text('入口')),
        builder: (_) => const RoomDialog(),
      );
      await t.pumpAndSettle();
      t.view.viewInsets = const FakeViewPadding(bottom: 320);
      await t.pumpAndSettle();
      check(t, '加入房间');
      expect(t.getBottomLeft(find.byType(GlassSurface)).dy, lessThan(420));
      await t.ensureVisible(find.text('取消'));
      await tap(t, find.text('取消'));
      expect(find.byType(GlassSurface), findsNothing);
    });
  }
  testWidgets('非房主和大厅不显示改名入口，切换房间后旧表单不能提交', (t) async {
    final auth = _Owner();
    for (final (id, owner) in [
      ('LOBBY', 'owner'),
      ('TEST', 'other'),
      ('TEST', 'owner'),
    ]) {
      auth.room.value = Room.parse({'id': id, 'ownerUsername': owner});
      await t.pumpWidget(MaterialApp(home: home(auth)));
      await tap(t, find.text('房间 $id').first);
      if (id == 'LOBBY' || owner == 'other') {
        expect(find.text('修改房间名称'), findsNothing);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      } else {
        await tap(t, find.text('修改房间名称'));
        auth.room.value = Room.parse({'id': 'NEW', 'ownerUsername': owner});
        await t.enterText(find.byType(TextField), '新名称');
        await tap(t, find.text('保存'));
        expect(auth.calls, isEmpty);
      }
    }
  });
}

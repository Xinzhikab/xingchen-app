import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/profile_page.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/motion.dart';

class _TabAuth extends AuthService {
  _TabAuth() : super.forTest(const MethodChannel('test/home-tabs')) {
    signedIn.value = true;
    room.value = Room.parse({'id': 'A'});
  }

  @override
  Future<void> restore() async {}
}

final _dock = find.byType(OriginLiquidDock);
final _pages = [
  find.byType(RoomHomePage),
  find.byWidgetPredicate((w) => w is SourceTab && w.library),
  find.byWidgetPredicate((w) => w is SourceTab && !w.library),
  find.byType(ProfilePage),
];

Future<void> _select(WidgetTester t, String title) async {
  await t.tap(find.descendant(of: _dock, matching: find.text(title)));
  await t.pump();
}

double _opacity(WidgetTester t, Finder page) => t
    .widget<FadeTransition>(
      find.ancestor(of: page, matching: find.byType(FadeTransition)).first,
    )
    .opacity
    .value;

void _onlyPage(WidgetTester t, int selected) {
  expect(t.widget<OriginLiquidDock>(_dock).selected, selected);
  for (final (i, page) in _pages.indexed) {
    expect(page, i == selected ? findsOneWidget : findsNothing);
  }
  expect(t.getTopLeft(_pages[selected]).dx, 0);
}

void main() {
  late _TabAuth auth;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _TabAuth();
  });

  Future<void> mount(WidgetTester t, {bool reduce = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: child!,
        ),
        home: MainPage(auth: auth),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('四个主页面按索引双向淡入滑移，200ms 后移除退场页', (t) async {
    await mount(t);
    var from = 0;
    for (final (to, title) in const [
      (1, '片库'),
      (2, '片源'),
      (3, '我的'),
      (0, '房间'),
    ]) {
      final width = t.getSize(_pages[from]).width;
      final direction = (to - from).sign;
      await _select(t, title);
      final incoming = _pages[to];
      final outgoing = _pages[from];
      expect(_opacity(t, incoming), 0);
      expect(t.getTopLeft(incoming).dx, closeTo(direction * .035 * width, .01));
      await t.pump(const Duration(milliseconds: 100));
      final enter = XingchenMotion.fluidCurve.transform(.5);
      final exit = XingchenMotion.exitCurve.transform(.5);
      expect(_opacity(t, incoming), 1);
      expect(_opacity(t, outgoing), closeTo(exit, .001));
      expect(
        t.getTopLeft(incoming).dx,
        closeTo(direction * .035 * width * (1 - enter), .01),
      );
      expect(
        t.getTopLeft(outgoing).dx,
        closeTo(-direction * .02 * width * (1 - exit), .01),
      );
      await t.pump(const Duration(milliseconds: 100));
      expect(t.getTopLeft(incoming).dx, 0);
      expect(_opacity(t, incoming), 1);
      await t.pumpAndSettle();
      _onlyPage(t, to);
      from = to;
    }
  });

  testWidgets('片库片源输入法不缩高主体或顶起底栏，首页不叠加卡片淡入', (t) async {
    await mount(t);
    expect(find.byType(StaggeredEntrance), findsNothing);
    for (final title in ['片库', '片源']) {
      await _select(t, title);
      await t.pumpAndSettle();
      final scaffold = find
          .descendant(
            of: find.byType(MainPage),
            matching: find.byType(Scaffold),
          )
          .first;
      expect(t.widget<Scaffold>(scaffold).resizeToAvoidBottomInset, isFalse);
      final dock = t.getRect(_dock);
      final body = t.getRect(find.byType(SourceTab));
      t.view.viewInsets = const FakeViewPadding(bottom: 320);
      await t.pump();
      expect(t.getRect(_dock), dock);
      expect(t.getRect(find.byType(SourceTab)), body);
      t.view.resetViewInsets();
      await t.pump();
    }
  });

  testWidgets('退场房卡不可点，连点换向时页面位移连续', (t) async {
    await mount(t);
    final card = find.text('已加入房间');
    expect(card.hitTestable(), findsOneWidget);
    await _select(t, '片源');
    expect(
      find.ancestor(
        of: card,
        matching: find.byWidgetPredicate(
          (w) => w is IgnorePointer && w.ignoring,
        ),
      ),
      findsOneWidget,
    );
    await t.tapAt(t.getCenter(card));
    await t.pump(const Duration(milliseconds: 55));
    expect(find.byType(RoomPlayerPage), findsNothing);
    final sourceX = t.getTopLeft(_pages[2]).dx;
    final homeX = t.getTopLeft(_pages[0]).dx;
    await _select(t, '片库');
    expect(t.getTopLeft(_pages[2]).dx, closeTo(sourceX, .01));
    expect(t.getTopLeft(_pages[0]).dx, closeTo(homeX, .01));
    expect(t.getTopLeft(_pages[1]).dx, isNegative);
    await t.pumpAndSettle();
    _onlyPage(t, 1);
  });

  testWidgets('关闭系统动画后首帧直接显示目标页', (t) async {
    await mount(t, reduce: true);
    await _select(t, '片源');
    _onlyPage(t, 2);
    await _select(t, '房间');
    _onlyPage(t, 0);
  });

  testWidgets('重复选择和房间数据变化不重播动画，登录态变化触发切换', (t) async {
    await mount(t);
    await _select(t, '片库');
    await t.pumpAndSettle();
    final state = t.state(_pages[1]);
    await _select(t, '片库');
    _onlyPage(t, 1);
    auth.room.value = Room.parse({'id': 'A', 'name': '新房名'});
    await t.pump();
    _onlyPage(t, 1);
    expect(t.state(_pages[1]), same(state));
    expect(_opacity(t, _pages[1]), 1);
    await _select(t, '房间');
    await t.pumpAndSettle();
    auth.signedIn.value = false;
    await t.pump();
    expect(_pages[0], findsNWidgets(2));
    await t.pumpAndSettle();
    _onlyPage(t, 0);
    expect(t.widget<RoomHomePage>(_pages[0]).isAuthenticated, isFalse);
  });

  testWidgets('切换中进入播放页立即卸载所有主页面，返回时房间页直接可见', (t) async {
    await mount(t);
    await _select(t, '片库');
    await t.pump(const Duration(milliseconds: 80));
    t.widget<SourceTab>(_pages[1]).openPlayer!();
    await t.pump();
    final player = find.byType(RoomPlayerPage, skipOffstage: false);
    expect(player, findsOneWidget);
    expect(
      find.ancestor(of: player, matching: find.byType(AnimatedSwitcher)),
      findsNothing,
    );
    expect(_dock, findsNothing);
    for (final page in _pages) {
      expect(page, findsNothing);
    }
    t.widget<RoomPlayerPage>(player).onBack();
    await t.pump();
    expect(player, findsNothing);
    _onlyPage(t, 0);
    expect(_opacity(t, _pages[0]), 1);
    await t.pumpAndSettle();
  });
}

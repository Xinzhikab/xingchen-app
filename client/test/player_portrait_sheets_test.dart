import 'dart:async';
import 'dart:math' as math;

import 'package:dlna_dart/dlna.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/scroll_field.dart';
import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/pages/player/danmaku_destination_sheet.dart';
import 'package:xingchen/kazumi/pages/player/super_resolution_dialog.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/services/player/remote.dart';
import 'package:xingchen/kazumi/services/player/timed_shutdown_service.dart';

class _Manager extends Fake implements DLNAManager {
  final devices = DeviceManager();
  int starts = 0, stops = 0;
  bool failStart = false;
  bool? listeningAtStop;
  @override
  Future<DeviceManager> start({dynamic reusePort = false}) async {
    starts++;
    if (failStart) throw StateError('fixture');
    return devices;
  }

  @override
  void stop() {
    stops++;
    listeningAtStop = devices.devices.hasListener;
    devices.dispose();
  }
}

Future<BuildContext> _host(WidgetTester t, Brightness brightness) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 720);
  t.view.padding = const FakeViewPadding(top: 24);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: rootNavigatorKey,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff356ae6),
          brightness: brightness,
        ),
      ),
      home: const Scaffold(body: Text('播放器')),
    ),
  );
  return t.element(find.text('播放器'));
}

void _expectSheet(WidgetTester t, String title, Brightness brightness) {
  final header = find.byType(MaterialBottomSheetHeader);
  expect(header, findsOneWidget);
  expect(t.widget<MaterialBottomSheetHeader>(header).title, title);
  expect(find.byTooltip('关闭'), findsOneWidget);
  expect(find.byType(AlertDialog), findsNothing);
  final context = t.element(header);
  expect(ModalRoute.of(context)!.settings, KazumiDialog.routeSettings);
  final colors = Theme.of(context).colorScheme;
  expect(colors.brightness, brightness);
  final sheet = find.byType(BottomSheet);
  final rect = t.getRect(sheet);
  expect(rect.height, lessThanOrEqualTo(720 * .75));
  expect(rect.top, greaterThanOrEqualTo(24 + 360 * 9 / 16));
  expect(rect.bottom, closeTo(720, .01));
  final surface = find.descendant(
    of: sheet,
    matching: find.byWidgetPredicate(
      (w) =>
          w is Material &&
          w.color == colors.surface &&
          w.shape ==
              const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
    ),
  );
  expect(surface, findsOneWidget);
  final bar = find.descendant(
    of: surface,
    matching: find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.constraints == BoxConstraints.tight(const Size(32, 4)),
    ),
  );
  expect(t.getCenter(bar).dx, closeTo(rect.center.dx, .01));
  final titleStyle = t.widget<Text>(find.text(title)).style!;
  expect(titleStyle.fontWeight, FontWeight.w700);
  void contrast(Color foreground, Color background) {
    final a = foreground.computeLuminance(), b = background.computeLuminance();
    expect(
      (math.max(a, b) + .05) / (math.min(a, b) + .05),
      greaterThanOrEqualTo(4.5),
    );
  }

  contrast(titleStyle.color!, colors.surface);
  final description = t.widget<MaterialBottomSheetHeader>(header).description;
  if (description != null) {
    contrast(
      t.widget<Text>(find.text(description)).style!.color!,
      colors.surface,
    );
  }
  contrast(colors.onSurfaceVariant, colors.surfaceContainerHighest);
  contrast(colors.onPrimary, colors.primary);
  expect(t.takeException(), isNull);
}

void main() {
  tearDown(() => TimedShutdownService().cancel());
  testWidgets('设备搜索启动失败时也释放资源', (t) async {
    final host = await _host(t, Brightness.light);
    final manager = _Manager()..failStart = true;
    final remote = RemotePlay(createManager: () => manager);
    await expectLater(
      remote.castVideo('fixture', title: '测试', context: host),
      throwsStateError,
    );
    expect(manager.stops, 1);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('横屏自定义定时与到期提醒均使用侧栏，点击外部可退出', (t) async {
    final host = await _host(t, Brightness.light);
    t.view.physicalSize = const Size(640, 320);
    await t.pumpAndSettle();
    unawaited(
      TimedShutdownService.showCustomTimerDialog(
        context: host,
        useSidePanel: true,
      ),
    );
    await t.pumpAndSettle();
    final panel = find.byType(VideoSidePanelSurface);
    expect(t.getTopRight(panel).dx, 640);
    expect(find.byType(ScrollField), findsNWidgets(2));
    await t.tapAt(const Offset(24, 120));
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    TimedShutdownService().start(1);
    await t.pump(const Duration(minutes: 1));
    await t.pumpAndSettle();
    expect(panel, findsOneWidget);
    expect(find.text('定时时间已到，视频已暂停'), findsOneWidget);
    await t.tap(find.byTooltip('关闭'));
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('发送目标防重复，旋转后可重新打开侧栏并返回选择 $brightness', (t) async {
      final host = await _host(t, brightness);
      final result = showDanmakuDestinationSheet(host);
      await showDanmakuDestinationSheet(host);
      await t.pumpAndSettle();
      _expectSheet(t, '发送目标', brightness);
      t.view.physicalSize = const Size(720, 360);
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await result, isNull);
      final next = showDanmakuDestinationSheet(host);
      await t.pumpAndSettle();
      expect(find.byType(VideoSidePanelSurface), findsOneWidget);
      await t.tap(find.text('聊天室'));
      await t.pumpAndSettle();
      expect(find.byType(VideoSidePanelSurface), findsNothing);
      expect(await next, DanmakuDestination.chatRoom);
    });

    testWidgets('超分辨率应用和兼容性关闭，横屏保留紧凑弹窗 $brightness', (t) async {
      final host = await _host(t, brightness);
      Future<SuperResolutionSelection?> pick() => showSuperResolutionPicker(
        host,
        mode: SuperResolutionMode.off,
        shader: SuperResolutionShader.fragment,
      );
      final selection = pick();
      await t.pumpAndSettle();
      _expectSheet(t, '超分辨率', brightness);
      await t.tap(find.text('质量档'));
      await t.pumpAndSettle();
      if (SuperResolutionShader.selectable) await t.tap(find.text('计算着色器'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('应用'));
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await selection, (
        SuperResolutionMode.quality,
        SuperResolutionShader.selectable
            ? SuperResolutionShader.compute
            : SuperResolutionShader.fragment,
      ));
      unawaited(showSuperResolutionCompatibility(host));
      await t.pumpAndSettle();
      _expectSheet(t, '兼容性提示', brightness);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(800, 360);
      await t.pumpAndSettle();
      final cancelled = pick();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(await cancelled, isNull);
      unawaited(showSuperResolutionCompatibility(host));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('确定'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('自定义滚轮、到期重复、关闭与再次触发 $brightness', (t) async {
      final host = await _host(t, brightness);
      final timer = TimedShutdownService();
      var pauses = 0;
      unawaited(
        TimedShutdownService.showCustomTimerDialog(
          context: host,
          onExpired: () => pauses++,
        ),
      );
      await t.pumpAndSettle();
      _expectSheet(t, '自定义定时关闭', brightness);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '开始'))
            .onPressed,
        isNull,
      );
      final minutes = find.byType(ScrollField).last;
      await t.tapAt(t.getCenter(minutes) + const Offset(0, 50));
      await t.pumpAndSettle();
      await t.tap(find.text('开始'));
      await t.pumpAndSettle();
      expect(timer.setMinutes, 1);
      for (final label in ['重复', '关闭']) {
        await t.pump(const Duration(minutes: 1));
        await t.pumpAndSettle();
        _expectSheet(t, '定时关闭', brightness);
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(timer.isActive, label == '重复');
      }
      expect(pauses, 2);
      timer.start(1);
      await t.pump(const Duration(minutes: 1));
      await t.pumpAndSettle();
      unawaited(showDanmakuDestinationSheet(host));
      await t.pumpAndSettle();
      timer.cancel();
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('发送目标'), findsOneWidget);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('投屏关闭前取消订阅，重复点击不重复启动 $brightness', (t) async {
      await _host(t, brightness);
      final manager = _Manager();
      addTearDown(() {
        if (manager.stops == 0) manager.stop();
      });
      final remote = RemotePlay(createManager: () => manager);
      final cast = remote.castVideo('fixture', title: '测试');
      unawaited(remote.castVideo('fixture', title: '测试'));
      await t.pumpAndSettle();
      _expectSheet(t, '远程投屏', brightness);
      expect(manager.starts, 1);
      await t.tap(find.text('搜索'));
      await t.pumpAndSettle();
      expect(manager.devices.devices.hasListener, isTrue);
      if (brightness == Brightness.dark) {
        await t.binding.handlePopRoute();
      } else {
        await t.tap(find.byTooltip('关闭'));
      }
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(manager.stops, 1);
      await cast;
      expect(manager.listeningAtStop, isFalse);
    });
  }
}

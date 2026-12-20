// Opt in from sw_app (cached dependencies only):
// flutter test --no-pub --concurrency=1 --dart-define=UI_REVIEW_CAPTURE=true test/visual/ui_review_capture_test.dart
// Windows only. Reads installed fonts in place; never copies them into the repo.
// Prints UI_REVIEW_OUTPUT=<new system temporary directory>. PNG order follows
// the real dock: 一起看 / 片库 / 片源 / 我的, for ordinary and couple rooms.
// These are synthetic offline widget renders, not device/plugin acceptance.
// Add --dart-define=UI_REVIEW_DARK=true for the synchronized dark palette.
// Add --dart-define=UI_REFERENCE_SIZE=true for 360x752 @2x reference fixtures.
// Add --dart-define=UI_EMPTY_LIBRARY=true for an empty local library while the
// synthetic room keeps playing. Both flags still require UI_REVIEW_CAPTURE.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/banner.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/measure.dart' as prism;
import 'package:prism_ui/theme_cross_fade.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/library_home.dart';
import 'package:sw_app/screens/home.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/screens/profile.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/update_service.dart';
import 'package:sw_app/voice.dart';
import 'package:sw_app/widgets.dart';

const _enabled = bool.fromEnvironment('UI_REVIEW_CAPTURE');
const _dark = bool.fromEnvironment('UI_REVIEW_DARK');
const _referenceSize = bool.fromEnvironment('UI_REFERENCE_SIZE');
const _emptyLibrary = bool.fromEnvironment('UI_EMPTY_LIBRARY');
const _logicalSize = _referenceSize ? Size(360, 752) : Size(412, 915);
const _bottomInset = _referenceSize ? 12.0 : 24.0;
const _captureKey = ValueKey('ui-review-capture');
const _stamp = 1797595200000;

// Fail and remember even if production code catches the HTTP exception.
class _NoNetwork extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Network is forbidden in offline UI capture');
  }
}

Widget _app() => RepaintBoundary(
  key: _captureKey,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    // Replace only the test runner's Ahem text font, preserving app styling.
    theme: _fontTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: prism.Theme(
        data: buildPrismTheme(dark: _dark),
        child: prism.ThemeCrossFade(
          child: Builder(
            builder: (context) => prism.MeasureScope(
              measure: prism.Measure.of(context, 1),
              child: prism.LiquidGlassScope(
                enabled: true,
                child: prism.LiquidGlassHost(
                  enabled: true,
                  child: prism.BannerHost(
                    stacked: false,
                    topInset: 0,
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    home: HomeScreen(onLogout: () {}, onChangeServer: () {}),
  ),
);

ThemeData _fontTheme() {
  final theme = buildTheme();
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Noto Sans CJK SC'),
    primaryTextTheme: theme.primaryTextTheme.apply(
      fontFamily: 'Noto Sans CJK SC',
    ),
    // On Windows the test runner otherwise substitutes an Ahem square for ›.
    textButtonTheme: TextButtonThemeData(
      style: theme.textButtonTheme.style!.copyWith(
        textStyle: WidgetStateProperty.resolveWith(
          (states) => theme.textButtonTheme.style!.textStyle!
              .resolve(states)!
              .copyWith(
                fontFamily: 'Noto Sans CJK SC',
                fontFamilyFallback: const ['Review Symbols'],
              ),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: theme.outlinedButtonTheme.style!.copyWith(
        textStyle: WidgetStateProperty.resolveWith(
          (states) => theme.outlinedButtonTheme.style!.textStyle!
              .resolve(states)!
              .copyWith(
                fontFamily: 'Noto Sans CJK SC',
                fontFamilyFallback: const [],
              ),
        ),
      ),
    ),
  );
}

Future<void> _loadFonts() async {
  final fonts = '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts';
  final regular = File('$fonts/msyh.ttc');
  final bold = File('$fonts/msyhbd.ttc');
  if (!regular.existsSync() || !bold.existsSync()) {
    throw StateError('Installed Microsoft YaHei fonts missing in $fonts');
  }
  for (final family in ['Roboto', 'Segoe UI', 'Noto Sans CJK SC']) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(regular.readAsBytesSync())))
      ..addFont(Future.value(ByteData.sublistView(bold.readAsBytesSync())));
    await loader.load();
  }
  final symbols = File('$fonts/segoeui.ttf');
  await (FontLoader('Review Symbols')
        ..addFont(Future.value(ByteData.sublistView(symbols.readAsBytesSync()))))
      .load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
  final emoji = File('$fonts/seguiemj.ttf');
  if (emoji.existsSync()) {
    await (FontLoader(
          'Segoe UI Emoji',
        )..addFont(Future.value(ByteData.sublistView(emoji.readAsBytesSync()))))
        .load();
  }
}

void main() {
  testWidgets('offline real four-page review captures', (tester) async {
    if (!Platform.isWindows) {
      throw StateError('Capture requires installed Windows Chinese fonts');
    }
    final output = Directory.systemTemp.createTempSync('xingchen-ui-review-');
    // Keep fixtures and generated artifacts within this new temp directory.
    debugPrint('UI_REVIEW_OUTPUT=${output.path}');
    final network = _NoNetwork();
    final oldHttp = HttpOverrides.current;
    HttpOverrides.global = network;
    final oldPlatform = debugDefaultTargetPlatformOverride;
    // Avoid Android voice-service cleanup invoking native methods on bind.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final session = AppSession.I;
      session.nightMode = _dark;
      AppThemeColor.nightMode = _dark;
      // Never initialize the app entry point, saved login, socket or media engine.
      expect(session.socket, isNull);
      expect(session.dio, isNull);
      expect(session.baseUrl, isEmpty);
      expect(session.sessionToken, isNull);
      expect(LibraryStore.I.loaded, isFalse);
      SharedPreferences.setMockInitialValues({'update_auto_check': false});
      final messenger = tester.binding.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const updates = MethodChannel('top.syncwe.sw_app/update');
      const rtc = MethodChannel('FlutterWebRTC.Method');
      var texture = 0;
      final unexpectedRtcCalls = <String>[];
      // Only inert renderer bookkeeping is allowed. No plugin, media, camera,
      // microphone, peer connection or network stack is actually initialized.
      messenger.setMockMethodCallHandler(rtc, (call) async {
        switch (call.method) {
          case 'initialize':
          case 'videoRendererDispose':
            return null;
          case 'createVideoRenderer':
            return {'textureId': ++texture};
          case 'videoRendererSetSrcObject':
            expect((call.arguments as Map)['streamId'], isEmpty);
            return null;
          case 'enableSpeakerphone':
            expect((call.arguments as Map)['enable'], isFalse);
            return null;
          default:
            unexpectedRtcCalls.add(call.method);
            throw StateError('Forbidden WebRTC operation: ${call.method}');
        }
      });
      for (final id in [1, 2]) {
        messenger.setMockMethodCallHandler(
          MethodChannel('FlutterWebRTC/Texture$id'),
          (call) async {
            expect(call.method, anyOf('listen', 'cancel'));
            return null;
          },
        );
      }
      messenger.setMockMethodCallHandler(paths, (call) async {
        expect(call.method, 'getApplicationSupportDirectory');
        return output.path;
      });
      messenger.setMockMethodCallHandler(updates, (call) async {
        expect(call.method, 'getAppVersion');
        return {'versionName': '0.0.0', 'versionCode': 0};
      });
      addTearDown(() async {
        await VoiceService.I.localRenderer.dispose();
        await VoiceService.I.remoteRenderer.dispose();
        messenger.setMockMethodCallHandler(rtc, null);
        for (final id in [1, 2]) {
          messenger.setMockMethodCallHandler(
            MethodChannel('FlutterWebRTC/Texture$id'),
            null,
          );
        }
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(updates, null);
        HttpOverrides.global = oldHttp;
        debugDefaultTargetPlatformOverride = oldPlatform;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        expect(network.attempts, 0, reason: 'No HTTP attempt may be swallowed');
        expect(unexpectedRtcCalls, isEmpty);
      });
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = _logicalSize * 2;
      tester.view.padding = FakeViewPadding(top: 48, bottom: _bottomInset * 2);
      final seriesFixtures = <SeriesMeta>[];
      final episodeFixtures = <EpisodeMeta>[];
      await tester.runAsync(() async {
        await _loadFonts();
        await VoiceService.I.ensureRenderers();
        final series = SeriesMeta(
          id: 'synthetic-tides',
          title: '潮汐来信',
          year: '2026',
          kind: 'movie',
          overview: '离线验收合成片目',
          tags: ['剧情', '治愈'],
        );
        final episode = EpisodeMeta(
          seriesId: series.id,
          quarkPath: '/synthetic/tides.mp4',
          title: '潮汐来信',
          durationSeconds: 6120,
          watchedSeconds: 1260,
          lastWatchedAt: _stamp,
        );
        if (!_emptyLibrary) {
          seriesFixtures.add(series);
          episodeFixtures.add(episode);
          if (_referenceSize) {
            // Keep posterUrl empty: the real library currently uses
            // CachedNetworkImage. Never disguise assets as network responses.
            seriesFixtures.addAll([
              SeriesMeta(
                id: 'synthetic-rail',
                title: '晚风列车',
                year: '2026',
                kind: 'movie',
                overview: '离线验收合成片目',
                tags: ['剧情', '旅行'],
              ),
              SeriesMeta(
                id: 'synthetic-moon',
                title: '月球邮局',
                year: '2026',
                kind: 'movie',
                overview: '离线验收合成片目',
                tags: ['奇幻', '治愈'],
              ),
            ]);
            // Exactly two unfinished entries and three bookmarked films.
            episode.watchedSeconds = 2462;
            episode.durationSeconds = 6480;
            episodeFixtures.addAll([
              EpisodeMeta(
                seriesId: 'synthetic-rail',
                quarkPath: '/synthetic/rail.mp4',
                title: '晚风列车',
                durationSeconds: 5400,
                watchedSeconds: 726,
                lastWatchedAt: _stamp - 60000,
              ),
              EpisodeMeta(
                seriesId: 'synthetic-moon',
                quarkPath: '/synthetic/moon.mp4',
                title: '月球邮局',
                durationSeconds: 6000,
              ),
            ]);
          }
        }
        File('${output.path}/library_meta.json').writeAsStringSync(
          jsonEncode({
            'series': seriesFixtures.map((s) => s.toJson()).toList(),
            'episodes': episodeFixtures.map((e) => e.toJson()).toList(),
          }),
        );
        session.librarySyncEnabled = false;
        await LibraryStore.I.load();
        await UpdateService.I.ensureLoaded();
      });
      final expectedCount = _emptyLibrary
          ? 0
          : _referenceSize
          ? 3
          : 1;
      expect(LibraryStore.I.seriesCount, expectedCount);
      expect(LibraryStore.I.groups(), hasLength(expectedCount));
      expect(LibraryStore.I.bookmarkedGroups(), hasLength(expectedCount));
      expect(
        continueWatchingGroups(LibraryStore.I.groups()),
        hasLength(
          _emptyLibrary
              ? 0
              : _referenceSize
              ? 2
              : 1,
        ),
      );
      expect(
        LibraryStore.I.allSeries.map((s) => s.title).toSet(),
        seriesFixtures.map((s) => s.title).toSet(),
      );
      expect(UpdateService.I.autoCheckEnabled, isFalse);
      session.me = {
        'username': 'demo-viewer',
        'displayName': '小映',
        'signature': '把平凡日子，过成喜欢的电影',
      };
      session.files = [
        {'id': 'synthetic-film', 'title': '潮汐来信', 'originalName': '潮汐来信.mp4'},
      ];
      session.playback = {
        'fileId': 'synthetic-film',
        'paused': false,
        'isPlaying': true,
        'roomId': 'SYNTH_REVIEW',
        'currentTime': _referenceSize ? 2462.0 : 1260.0,
        'duration': _referenceSize ? 6480.0 : 6120.0,
      };
      session.history = [
        for (final episode in episodeFixtures)
          if (episode.lastWatchedAt > 0)
            {
              'fileId': 'remote:${episode.quarkPath}',
              'title': episode.title,
              'progress': episode.watchedSeconds.toDouble(),
              'duration': episode.durationSeconds.toDouble(),
              'lastWatchTime': episode.lastWatchedAt,
            },
      ];
      final captures = <String>[];
      // A settled frame can still be waiting for the engine's image decoder.
      // Decode the real bundled artwork before the first room is mounted.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      final assetContext = tester.element(find.byType(ScaffoldMessenger));
      await tester.runAsync(() async {
        for (final path in ['assets/ui/tide.png', 'assets/ui/rail.png']) {
          await precacheImage(
            AssetImage(path),
            assetContext,
            onError: (error, stack) => fail('Cannot decode $path: $error'),
          );
        }
      });
      await tester.pump();
      for (final type in ['ordinary', 'couple']) {
        session.roomState = {
          'id': 'SYNTH_REVIEW',
          'name': '月光放映室',
          'type': type,
          'marqueeEnabled': true,
          'marqueeText': '今晚一起慢慢看，让故事陪我们一会儿',
        };
        session.users = [
          session.me,
          {'username': 'demo-partner', 'displayName': '小月'},
        ];
        session.onlineRooms = [session.roomState];
        session.couplePartner = type == 'couple' ? 'demo-partner' : '';
        session.coupleRoomId = type == 'couple' ? 'SYNTH_REVIEW' : '';
        session.couplePartnerProfile = type == 'couple'
            ? {
                'username': 'demo-partner',
                'displayName': '小月',
                'online': true,
                'inRoom': true,
                'roomId': 'SYNTH_REVIEW',
              }
            : {};
        session.coupleStats = {'togetherSeconds': 18360, 'watchCount': 8};
        try {
          await tester.pumpWidget(_app());
          await tester.pumpAndSettle();
          expect(find.text('月光放映室'), findsOneWidget);
          expect(find.text('潮汐来信'), findsWidgets);
          expect(session.playback['roomId'], session.roomState['id']);
          expect(session.playback['isPlaying'], isTrue);
          expect(session.socket, isNull);
          expect(session.dio, isNull);
          expect(session.sessionToken, isNull);
          final pageTypes = [
            HomeScreen,
            LibraryScreen,
            SourceScreen,
            ProfileScreen,
          ];
          final names = ['01-home', '02-library', '03-source', '04-profile'];
          for (var tab = 0; tab < names.length; tab++) {
            if (tab > 0) {
              final label = CapsuleTabBar.items[tab].$2;
              await tester.tap(
                find.descendant(
                  of: find.byType(CapsuleTabBar),
                  matching: find.text(label),
                ),
              );
              await tester.pumpAndSettle();
            }
            expect(
              tester.widget<CapsuleTabBar>(find.byType(CapsuleTabBar)).index,
              tab,
            );
            expect(find.byType(pageTypes[tab]), findsOneWidget);
            expect(tester.takeException(), isNull);
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(_captureKey),
            );
            expect(boundary.size, _logicalSize);
            // Read above page SafeAreas, which legitimately consume padding.
            final media = MediaQuery.of(
              tester.element(find.byType(prism.Theme).first),
            );
            expect(media.size, _logicalSize);
            expect(media.padding.top, 24);
            expect(media.padding.bottom, _bottomInset);
            final name = '$type-${names[tab]}.png';
            await tester.runAsync(() async {
              final image = await boundary.toImage(pixelRatio: 2);
              try {
                expect(image.width, (_logicalSize.width * 2).toInt());
                expect(image.height, (_logicalSize.height * 2).toInt());
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                expect(bytes, isNotNull);
                await File('${output.path}/$name')
                    .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
              } finally {
                image.dispose();
              }
            });
            captures.add(name);
            expect(network.attempts, 0);
          }
        } finally {
          // Cancel HomeScreen's periodic timer; let its delayed startup callback
          // observe mounted=false. Do not cancel fake timers or swallow errors.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      }
      File('${output.path}/manifest.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'renderer': 'Flutter widget test / real HomeScreen and AppSession',
          'synthetic': true,
          'httpAttempts': network.attempts,
          'referenceSize': _referenceSize,
          'emptyLibrary': _emptyLibrary,
          'mode': _referenceSize ? 'reference' : 'legacy',
          'logicalSize': [_logicalSize.width, _logicalSize.height],
          'physicalSize': [_logicalSize.width * 2, _logicalSize.height * 2],
          'safeAreaLogical': {
            'top': 24,
            'bottom': _bottomInset,
            'left': 0,
            'right': 0,
          },
          'librarySeries': expectedCount,
          'libraryTitles': seriesFixtures.map((s) => s.title).toList(),
          'libraryBookmarked': expectedCount,
          'libraryContinuing': continueWatchingGroups(LibraryStore.I.groups())
              .length,
          'roomPlaying': true,
          'posterSource':
              'Real component fallback; no network poster URLs injected. '
              'HomePlaybackCard uses assets/ui/tide.png; library fallback uses '
              'assets/ui/tide.png and assets/ui/rail.png where supported by production. '
              'These are component decorations, not verified film posters.',
          'pixelRatio': 2,
          'textScale': 1,
          'platform': 'windows',
          'dark': _dark,
          'fonts': 'installed Microsoft YaHei / Segoe UI Emoji',
          'order': captures,
        }),
      );
      expect(captures, hasLength(8));
      debugPrint('UI_REVIEW_OUTPUT=${output.path}');
    } finally {
      // Binding verifies foundation debug variables before addTearDown runs.
      debugDefaultTargetPlatformOverride = oldPlatform;
      HttpOverrides.global = oldHttp;
    }
  }, skip: !_enabled);
}

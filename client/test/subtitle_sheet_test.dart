import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/player_subtitle_controller.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/player_subtitle_overlay.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/player_subtitle_sheet.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_models.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_parser.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';

const _srt = '1\n00:00:01,000 --> 00:00:02,000\n字幕文本\n';

class _Picker extends FilePicker {
  PlatformFile? file;
  Future<FilePickerResult?>? pending;
  FileType? requestedType;
  bool? requestedData, requestedStream;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    requestedType = type;
    requestedData = withData;
    requestedStream = withReadStream;
    return pending ?? (file == null ? null : FilePickerResult([file!]));
  }
}

PlayerSubtitleController _controller({
  bool mpv = false,
  List<PlayerSubtitleTrack?>? selections,
}) => PlayerSubtitleController(
  selectNative: (track) async => selections?.add(track),
  applyNativeStyle: (_, _) async {},
  supportsNativeDelay: () => mpv,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('覆盖层重叠、偏移、生效样式、关闭并且不拦截手势', (t) async {
    var taps = 0;
    const cues = [
      SubtitleCue(startMs: 1000, endMs: 2000, text: '中文'),
      SubtitleCue(startMs: 1200, endMs: 2500, text: 'English'),
    ];
    Future<void> scene({bool active = true, int delay = 0}) => t.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 360,
          height: 203,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onTap: () => taps++,
                child: const ColoredBox(color: Colors.black),
              ),
              PlayerSubtitleOverlay(
                cues: cues,
                positionMs: 700,
                delayOffsetMs: delay,
                active: active,
                style: const SubtitleStyleSettings(
                  fontScale: 1.6,
                  background: SubtitleBackgroundStyle.opaque,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await scene();
    expect(find.text('中文\nEnglish'), findsNothing);
    await scene(delay: 500);
    expect(find.text('中文\nEnglish'), findsOneWidget);
    final text = t.widget<Text>(find.text('中文\nEnglish'));
    expect(text.style!.color, Colors.white);
    await t.tapAt(t.getCenter(find.byType(PlayerSubtitleOverlay)));
    expect(taps, 1);
    await scene(active: false, delay: 500);
    expect(find.text('中文\nEnglish'), findsNothing);
  });

  testWidgets('观察字幕切换后覆盖层立即关闭/恢复', (t) async {
    final c = _controller();
    await t.runAsync(
      () => c.importBytes(
        utf8.encode(_srt),
        name: 'sub.srt',
        expectedEpoch: c.epoch,
      ),
    );
    final external = c.activeSubtitleTrackId;
    await t.pumpWidget(
      MaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            PlayerSubtitleOverlay.observed(
              subtitles: c,
              positionMs: () => 1500,
            ),
          ],
        ),
      ),
    );
    expect(find.text('字幕文本'), findsOneWidget);
    c.updateNativeTracks([
      const PlayerSubtitleTrack(id: 'native', language: 'en'),
    ]);
    await c.selectTrack('native');
    await t.pump();
    expect(find.text('字幕文本'), findsNothing);
    await c.selectTrack(external);
    await t.pump();
    expect(find.text('字幕文本'), findsOneWidget);
    await c.selectTrack(null);
    await t.pump();
    expect(find.text('字幕文本'), findsNothing);
  });

  for (final size in [const Size(360, 720), const Size(640, 320)]) {
    for (final brightness in Brightness.values) {
      testWidgets('字幕面板 $size $brightness 内封切换、导入、偏移与样式无溢出', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final selections = <PlayerSubtitleTrack?>[];
        final c = _controller(selections: selections);
        c.updateNativeTracks([
          const PlayerSubtitleTrack(
            id: 'native',
            language: 'zh',
            selected: true,
          ),
        ]);
        final picker = _Picker()
          ..file = PlatformFile(
            name: 'local.SRT',
            size: 60,
            readStream: Stream.value(utf8.encode(_srt)),
          );
        late BuildContext host;
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  host = context;
                  return const Text('播放器');
                },
              ),
            ),
          ),
        );
        final future = showPlayerSubtitleSheet(
          context: host,
          controller: c,
          filePicker: picker,
          disableAnimations: true,
        );
        await t.pumpAndSettle();
        expect(
          find.byType(
            size.width > size.height ? VideoSidePanelSurface : BottomSheet,
          ),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('中文'), findsOneWidget);
        expect(find.text('外挂字幕或软解播放支持时间微调'), findsOneWidget);
        await t.ensureVisible(find.text('关闭字幕'));
        await t.tap(find.text('关闭字幕'));
        await t.pumpAndSettle();
        expect(c.activeSubtitleTrackId, null);
        await t.tap(find.text('中文'));
        await t.pumpAndSettle();
        expect(c.activeSubtitleTrackId, 'native');
        await t.ensureVisible(find.text('导入本地字幕'));
        await t.runAsync(() async {
          await t.tap(find.text('导入本地字幕'));
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (!c.externalActive && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await t.pumpAndSettle();
        expect(picker.requestedType, FileType.any);
        expect(picker.requestedData, false);
        expect(picker.requestedStream, true);
        expect(c.externalActive, true);
        expect(selections.last, null);
        final plus = find.byKey(const Key('subtitle-delay-plus'));
        await t.ensureVisible(plus);
        await t.tap(plus);
        await t.pumpAndSettle();
        expect(c.subtitleDelayMs, 500);
        final minus = find.byKey(const Key('subtitle-delay-minus'));
        await t.tap(minus);
        await t.pumpAndSettle();
        expect(c.subtitleDelayMs, 0);
        await t.tap(plus);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('subtitle-delay-reset')));
        await t.pumpAndSettle();
        expect(c.subtitleDelayMs, 0);
        final font = find.byKey(const Key('subtitle-font-scale'));
        await t.ensureVisible(font);
        t.widget<Slider>(font).onChanged!(1.4);
        await t.pumpAndSettle();
        expect(c.subtitleStyle.fontScale, 1.4);
        final bottom = find.byKey(const Key('subtitle-bottom-padding'));
        await t.ensureVisible(bottom);
        t.widget<Slider>(bottom).onChanged!(.15);
        await t.pumpAndSettle();
        expect(c.subtitleStyle.bottomPaddingFraction, .15);
        await t.ensureVisible(find.text('深色'));
        await t.tap(find.text('深色'));
        await t.pumpAndSettle();
        expect(c.subtitleStyle.background, SubtitleBackgroundStyle.opaque);
        expect(t.takeException(), null);
        // Rotation closes exactly this sheet, no stale side panel remains.
        t.view.physicalSize = Size(size.height, size.width);
        await t.pumpAndSettle();
        await future;
        expect(find.byType(PlayerSubtitleSheet), findsNothing);
        expect(find.text('播放器'), findsOneWidget);
      });
    }
  }

  testWidgets('导入失败仅显示安全中文；取消选择不报错', (t) async {
    final picker = _Picker();
    final c = _controller();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSubtitleSheet(controller: c, filePicker: picker),
        ),
      ),
    );
    expect(find.text('当前视频未检测到内封字幕，可导入本地字幕'), findsOneWidget);
    await t.tap(find.text('导入本地字幕'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('subtitle-error')), findsNothing);
    picker.file = PlatformFile(
      name: 'private.exe',
      path: '/private/secret',
      size: 1,
    );
    await t.tap(find.text('导入本地字幕'));
    await t.pumpAndSettle();
    expect(find.text(SubtitleParser.unsupported), findsOneWidget);
    expect(find.textContaining('/private/'), findsNothing);
    picker.file = PlatformFile(
      name: 'sub.srt',
      size: SubtitleParser.maxBytes + 1,
    );
    await t.tap(find.text('导入本地字幕'));
    await t.pumpAndSettle();
    expect(find.text(SubtitleParser.tooLarge), findsOneWidget);
    expect(c.subtitleTracks, isEmpty);
  });

  testWidgets('选择文件期间切集不会挂入旧字幕', (t) async {
    final pending = Completer<FilePickerResult?>();
    final picker = _Picker()..pending = pending.future;
    final c = _controller();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSubtitleSheet(controller: c, filePicker: picker),
        ),
      ),
    );
    await t.tap(find.text('导入本地字幕'));
    await t.pump();
    c.reset();
    pending.complete(
      FilePickerResult([
        PlatformFile(
          name: 'stale.srt',
          size: 40,
          readStream: Stream.value(utf8.encode(_srt)),
        ),
      ]),
    );
    await t.pumpAndSettle();
    expect(c.subtitleTracks, isEmpty);
  });

  test('流式实际大小超限，即使元数据谎报也拒绝', () async {
    var cancelled = false;
    final stream = StreamController<List<int>>(
      onCancel: () => cancelled = true,
    );
    final file = PlatformFile(
      name: 'sub.srt',
      size: 1,
      readStream: stream.stream,
    );
    final reading = readSubtitleFile(file);
    final expected = expectLater(
      reading,
      throwsA(
        isA<SubtitleException>().having(
          (e) => e.message,
          '文案',
          SubtitleParser.tooLarge,
        ),
      ),
    );
    stream.add(Uint8List(SubtitleParser.maxBytes));
    stream.add([0]);
    await expected;
    expect(cancelled, true);
    await stream.close();
  });
  test('流读取故障与路径异常脱敏', () async {
    final file = PlatformFile(
      name: 'sub.srt',
      size: 2,
      readStream: Stream.error(StateError('/private/token content')),
    );
    await expectLater(
      readSubtitleFile(file),
      throwsA(
        isA<SubtitleException>().having(
          (e) => e.message,
          '文案',
          '无法读取字幕文件，请重新选择',
        ),
      ),
    );
  });
}

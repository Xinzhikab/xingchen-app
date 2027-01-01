import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/player_subtitle_controller.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_models.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_parser.dart';

const _srt = '1\n00:00:01,000 --> 00:00:02,000\nprivate text\n';
const _embedded = PlayerSubtitleTrack(
  id: 'native:1',
  language: 'zh',
  groupIndex: 2,
  trackIndex: 1,
  selected: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VideoLog.instance.clear();
  });
  test('内封/多路外挂/关闭切换互斥且发现轨道不复活内封', () async {
    final selected = <PlayerSubtitleTrack?>[];
    final styles = <(SubtitleStyleSettings, int)>[];
    final c = PlayerSubtitleController(
      selectNative: (t) async => selected.add(t),
      applyNativeStyle: (s, d) async => styles.add((s, d)),
      supportsNativeDelay: () => false,
    );
    c.updateNativeTracks([_embedded]);
    expect(c.activeSubtitleTrackId, _embedded.id);
    await c.importBytes(
      utf8.encode(_srt),
      name: '/private/one.SRT',
      expectedEpoch: c.epoch,
    );
    final first = c.activeSubtitleTrackId;
    expect(c.externalActive, true);
    expect(c.externalSubtitleName, 'one.SRT');
    expect(selected.last, null);
    c.updateNativeTracks([_embedded]);
    await Future<void>.delayed(Duration.zero);
    expect(c.activeSubtitleTrackId, first);
    expect(c.subtitleTracks.where((e) => e.selected).single.id, first);
    await c.importBytes(
      utf8.encode(_srt),
      name: 'two.srt',
      expectedEpoch: c.epoch,
    );
    expect(c.subtitleTracks, hasLength(3));
    await c.selectTrack(first);
    expect(c.externalSubtitleName, 'one.SRT');
    await c.adjustDelay(500);
    expect(c.subtitleDelayMs, 500);
    await c.selectTrack(_embedded.id);
    expect(c.externalActive, false);
    expect(c.externalSubtitleCues, isEmpty);
    expect(selected.last?.groupIndex, 2);
    expect(c.canAdjustDelay, false);
    await c.selectTrack(null);
    expect(c.activeSubtitleTrackId, null);
    expect(c.externalActive, false);
    expect(
      VideoLog.instance.entries.map((e) => e.message).join(),
      isNot(contains('/private/')),
    );
    expect(
      VideoLog.instance.entries.map((e) => e.message).join(),
      isNot(contains('private text')),
    );
  });
  test('偏移上下限、样式保留、过期导入拒绝、切集清理', () async {
    final c = PlayerSubtitleController(
      selectNative: (_) async {},
      applyNativeStyle: (_, _) async {},
      supportsNativeDelay: () => true,
    );
    await c.initialize();
    final epoch = c.epoch;
    await c.importBytes(
      utf8.encode(_srt),
      name: 'one.srt',
      expectedEpoch: epoch,
    );
    await c.adjustDelay(50000);
    expect(c.subtitleDelayMs, 10000);
    await c.adjustDelay(-50000);
    expect(c.subtitleDelayMs, -10000);
    await c.setStyle(const SubtitleStyleSettings(fontScale: 1.5));
    c.reset();
    expect(c.subtitleTracks, isEmpty);
    expect(c.externalSubtitleCues, isEmpty);
    expect(c.externalSubtitleName, null);
    expect(c.subtitleDelayMs, 0);
    expect(c.subtitleStyle.fontScale, 1.5);
    expect(
      await c.importBytes(
        utf8.encode(_srt),
        name: 'stale.srt',
        expectedEpoch: epoch,
      ),
      false,
    );
    expect(c.subtitleTracks, isEmpty);
  });
  test('后台解析返回前切集或关闭，旧代次绝不写入', () async {
    final selections = <PlayerSubtitleTrack?>[];
    final c = PlayerSubtitleController(
      selectNative: (track) async => selections.add(track),
      applyNativeStyle: (_, _) async {},
      supportsNativeDelay: () => false,
    );
    final importing = c.importBytes(
      utf8.encode(_srt),
      name: 'pending.srt',
      expectedEpoch: c.epoch,
    );
    c.reset();
    expect(await importing, false);
    expect(c.subtitleTracks, isEmpty);
    expect(c.activeSubtitleTrackId, null);
    expect(c.externalSubtitleCues, isEmpty);
    expect(selections, isEmpty);
  });
  test('后台解析失败保留安全异常，不泄露输入', () async {
    final c = PlayerSubtitleController(
      selectNative: (_) async {},
      applyNativeStyle: (_, _) async {},
      supportsNativeDelay: () => false,
    );
    await expectLater(
      c.importBytes(
        utf8.encode('private content'),
        name: '/private/sub.srt',
        expectedEpoch: c.epoch,
      ),
      throwsA(
        isA<SubtitleException>().having(
          (e) => e.message,
          '安全文案',
          SubtitleParser.invalid,
        ),
      ),
    );
    expect(c.subtitleTracks, isEmpty);
  });
  test('异步切轨失败不会恢复上一集字幕', () async {
    final pending = Completer<void>();
    final c = PlayerSubtitleController(
      selectNative: (_) => pending.future,
      applyNativeStyle: (_, _) async {},
      supportsNativeDelay: () => false,
    );
    c.updateNativeTracks([_embedded]);
    final selection = c.selectTrack(null);
    c.reset();
    pending.completeError(StateError('private backend message'));
    await expectLater(selection, throwsA(isA<SubtitleException>()));
    expect(c.activeSubtitleTrackId, null);
    expect(c.subtitleTracks, isEmpty);
  });
}

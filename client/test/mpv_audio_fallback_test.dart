import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/kazumi/services/player/mpv_audio_fallback.dart';
import 'package:xingchen/video_log.dart';

class _Player extends Fake implements Player {
  @override
  PlayerState state = const PlayerState();
  final selections = <AudioTrack>[];
  Completer<void>? pending;
  bool fail = false;
  void tracks(List<AudioTrack> list, {AudioTrack? selected}) {
    state = state.copyWith(
      tracks: Tracks(audio: [AudioTrack.auto(), AudioTrack.no(), ...list]),
      track: Track(audio: selected ?? AudioTrack.auto()),
    );
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    selections.add(track);
    await pending?.future;
    if (fail) throw StateError('audio');
    state = state.copyWith(track: Track(audio: track));
  }
}

void main() {
  const failure = "Failed to initialize an audio decoder for codec 'truehd'";
  const hd = AudioTrack(
    '1',
    'private title',
    null,
    codec: 'audio/TRUE-HD',
    channelscount: 6,
    samplerate: 48000,
  );
  const ac3 = AudioTrack(
    '2',
    null,
    null,
    codec: 'ac3',
    channelscount: 6,
    samplerate: 48000,
  );
  const aac = AudioTrack('3', null, null, codec: 'aac');
  const mlp = AudioTrack('4', null, null, codec: 'MLP');
  late _Player player;
  late MpvAudioFallback fallback;
  late int errors;
  late bool current;
  setUp(() {
    VideoLog.instance.clear();
    errors = 0;
    current = true;
    player = _Player();
    fallback = MpvAudioFallback(
      player,
      isCurrent: () => current,
      onUnavailable: () => errors++,
    );
    addTearDown(fallback.dispose);
  });

  testWidgets('auto 不凭首轨推测，已选 AAC 或未知均保持原轨', (tester) async {
    player.tracks([hd, ac3, aac]);
    fallback.update(activeTrack: aac);
    fallback.update();
    await tester.pump(const Duration(seconds: 3));
    expect(player.selections, isEmpty);
    expect(errors, 0);
    expect(fallback.handleError(failure), isTrue);
    expect(player.selections, [ac3]);
  });

  test('auto 未知音轨时只响应明确的音频解码失败，其他错误不触发', () {
    player.tracks([hd, ac3, aac]);
    expect(fallback.handleError('audio decoder failed for ac3'), isFalse);
    expect(fallback.handleError('network error'), isFalse);
    expect(player.selections, isEmpty);
    expect(
      fallback.handleError('Failed to initialize an audio decoder'),
      isTrue,
    );
    expect(player.selections, [ac3]);
  });

  test('auto 确认实际 TrueHD 时即使非首轨也切换 AC3', () {
    player.tracks([ac3, hd, aac]);
    fallback.update(activeTrack: hd);
    expect(player.selections, [ac3]);
  });

  test('VC-1 REMUX 默认 TrueHD 5.1 仅切一次 AC3 5.1，切轨前后均无误报', () async {
    player.tracks([hd, ac3, aac]);
    player.pending = Completer<void>();
    fallback.update();
    expect(fallback.handleError(failure), isTrue);
    player.tracks([hd, ac3, aac], selected: hd);
    fallback.update();
    player.pending!.complete();
    await Future<void>.delayed(Duration.zero);
    fallback.update();
    expect(fallback.handleError(failure), isTrue);
    expect(player.selections, [ac3]);
    expect(errors, 0);
    expect(
      VideoLog.instance.entries.single.message,
      'MPV 音轨不支持 truehd · 自动切换至 ac3',
    );
    expect(
      fallback.handleError('Failed to initialize a video decoder for truehd'),
      isFalse,
    );
    expect(fallback.handleError('audio decoder failed for ac3'), isFalse);
  });

  testWidgets('仅 TrueHD 无可用备轨，重复事件仍只提示一次', (tester) async {
    player.tracks([hd, mlp, const AudioTrack('6', null, null)]);
    fallback.update();
    expect(fallback.handleError(failure), isTrue);
    await tester.pump(const Duration(seconds: 3));
    fallback.update();
    fallback.handleError(failure);
    await tester.pump(const Duration(seconds: 3));
    expect(player.selections, isEmpty);
    expect(errors, 1);
  });

  test('AAC、AC3 首轨或显式选中正常轨、关闭音频和外部音频不误切', () {
    for (final first in [aac, ac3]) {
      player.tracks([first, hd]);
      fallback.update();
    }
    for (final selected in [
      ac3,
      AudioTrack.no(),
      AudioTrack.uri('https://audio.invalid'),
    ]) {
      player.tracks([hd, ac3], selected: selected);
      fallback.update();
    }
    expect(player.selections, isEmpty);
    expect(errors, 0);
  });

  testWidgets('解码错误先到，轨道后到，按优先级切轨并取消待发错误', (tester) async {
    expect(fallback.handleError('AUDIO DECODER failed: mlp'), isTrue);
    player.tracks([
      const AudioTrack('1', null, null),
      const AudioTrack('5', null, null, codec: 'alac'),
      ac3,
    ]);
    fallback.update();
    await tester.pump(const Duration(seconds: 3));
    expect(player.selections, [ac3]);
    expect(errors, 0);
  });

  test('显式选中非首轨 MLP，切换失败只提示一次，新一代可重新尝试', () async {
    player.fail = true;
    player.tracks([aac, mlp], selected: mlp);
    fallback.update();
    await Future<void>.delayed(Duration.zero);
    fallback.update();
    expect(player.selections, [aac]);
    expect(errors, 1);
    player.fail = false;
    player.tracks([hd, ac3]);
    fallback.update(activeTrack: hd);
    await Future<void>.delayed(Duration.zero);
    expect(player.selections, [aac, ac3]);
    expect(errors, 1);
  });

  test('旧播放器切轨完成或再次收到错误均不影响新播放器', () async {
    player.tracks([hd, ac3]);
    player.pending = Completer<void>();
    fallback.update(activeTrack: hd);
    current = false;
    player.pending!.complete();
    await Future<void>.delayed(Duration.zero);
    player.tracks([mlp, aac]);
    fallback.handleError(failure);
    expect(player.selections, [ac3]);
    expect(VideoLog.instance.entries, isEmpty);
    expect(errors, 0);
  });
}

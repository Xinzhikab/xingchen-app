import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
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

  for (final message in [
    "Failed to initialize a decoder for codec 'truehd'.",
    "Cannot find codec 'truehd' in libavcodec...",
    "Cannot find codec 'mlpa' in libavcodec...",
  ]) {
    test('吸收 libmpv 报错并切换 AC3 · $message', () async {
      final isMlp = message.contains('mlpa');
      player.tracks([isMlp ? mlp : hd, ac3]);
      expect(fallback.handleError(message), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(player.selections, [ac3]);
      expect(errors, 0);
      expect(
        VideoLog.instance.entries.single.message,
        'MPV 音轨不支持 ${isMlp ? "mlp" : "truehd"} · 自动切换至 ac3',
      );
    });
  }

  const generic = 'Could not open codec.';
  test('通用错误只匹配 ad 的 error，不匹配 vd、警告或切换后备轨失败', () async {
    player.tracks([hd, ac3]);
    bool log(String prefix, String level) => fallback.handleLog(
      PlayerLog(prefix: prefix, level: level, text: generic),
    );
    expect(fallback.handleError(generic), isFalse);
    expect(log('vd', 'error'), isFalse);
    expect(log('ad', 'warn'), isFalse);
    expect(player.selections, isEmpty);
    expect(log('ad', 'error'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(player.selections, [ac3]);
    expect(log('ad', 'error'), isFalse);
  });

  testWidgets('日志与错误流同文案逐条配对，保留视频错误与安全前缀', (t) async {
    player.tracks([hd, ac3]);
    final logs = StreamController<PlayerLog>();
    final events = StreamController<String>();
    final reports = <(String, String?)>[];
    listenMpvErrors(
      errors: events.stream,
      logs: logs.stream,
      fallback: fallback,
      isCurrent: () => current,
      report: (message, prefix) => reports.add((message, prefix)),
    );
    logs.add(const PlayerLog(prefix: 'ad', level: 'info', text: 'probe'));
    for (final prefix in ['ad', 'vd', 'cplayer', 'private']) {
      logs.add(PlayerLog(prefix: prefix, level: 'error', text: generic));
      events.add(generic);
    }
    await t.pump(Duration.zero);
    await t.pump(Duration.zero);
    expect(player.selections, [ac3]);
    expect(reports, [(generic, 'vd'), (generic, 'cplayer'), (generic, null)]);
    current = false;
    events.add('stale');
    await logs.close();
    await events.close();
    await t.pump(Duration.zero);
    expect(reports, hasLength(3));
  });

  testWidgets('4G 轨道晚到 7.9 秒也不提前提示无备轨', (t) async {
    expect(fallback.handleError(failure), isTrue);
    await t.pump(const Duration(milliseconds: 7900));
    player.tracks([hd, ac3]);
    player.pending = Completer<void>();
    await fallback.refreshAudio(
      (key) async => player.pending!.isCompleted ? ac3.id : 'no',
    );
    await t.pump(const Duration(seconds: 6));
    player.pending!.complete();
    await t.pump();
    expect(
      VideoLog.instance.entries.single.message,
      'MPV 音轨不支持 truehd · 自动切换至 ac3',
    );
    expect(player.selections, [ac3]);
    expect(errors, 0);
  });

  test('过期 aid=no 探测不覆盖较新的 AAC，手动关闭后不再探测', () async {
    player.tracks([hd, ac3, aac]);
    final early = Completer<String>();
    final stale = fallback.refreshAudio((_) => early.future);
    await fallback.refreshAudio((key) async => key == 'aid' ? aac.id : '');
    early.complete('no');
    await stale;
    player.tracks([hd, ac3], selected: AudioTrack.no());
    var reads = 0;
    await fallback.refreshAudio((_) async {
      reads++;
      return 'no';
    });
    expect(reads, 0);
    expect(player.selections, isEmpty);
  });

  test('自动选轨后 aid=no 仅对含不支持音轨的媒体恢复声音', () async {
    Future<String> dropped(String key) async =>
        player.selections.isEmpty ? 'no' : ac3.id;
    player.tracks([aac, ac3]);
    await fallback.refreshAudio(dropped);
    expect(player.selections, isEmpty);
    player.tracks([hd, ac3]);
    await fallback.refreshAudio(dropped);
    await fallback.refreshAudio(dropped);
    expect(player.selections, [ac3]);
  });

  test('已自动选中 AAC 或手动关闭声音时，迟到的失败也不覆盖当前选择', () {
    player.tracks([hd, ac3, aac]);
    fallback.update(activeTrack: aac);
    fallback.handleError(failure);
    const log = PlayerLog(prefix: 'ad', level: 'error', text: generic);
    expect(fallback.handleLog(log), isFalse);
    player.tracks([hd, ac3], selected: AudioTrack.no());
    fallback.update(activeTrack: AudioTrack.no());
    fallback.handleError(failure);
    expect(fallback.handleLog(log), isFalse);
    expect(player.selections, isEmpty);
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

  MpvAudioFallback withAid(Future<String> Function(String) read) {
    final instance = MpvAudioFallback(
      player,
      isCurrent: () => current,
      onUnavailable: () => errors++,
      getProperty: read,
    );
    addTearDown(instance.dispose);
    return instance;
  }

  testWidgets('同 ID 的 AC3 编码静默补齐，超时复核读取实际 aid 并切轨', (t) async {
    final reads = <String>[];
    final audio = withAid((key) async {
      reads.add(key);
      return player.selections.isEmpty ? 'no' : '2';
    });
    player.tracks([hd, const AudioTrack('2', null, null)]);
    audio.handleError(failure);
    await t.pump(const Duration(milliseconds: 1999));
    expect(player.selections, isEmpty);
    player.tracks([hd, ac3]);
    await t.pump(const Duration(milliseconds: 1));
    expect(reads, ['aid', 'aid']);
    expect(player.selections.single.codec, 'ac3');
    expect(errors, 0);
    expect(VideoLog.instance.entries.single.message, contains('ac3'));
  });

  testWidgets('复核时自动音轨已恢复或用户已静音，均不切轨不报错', (t) async {
    for (final manual in [false, true]) {
      final audio = withAid((_) async => '2');
      player.tracks([hd, const AudioTrack('2', null, null)]);
      audio.handleError(failure);
      player.tracks([hd, ac3], selected: manual ? AudioTrack.no() : null);
      await t.pump(const Duration(seconds: 2));
      expect(player.selections, isEmpty);
      expect(errors, 0);
    }
  });

  for (final id in ['no', '1']) {
    testWidgets('切换后实际 aid=$id，不能记录成功且只提示一次', (t) async {
      final audio = withAid((_) async => id);
      player.tracks([hd, ac3]);
      audio.handleError(failure);
      await t.pump();
      audio.handleError(failure);
      expect(errors, 1);
      expect(player.selections, [ac3]);
      expect(VideoLog.instance.entries, isEmpty);
    });
  }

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

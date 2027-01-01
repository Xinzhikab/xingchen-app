import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/auth_service.dart';

void main() {
  test('格式和状态异常只输出受控原因，不泄露异常正文或 source', () {
    const secret = 'https://user:private-pass@198.18.0.1/a?token=private-token';
    for (final (message, expected) in [
      ('网络片源域名解析到内网或非公共 IP 地址', '域名解析为非公网地址'),
      ('非公共IP', '域名解析为非公网地址'),
      ('当前影片不在播放列表', '不在播放列表'),
      ('房间或选集已变化', '已变化'),
      ('地址格式无效', '地址格式无效'),
    ]) {
      for (final error in [
        FormatException('$message $secret', secret),
        StateError('$message $secret'),
      ]) {
        expect(VideoLog.issue(error), expected);
      }
    }
    for (final error in [
      const FormatException('', secret),
      StateError(secret),
      StateError('任意中文凭据'),
      const FormatException('任意中文凭据', secret),
    ]) {
      final reason = VideoLog.issue(error);
      expect(reason, anyOf('地址格式无效', '播放状态无效'));
      expect(reason, isNot(contains('未提供具体错误码')));
    }
  });

  testWidgets('首页、路由和对话框无悬浮窗，三类日志仍可用于远程诊断', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 600);
    addTearDown(t.view.reset);
    await t.pumpWidget(const SwApp());
    await t.pumpAndSettle();
    final chip = find.byKey(const Key('network-float'));
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('新页面')),
      ),
    );
    await t.pumpAndSettle();
    expect(chip, findsNothing);
    await t.pumpAndSettle();
    showDialog<void>(
      context: t.element(find.text('新页面')),
      builder: (_) => const AlertDialog(title: Text('测试弹窗')),
    );
    await t.pumpAndSettle();
    expect(chip, findsNothing);
    NetworkLogController.instance.add('网络测试事件');
    VideoLog.instance.add('开始缓冲');
    ArtworkLog.instance.add('图片事件');
    final snapshot = RemoteDiagnostics.encode();
    for (final msg in ['网络测试事件', '开始缓冲', '图片事件']) {
      expect(snapshot, contains(msg));
    }
    RemoteDiagnostics.clearSessionLogs();
  });
  test('Media3 仅输出受控错误和解码器名称', () {
    const raw = 'https://example.invalid/video?signature=hidden';
    expect(VideoLog.media3Issue({'http': 403, 'message': raw}), 'HTTP 403');
    expect(
      VideoLog.media3Issue({'category': raw, 'code': 4003}),
      '播放异常 · Media3 4003',
    );
    expect(VideoLog.media3Issue({'category': 'RANGE'}), contains('范围'));
    expect(VideoLog.decoderName(raw), 'unknown');
    expect(
      VideoLog.decoderName('c2.vendor.hevc.decoder'),
      'c2.vendor.hevc.decoder',
    );
  });
  test('Media3 区分不支持、能力超限和未知轨道类型', () {
    expect(
      VideoLog.media3Issue({'code': 4005, 'category': 'VIDEO_UNSUPPORTED'}),
      '设备没有支持该视频格式的解码器 · Media3 4005',
    );
    expect(
      VideoLog.media3Issue({'code': 4004, 'category': 'AUDIO_CAPABILITIES'}),
      '音频格式超出解码能力 · Media3 4004',
    );
    expect(
      VideoLog.media3Issue({'code': 4005, 'category': 'PLAYBACK'}),
      '媒体轨道格式不受支持 · Media3 4005',
    );
  });

  test('Media3 轨道诊断保留白名单格式与实际解码方式', () {
    final video = VideoLog.media3Diagnostic({
      'type': 'trackFormat',
      'kind': 'video',
      'stage': 'error',
      'selected': true,
      'mimeType': 'video/dolby-vision',
      'codecs': 'dvhe.08.06',
      'trackWidth': 3840,
      'trackHeight': 2160,
      'frameRate': 23.976,
      'colorInfo': 'DolbyVision',
      'support': 3,
      'decoderMode': 'software',
    });
    expect(video, contains('error/已选中 · mime=video/dolby-vision'));
    expect(video, contains('codecs=dvhe.08.06 · 3840×2160 · fps=23.98'));
    expect(
      video,
      contains('DolbyVision · support=exceeds-capabilities · 系统软解'),
    );
    expect(
      VideoLog.media3Diagnostic({
        'type': 'trackFormat',
        'kind': 'audio',
        'stage': 'selection',
        'selected': true,
        'mimeType': 'audio/flac',
        'codecs': 'flac',
        'channels': 6,
        'sampleRate': 48000,
        'support': 4,
        'decoderMode': 'ffmpeg',
      }),
      contains(
        'mime=audio/flac · codecs=flac · 6ch · 48000 Hz · support=handled · FFmpeg 软解',
      ),
    );
  });

  test('Media3 轨道诊断丢弃任意字符串和非有限帧率', () {
    const unsafe = 'private-fixture?signature=masked';
    final video = VideoLog.media3Diagnostic({
      'type': 'trackFormat',
      'kind': 'video',
      'stage': unsafe,
      'mimeType': 'video/$unsafe',
      'codecs': 'avc1.640028\n$unsafe',
      'colorInfo': unsafe,
      'frameRate': double.infinity,
      'decoderMode': unsafe,
      'trackWidth': unsafe,
      'message': unsafe,
    });
    expect(video, isNot(contains('private-fixture')));
    expect(video, contains('mime=? · codecs=? · ?×? · fps=?'));
    expect(video, contains('未确认'));
  });
  test('播放诊断只接受白名单枚举和数字，保留超过 4GiB 的 Range', () {
    const unsafe = 'private-fixture?credential=hidden';
    for (final type in [
      'videoFormat',
      'audioFormat',
      'surface',
      'range',
      'renderer',
      'loadError',
      'loadStart',
      'loadCancel',
      'firstByte',
      'audioTrack',
      'audioTrackReleased',
    ]) {
      final message = VideoLog.media3Diagnostic({
        'type': type,
        'codec': unsafe,
        'profile': unsafe,
        'space': unsafe,
        'transfer': unsafe,
        'depth': unsafe,
        'surfaceType': unsafe,
        'kind': unsafe,
        'sampleRate': unsafe,
        'http': unsafe,
        'category': unsafe,
        'bytes': unsafe,
        'message': unsafe,
        'offset': 5000000000,
      });
      expect(message, isNotNull);
      expect(message, isNot(contains('private')));
      if (type == 'range') expect(message, contains('5000000000'));
    }
    expect(
      VideoLog.media3Diagnostic({
        'type': 'videoFormat',
        'codec': 'HEVC',
        'space': 'BT2020',
        'transfer': 'PQ',
        'depth': 10,
        'chroma': 10,
      }),
      contains('BT2020/PQ · Y/C=10/10 bit'),
    );
    expect(VideoLog.media3Diagnostic({'type': unsafe}), isNull);
    final sample = VideoLog.media3StartupSample(
      5,
      {
        'videoReady': unsafe,
        'prefetch': unsafe,
        'audioReady': true,
        'positionMs': unsafe,
        'loading': false,
      },
      bytesDelta: 500,
      kbps: 8,
      sampleAgeMs: 100,
    );
    expect(sample, isNot(contains(unsafe)));
    expect(sample, contains('pos=?'));
    expect(sample, contains('prefetch=?'));
    expect(sample, contains('videoReady=? audioReady=true'));
  });
  test('仅输出可识别的安全错误类别', () {
    expect(
      VideoLog.issue('HTTP error 403 Forbidden https://example.invalid?a=b'),
      'HTTP 403',
    );
    expect(VideoLog.issue(const SourceFailure('private')), '服务端未返回可用片源');
    expect(
      VideoLog.issue('WebView 媒体错误 net::ERR_FAILED https://example.invalid/a'),
      'net::ERR_FAILED',
    );
  });
}

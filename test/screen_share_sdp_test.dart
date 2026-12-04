import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/voice.dart';

void main() {
  group('VoiceService.boostScreenShareSdp', () {
    test('adds fmtp bitrate hints to VP8 without existing fmtp and appends to H264', () {
      const sdp = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'a=rtpmap:111 opus/48000/2\r\n'
          'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96 97 98\r\n'
          'a=rtpmap:96 VP8/90000\r\n'
          'a=rtpmap:97 rtx/90000\r\n'
          'a=fmtp:97 apt=96\r\n'
          'a=rtpmap:98 H264/90000\r\n'
          'a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1\r\n';

      final boosted = VoiceService.boostScreenShareSdp(sdp);

      // Audio section must remain untouched
      expect(
        boosted,
        contains('a=fmtp:111 minptime=10;useinbandfec=1\r\n'),
      );
      // VP8 (no original fmtp) gets an inserted fmtp line
      expect(
        boosted,
        contains(
          'a=rtpmap:96 VP8/90000\r\n'
          'a=fmtp:96 x-google-start-bitrate=1500;x-google-min-bitrate=800;x-google-max-bitrate=3500\r\n',
        ),
      );
      // RTX apt= line must not be modified
      expect(boosted, contains('a=fmtp:97 apt=96\r\n'));
      // H264 existing fmtp gets bitrate hints appended
      expect(
        boosted,
        contains(
          'a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1;'
          'x-google-start-bitrate=1500;x-google-min-bitrate=800;x-google-max-bitrate=3500\r\n',
        ),
      );
      // Idempotent when called twice
      expect(VoiceService.boostScreenShareSdp(boosted), equals(boosted));
    });

    test('leaves audio-only SDP unchanged', () {
      const audioOnly = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'a=rtpmap:111 opus/48000/2\r\n';
      expect(VoiceService.boostScreenShareSdp(audioOnly), equals(audioOnly));
    });

    test('preferH264VideoSdp places H264 High Profile ahead of Baseline and VP8', () {
      const sdp = 'v=0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96 98 99 100 101\r\n'
          'a=rtpmap:96 VP8/90000\r\n'
          'a=rtpmap:98 H264/90000\r\n'
          'a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n'
          'a=rtpmap:99 rtx/90000\r\n'
          'a=fmtp:99 apt=98\r\n'
          'a=rtpmap:100 H264/90000\r\n'
          'a=fmtp:100 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=640c1f\r\n'
          'a=rtpmap:101 rtx/90000\r\n'
          'a=fmtp:101 apt=100\r\n';
      final out = VoiceService.preferH264VideoSdp(sdp);
      expect(out, contains('m=video 9 UDP/TLS/RTP/SAVPF 100 101 98 99 96\r\n'));
    });
  });

  group('VoiceService.mapRemoteVideoPoint', () {
    test('Contain pillarbox excludes side black bars on down and clamps on drag', () {
      // 9:18 (0.5 aspect) video inside 1000x500 box → drawW=250, drawH=500, offsetX=375
      final leftBar = VoiceService.mapRemoteVideoPoint(
        localX: 200,
        localY: 250,
        boxW: 1000,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: false,
        allowOutside: false,
      );
      expect(leftBar, isNull);

      final leftBarDrag = VoiceService.mapRemoteVideoPoint(
        localX: 200,
        localY: 250,
        boxW: 1000,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: false,
        allowOutside: true,
      );
      expect(leftBarDrag, isNotNull);
      expect(leftBarDrag!.x, closeTo(0.0, 1e-6));
      expect(leftBarDrag.y, closeTo(0.5, 1e-6));

      final center = VoiceService.mapRemoteVideoPoint(
        localX: 500,
        localY: 250,
        boxW: 1000,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: false,
      );
      expect(center, isNotNull);
      expect(center!.x, closeTo(0.5, 1e-6));
      expect(center.y, closeTo(0.5, 1e-6));

      final topLeft = VoiceService.mapRemoteVideoPoint(
        localX: 375,
        localY: 0,
        boxW: 1000,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: false,
      );
      expect(topLeft!.x, closeTo(0.0, 1e-6));
      expect(topLeft.y, closeTo(0.0, 1e-6));
    });

    test('Contain letterbox excludes top/bottom bars and maps landscape accurately', () {
      // 16:9 (1600x900) inside 400x600 box → drawW=400, drawH=225, offsetY=187.5
      final topBar = VoiceService.mapRemoteVideoPoint(
        localX: 200,
        localY: 100,
        boxW: 400,
        boxH: 600,
        videoW: 1600,
        videoH: 900,
        coverFit: false,
      );
      expect(topBar, isNull);

      final mid = VoiceService.mapRemoteVideoPoint(
        localX: 200,
        localY: 300,
        boxW: 400,
        boxH: 600,
        videoW: 1600,
        videoH: 900,
        coverFit: false,
      );
      expect(mid, isNotNull);
      expect(mid!.x, closeTo(0.5, 1e-6));
      expect(mid.y, closeTo(0.5, 1e-6));
    });

    test('Cover mode maps visible cropped window accurately', () {
      // 9:18 video inside 500x500 square box → drawW=500, drawH=1000, offsetY=-250
      // Visible y spans 250..750 of 1000 → normalized 0.25..0.75
      final topEdge = VoiceService.mapRemoteVideoPoint(
        localX: 250,
        localY: 0,
        boxW: 500,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: true,
      );
      expect(topEdge, isNotNull);
      expect(topEdge!.x, closeTo(0.5, 1e-6));
      expect(topEdge.y, closeTo(0.25, 1e-6));

      final bottomEdge = VoiceService.mapRemoteVideoPoint(
        localX: 500,
        localY: 500,
        boxW: 500,
        boxH: 500,
        videoW: 720,
        videoH: 1440,
        coverFit: true,
      );
      expect(bottomEdge, isNotNull);
      expect(bottomEdge!.x, closeTo(1.0, 1e-6));
      expect(bottomEdge.y, closeTo(0.75, 1e-6));
    });
  });
}

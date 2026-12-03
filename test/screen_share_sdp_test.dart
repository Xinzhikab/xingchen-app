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
  });
}

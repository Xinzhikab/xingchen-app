import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/voice.dart';

void main() {
  test('Android call uses media routing without taking playback focus', () {
    final config = VoiceService.mixedAudioConfiguration.toMap();
    expect(config['manageAudioFocus'], isFalse);
    expect(config['androidAudioMode'], 'normal');
    expect(config['androidAudioStreamType'], 'music');
    expect(config['androidAudioAttributesUsageType'], 'media');
    expect(config['forceHandleAudioRouting'], isFalse);
  });

  test('camera has a separate budget from each screen sharing mode', () {
    expect(VoiceService.videoLimits(null),
        (edge: 360, fps: 15, bitrate: 480000));
    final profiles = ScreenShareQualityMode.values.map(VoiceService.videoLimits);
    expect(profiles.map((p) => p.edge), [720, 640, 480]);
    expect(profiles.map((p) => p.fps), [18, 24, 30]);
    expect(profiles.map((p) => p.bitrate), [2400000, 1800000, 1400000]);
  });
}

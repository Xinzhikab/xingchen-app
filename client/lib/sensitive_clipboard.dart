import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('xingchen/background_keepalive');

Future<void> copySensitiveText(String text) async {
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  if (!kIsWeb && (ios || defaultTargetPlatform == TargetPlatform.android)) {
    try {
      final copied = await _channel.invokeMethod<bool>('copySensitiveText', {
        'text': text,
      });
      if (copied != true) throw PlatformException(code: 'COPY_FAILED');
      return;
    } on MissingPluginException {
      // Flutter's generic clipboard could sync the invitation via Handoff.
      if (ios) throw PlatformException(code: 'COPY_UNAVAILABLE');
      // Preserve compatibility with older Android hosts.
    }
  }
  await Clipboard.setData(ClipboardData(text: text));
}

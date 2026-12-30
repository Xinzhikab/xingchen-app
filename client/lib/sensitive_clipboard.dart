import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('xingchen/background_keepalive');

Future<void> copySensitiveText(String text) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final copied = await _channel.invokeMethod<bool>('copySensitiveText', {
        'text': text,
      });
      if (copied != true) throw PlatformException(code: 'COPY_FAILED');
      return;
    } on MissingPluginException {
      // Older hosts do not implement the sensitive clipboard method.
    }
  }
  await Clipboard.setData(ClipboardData(text: text));
}

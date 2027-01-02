import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/sensitive_clipboard.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const native = MethodChannel('xingchen/background_keepalive');
  final methods = <String>[];
  setUp(() {
    methods.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      methods.add(call.method);
      return null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('Android 优先使用敏感剪贴板且只写一次', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      methods.add(call.method);
      return call.arguments['text'] == 'sample';
    });
    await copySensitiveText('sample');
    expect(methods, ['copySensitiveText']);
  });

  test('原生写入失败不降级到普通剪贴板', () async {
    messenger.setMockMethodCallHandler(native, (_) async => false);
    await expectLater(
      copySensitiveText('sample'),
      throwsA(isA<PlatformException>()),
    );
    expect(methods, isEmpty);
  });

  test('旧 Android 宿主和桌面平台使用系统剪贴板', () async {
    await copySensitiveText('sample');
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    messenger.setMockMethodCallHandler(native, (_) async => false);
    await copySensitiveText('sample');
    expect(methods, ['Clipboard.setData', 'Clipboard.setData']);
  });
}

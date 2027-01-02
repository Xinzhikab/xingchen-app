import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

class WebViewFeatureService {
  WebViewFeatureService._();

  static bool? _isDocumentStartScriptSupported;
  static Future<void>? _initializing;

  static Future<void> initialize() {
    if (_isDocumentStartScriptSupported != null) return Future<void>.value();
    return _initializing ??= _initialize().whenComplete(() => _initializing = null);
  }

  static Future<void> _initialize() async {
    if (!Platform.isAndroid) {
      _isDocumentStartScriptSupported = false;
      return;
    }
    try {
      _isDocumentStartScriptSupported = await PlatformWebViewFeature.static()
          .isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT);
    } catch (_) {
      // Older WebViews can still use the legacy parser.
      _isDocumentStartScriptSupported = false;
    }
  }

  static bool get isDocumentStartScriptSupported =>
      _isDocumentStartScriptSupported ?? false;
}

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../auth_service.dart' show NetworkLogController;
import '../kazumi/utils/async_serial_queue.dart';

/// Android's plugin incognito switch deletes every webview's cookies. iOS's
/// CookieManager reads only the default store. Use targeted cleanup instead;
/// never erase another provider's login or seed the webview from the vault.
class DouyinWebCookies {
  static final _queue = AsyncSerialQueue();
  static Future<void> clear() => _queue.run(_clearCookies);
  static Future<void> _clearCookies() async {
    final manager = CookieManager.instance();
    for (final host in [
      'www.douyin.com',
      'live.douyin.com',
      'www.iesdouyin.com',
    ]) {
      final url = WebUri('https://$host/');
      final cookies = await manager.getCookies(url: url);
      for (final cookie in cookies) {
        final root = host.endsWith('.iesdouyin.com')
            ? 'iesdouyin.com'
            : 'douyin.com';
        for (final domain in <String?>{
          cookie.domain,
          host,
          '.$host',
          root,
          '.$root',
        }) {
          await manager.deleteCookie(
            url: url,
            name: cookie.name,
            domain: domain,
            path: cookie.path ?? '/',
          );
        }
      }
      if ((await manager.getCookies(url: url)).isNotEmpty) {
        throw StateError('抖音网页登录资料未能清理');
      }
    }
  }

  static Future<void> clearOnExit([InAppWebViewController? controller]) =>
      _queue.run(() async {
        try {
          await controller?.stopLoading();
        } catch (_) {
          /* Already disposed. */
        }
        try {
          await _clearCookies();
        } catch (_) {
          NetworkLogController.instance.addFailure(
            '抖音网页登录 · 清理',
            const FormatException(),
          );
        }
      });
}

import 'package:flutter/services.dart';

import 'source_v2.dart';
import 'bilibili_source.dart';

enum OfficialContentOpenStatus {
  opened,
  unsupported,
  denied,
  failed,
  cancelled,
}

class OfficialContentOpenResult {
  const OfficialContentOpenResult(this.status, this.message);
  final OfficialContentOpenStatus status;
  final String message;
}

typedef OfficialContentDeviceAdapter = Future<bool> Function(
  SourceAppAuthorization content,
);

/// 用户明确点击后才调用。适配器负责本设备官方入口和设备端授权，
/// 只接收公开内容 ID，不接收源站 URL、请求头、Cookie 或平台媒体流。
class OfficialContentOpener {
  OfficialContentOpener({
    Map<String, OfficialContentDeviceAdapter> adapters = const {},
  }) : _adapters = Map.unmodifiable(adapters);

  /// 仅由用户在当前房间的官方打开按钮触发。
  /// 地址完全由固定路由与公开 ID 构造，通道不接受上游 URL。
  factory OfficialContentOpener.forDevice() {
    const channel = MethodChannel('top.syncwe.sw_app/update');

    Future<bool> openPage(String url) async =>
        await channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;

    return OfficialContentOpener(adapters: {
      'bilibili-app': (content) async {
        final video = BilibiliSource.fromId(content.contentId);
        if (video == null) return false;
        return openPage(video.officialUrl);
      },
      'douyin-feed': (content) async {
        if (!RegExp(r'^[0-9]{1,100}$').hasMatch(content.contentId)) {
          return false;
        }
        return openPage('https://www.douyin.com/video/${content.contentId}');
      },
    });
  }

  final Map<String, OfficialContentDeviceAdapter> _adapters;
  int _generation = 0;
  int get roomGeneration => _generation;
  void invalidateRoom() => _generation++;

  Future<OfficialContentOpenResult> open(
    SourceAppAuthorization content, {
    required int roomGeneration,
  }) async {
    const cancelled = OfficialContentOpenResult(
      OfficialContentOpenStatus.cancelled,
      '房间身份已变化，请重新选择内容',
    );
    if (roomGeneration != _generation) return cancelled;
    final validMode = content.feed
        ? content.provider == 'douyin-feed'
        : const {'bilibili-app', 'hongguo-app'}.contains(content.provider);
    if (!validMode ||
        !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(content.contentId)) {
      return const OfficialContentOpenResult(
        OfficialContentOpenStatus.denied,
        '无法识别官方内容标识，请重新选择',
      );
    }
    final adapter = _adapters[content.provider];
    if (adapter == null) {
      return const OfficialContentOpenResult(
        OfficialContentOpenStatus.unsupported,
        '此设备尚未接入官方打开方式，请在官方应用中搜索内容 ID',
      );
    }
    try {
      final opened = await adapter(content);
      if (roomGeneration != _generation) return cancelled;
      return OfficialContentOpenResult(
        opened
            ? OfficialContentOpenStatus.opened
            : OfficialContentOpenStatus.failed,
        opened ? '已请求官方入口打开，请在页面或应用中确认播放与授权' : '官方入口打开失败，请在官方应用中搜索内容 ID 后重试',
      );
    } catch (_) {
      if (roomGeneration != _generation) return cancelled;
      return const OfficialContentOpenResult(
        OfficialContentOpenStatus.failed,
        '官方入口打开失败，请在官方应用中搜索内容 ID 后重试',
      );
    }
  }
}

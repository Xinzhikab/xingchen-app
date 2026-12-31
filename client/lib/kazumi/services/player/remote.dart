import 'dart:async';

import 'package:dlna_dart/dlna.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';

class RemotePlay {
  RemotePlay({DLNAManager Function()? createManager})
    : _createManager = createManager ?? DLNAManager.new;
  final DLNAManager Function() _createManager;
  bool _showing = false;

  Future<void> castVideo(
    String video, {
    required String title,
    BuildContext? context,
  }) async {
    final host =
        context ??
        rootNavigatorKey.currentContext ??
        KazumiDialog.observer.navigator?.context;
    if (host == null || !host.mounted || _showing) return;
    final searcher = _createManager();
    _showing = true;
    StreamSubscription<Map<String, DLNADevice>>? subscription;
    try {
      final dlna = await searcher.start();
      if (!host.mounted) return;
      var devices = <DLNADevice>[];
      var casting = false;
      await PlayerSheet.cast.show<void>(
        host,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) {
            bool active() =>
                context.mounted && ModalRoute.of(context)?.isCurrent == true;
            void close() => KazumiDialog.dismiss(context: context);
            void search() {
              if (!active() || subscription != null) return;
              subscription = dlna.devices.stream.listen((results) {
                if (!context.mounted) return;
                setState(
                  () => devices = results.values
                      .where(_supportsAVTransport)
                      .toList(),
                );
              });
              setState(
                () => devices = dlna.deviceList.values
                    .where(_supportsAVTransport)
                    .toList(),
              );
            }

            Future<void> cast(DLNADevice device) async {
              if (casting || !active()) return;
              setState(() => casting = true);
              try {
                KazumiDialog.showToast(
                  message: '尝试投屏至 ${device.info.friendlyName}',
                );
                await device.setUrl(video, title: title);
                if (active()) await device.play();
              } catch (_) {
                KazumiLogger().e('RemotePlay: failed to cast to device');
                if (active()) {
                  KazumiDialog.showToast(message: '投屏失败，请重新搜索或切换设备');
                }
              } finally {
                if (context.mounted) setState(() => casting = false);
              }
            }

            return PlayerSheetBody(
              header: MaterialBottomSheetHeader(title: '远程投屏', onClose: close),
              children: [
                ContentSection.group(
                  title: '可用设备',
                  children: [
                    if (devices.isEmpty)
                      ListTile(
                        title: Text(
                          subscription == null ? '搜索同一网络中的设备' : '正在搜索设备…',
                        ),
                      ),
                    for (final device in devices)
                      ListTile(
                        leading: _deviceUPnPIcon(
                          _deviceTypeName(device.info.deviceType),
                        ),
                        title: Text(device.info.friendlyName),
                        subtitle: Text(_deviceTypeName(device.info.deviceType)),
                        onTap: casting ? null : () => cast(device),
                      ),
                  ],
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(onPressed: close, child: const Text('退出')),
                    FilledButton(
                      onPressed: subscription == null ? search : null,
                      child: const Text('搜索'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      );
    } finally {
      try {
        // Detach the listener first. Socket shutdown must not wait on the
        // stream's asynchronous cleanup (which may itself need stop()).
        unawaited(
          subscription?.cancel().catchError((Object _) {
            KazumiLogger().e('RemotePlay: device subscription cleanup failed');
          }),
        );
      } finally {
        _showing = false;
        searcher.stop();
      }
    }
  }

  // DLNADevice.controlURL resolves every cast request through this service.
  bool _supportsAVTransport(DLNADevice device) {
    return device.info.serviceList.any(
      (service) => '${service['serviceId']}'.contains('AVTransport'),
    );
  }

  String _deviceTypeName(String deviceType) {
    final parts = deviceType.split(':');
    return parts.length > 3 ? parts[3] : deviceType;
  }

  Icon _deviceUPnPIcon(String deviceType) {
    switch (deviceType) {
      case 'MediaRenderer':
        return const Icon(Icons.cast_connected);
      case 'MediaServer':
        return const Icon(Icons.cast_connected);
      case 'InternetGatewayDevice':
        return const Icon(Icons.router);
      case 'BasicDevice':
        return const Icon(Icons.device_hub);
      case 'DimmableLight':
        return const Icon(Icons.lightbulb);
      case 'WLANAccessPoint':
        return const Icon(Icons.lan);
      case 'WLANConnectionDevice':
        return const Icon(Icons.wifi_tethering);
      case 'Printer':
        return const Icon(Icons.print);
      case 'Scanner':
        return const Icon(Icons.scanner);
      case 'DigitalSecurityCamera':
        return const Icon(Icons.camera_enhance_outlined);
      default:
        return const Icon(Icons.question_mark);
    }
  }
}

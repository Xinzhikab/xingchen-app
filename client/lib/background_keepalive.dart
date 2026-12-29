import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Bridges a signed-in room session to Android without prompting for privileges.
class BackgroundKeepAlive with WidgetsBindingObserver {
  BackgroundKeepAlive(this._channel);

  factory BackgroundKeepAlive.platform() => BackgroundKeepAlive(
    Platform.isAndroid
        ? const MethodChannel('xingchen/background_keepalive')
        : null,
  );

  final MethodChannel? _channel;
  void Function(bool)? _onForeground;
  void Function(bool)? _onNetwork;
  bool? _networkAvailable;
  bool? get networkAvailable => _networkAvailable;
  bool _foreground = true;
  bool get foreground => _foreground;

  void observe({
    required void Function(bool) onForeground,
    required void Function(bool) onNetwork,
  }) {
    if (_onForeground != null) return;
    _onForeground = onForeground;
    _onNetwork = onNetwork;
    if (_channel == null) return;
    final binding = WidgetsBinding.instance;
    _foreground = switch (binding.lifecycleState) {
      AppLifecycleState.paused ||
      AppLifecycleState.hidden ||
      AppLifecycleState.detached => false,
      _ => true,
    };
    binding.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'networkChanged' && call.arguments is bool) {
        final available = call.arguments as bool;
        final previous = _networkAvailable;
        _networkAvailable = available;
        // The first online snapshot doesn't mean a freshly opened socket moved.
        if (previous != null || !available) _onNetwork?.call(available);
      }
    });
    unawaited(_request('watchNetwork'));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = switch (state) {
      AppLifecycleState.resumed => true,
      AppLifecycleState.paused ||
      AppLifecycleState.hidden ||
      AppLifecycleState.detached => false,
      _ => foreground,
    };
    if (foreground == next) return;
    _foreground = next;
    _onForeground?.call(next);
  }

  Future<bool?> start() async {
    if (_channel == null || !foreground || _onForeground == null) return null;
    return _request('start');
  }

  Future<void> stop() async {
    final stopNative = _channel != null && _onForeground != null;
    if (stopNative) {
      WidgetsBinding.instance.removeObserver(this);
      _channel.setMethodCallHandler(null);
    }
    _onForeground = null;
    _onNetwork = null;
    _networkAvailable = null;
    _foreground = true;
    if (stopNative) await _request('stop');
  }

  /// Null means the platform couldn't provide a battery exemption status.
  Future<bool?> isIgnoringBatteryOptimizations() =>
      _request('isIgnoringBatteryOptimizations');

  Future<bool> openBatteryOptimizationSettings() async =>
      await _request('openBatteryOptimizationSettings') ?? false;

  Future<bool> openAppSettings() async =>
      await _request('openAppSettings') ?? false;

  Future<bool?> _request(String method, [Object? arguments]) async {
    final channel = _channel;
    if (channel == null) return null;
    try {
      return await channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return null;
    }
  }
}

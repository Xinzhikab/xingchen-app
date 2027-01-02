import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'auth_service.dart' show NetworkLogController, NetworkLogLevel;

@immutable
class KeepAliveStatus {
  const KeepAliveStatus({
    this.serviceRunning = false,
    this.promoted = false,
    this.notificationsEnabled,
    this.ignoringBatteryOptimizations,
    this.lastFailure,
    this.userPaused = false,
  });

  final bool serviceRunning;
  final bool promoted;
  final bool? notificationsEnabled;
  final bool? ignoringBatteryOptimizations;
  final String? lastFailure;
  final bool userPaused;
  bool get active => serviceRunning && promoted && !userPaused;
}

/// Bridges a signed-in room session to Android without prompting for privileges.
class BackgroundKeepAlive with WidgetsBindingObserver {
  BackgroundKeepAlive(this._channel, {bool observeLifecycle = false})
    : _observeLifecycle = observeLifecycle || _channel != null;

  // AuthService and the settings page must share one channel handler.
  factory BackgroundKeepAlive.platform() => _platform;
  static final _platform = BackgroundKeepAlive(
    Platform.isAndroid
        ? const MethodChannel('xingchen/background_keepalive')
        : null,
    observeLifecycle: Platform.isIOS,
  );

  final MethodChannel? _channel;
  final bool _observeLifecycle;
  bool get supported => _channel != null;
  final status = ValueNotifier(const KeepAliveStatus());
  int _session = 0;
  int _revision = 0;
  bool _checkedExit = false;
  bool _pausing = false;
  static const _failures = {
    'backgroundStartRestricted',
    'securityException',
    'serviceError',
    'timeout',
  };
  static const _exitReasons = {
    'REASON_LOW_MEMORY',
    'REASON_USER_REQUESTED',
    'REASON_USER_STOPPED',
    'REASON_CRASH',
    'REASON_CRASH_NATIVE',
    'REASON_ANR',
    'REASON_SIGNALED',
    'REASON_EXCESSIVE_RESOURCE_USAGE',
    'REASON_PERMISSION_CHANGE',
    'REASON_EXIT_SELF',
    'REASON_INITIALIZATION_FAILURE',
    'REASON_DEPENDENCY_DIED',
    'REASON_PACKAGE_UPDATED',
    'REASON_PACKAGE_STATE_CHANGE',
    'REASON_OTHER',
    'REASON_UNKNOWN',
  };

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
    if (!_observeLifecycle) return;
    final binding = WidgetsBinding.instance;
    _foreground = switch (binding.lifecycleState) {
      AppLifecycleState.paused ||
      AppLifecycleState.hidden ||
      AppLifecycleState.detached => false,
      _ => true,
    };
    binding.addObserver(this);
    // iOS needs room presence and reconnect on resume, without an Android service.
    if (_channel == null) return;
    final session = ++_session;
    _channel.setMethodCallHandler((call) async {
      if (session != _session) return;
      if (call.method == 'stateChanged') _apply(call.arguments);
      if (call.method == 'networkChanged' && call.arguments is bool) {
        final available = call.arguments as bool;
        final previous = _networkAvailable;
        _networkAvailable = available;
        // The first online snapshot doesn't mean a freshly opened socket moved.
        if (previous != null || !available) _onNetwork?.call(available);
      }
    });
    unawaited(_request<bool>('watchNetwork'));
    unawaited(refresh());
    if (!_checkedExit) {
      _checkedExit = true;
      unawaited(_readLastExit(session));
    }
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
    if (state == AppLifecycleState.resumed && _onForeground != null) {
      // Dismissing the notification shade can produce inactive → resumed.
      // Only a real return from the background may undo a manual pause.
      if (!foreground && status.value.userPaused) {
        unawaited(_request<bool>('resume'));
      }
      unawaited(refresh());
    }
    if (foreground == next) return;
    _foreground = next;
    _onForeground?.call(next);
  }

  Future<bool?> start() async {
    if (_channel == null || !foreground || _onForeground == null) return null;
    if (_pausing || status.value.userPaused) return null;
    return _request<bool>('start');
  }

  Future<bool> setEnabled(bool enabled) async {
    if (_onForeground == null || !foreground || _pausing) return false;
    final session = _session;
    if (!enabled) _pausing = true;
    try {
      final result = await _request<bool>(enabled ? 'resume' : 'pause');
      if (session != _session) return false;
      await refresh();
      return result == true;
    } finally {
      if (session == _session) _pausing = false;
    }
  }

  Future<void> refresh() async {
    if (_onForeground == null) return;
    final revision = ++_revision;
    final data = await _request<Object>('getStatus');
    // A service event, newer read or logout supersedes this snapshot.
    if (revision == _revision) _apply(data);
  }

  void _apply(Object? data) {
    if (data is! Map || data['running'] is! bool || data['promoted'] is! bool) {
      return;
    }
    _revision++;
    final previous = status.value;
    final failure = data['lastFailure'];
    bool? flag(String key) => data[key] is bool ? data[key] as bool : null;
    final current = KeepAliveStatus(
      serviceRunning: data['running'] == true,
      promoted: data['promoted'] == true,
      userPaused: data['userPaused'] == true,
      notificationsEnabled: flag('notificationsEnabled'),
      ignoringBatteryOptimizations: flag('ignoringBatteryOptimizations'),
      lastFailure: failure is String && _failures.contains(failure)
          ? failure
          : null,
    );
    status.value = current;
    final log = NetworkLogController.instance;
    if (current.userPaused && !previous.userPaused) {
      log.add('用户手动暂停后台保活，保留登录状态');
    } else if (current.active && !previous.active) {
      log.add('后台保活服务已提升为前台服务', level: NetworkLogLevel.success);
    } else if (current.lastFailure != null &&
        current.lastFailure != previous.lastFailure) {
      log.add(
        '后台保活服务失败 · ${current.lastFailure}',
        level: NetworkLogLevel.warning,
      );
    }
    if (current.notificationsEnabled != previous.notificationsEnabled ||
        current.ignoringBatteryOptimizations !=
            previous.ignoringBatteryOptimizations) {
      String label(bool? flag) => flag == null
          ? '未知'
          : flag
          ? '已开启'
          : '未开启';
      log.add(
        '系统通知${label(current.notificationsEnabled)} · 电池优化豁免${label(current.ignoringBatteryOptimizations)}',
      );
    }
  }

  Future<void> _readLastExit(int session) async {
    final reason = await _request<Object>('lastExitReason');
    if (session != _session || !_exitReasons.contains(reason)) return;
    NetworkLogController.instance.add(
      '上次进程退出 · $reason',
      level: switch (reason) {
        'REASON_LOW_MEMORY' ||
        'REASON_CRASH' ||
        'REASON_CRASH_NATIVE' ||
        'REASON_ANR' ||
        'REASON_EXCESSIVE_RESOURCE_USAGE' => NetworkLogLevel.warning,
        _ => NetworkLogLevel.info,
      },
    );
  }

  Future<void> stop() async {
    _session++;
    _revision++;
    _pausing = false;
    status.value = const KeepAliveStatus();
    final stopNative = _channel != null && _onForeground != null;
    if (_observeLifecycle && _onForeground != null) {
      WidgetsBinding.instance.removeObserver(this);
      _channel?.setMethodCallHandler(null);
    }
    _onForeground = null;
    _onNetwork = null;
    _networkAvailable = null;
    _foreground = true;
    if (stopNative) await _request<bool>('stop');
  }

  /// Null means the platform couldn't provide a battery exemption status.
  Future<bool?> isIgnoringBatteryOptimizations() =>
      _request<bool>('isIgnoringBatteryOptimizations');

  Future<bool> openNotificationSettings() async =>
      await _request<bool>('openNotificationSettings') ?? false;

  Future<bool> openBatteryOptimizationSettings() async =>
      await _request<bool>('openBatteryOptimizationSettings') ?? false;

  Future<bool> openAppSettings() async =>
      await _request<bool>('openAppSettings') ?? false;

  Future<T?> _request<T>(String method) async {
    final channel = _channel;
    if (channel == null) return null;
    try {
      return await channel.invokeMethod<T>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

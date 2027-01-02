import 'dart:async';
import 'dart:io';

import '../auth_service.dart';
import 'network_source_diagnostics.dart';
import '../room.dart';

import 'package:material_ui/material_ui.dart';

import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_widgets.dart';
import '../ui/liquid_glass/controls.dart';
import '../ui/liquid_glass/surfaces.dart';
import 'network_source_store.dart';

/// Capture once per route/operation; A → B → A and deleted groups stay stale.
class NetworkGroupSession {
  NetworkGroupSession(this.controller, this.groupId, {this.isAccountCurrent})
    : generation = controller.accountGeneration,
      accountScope = controller.accountScope;
  final NetworkSourceController controller;
  final String groupId;
  final int generation;
  final String? accountScope;
  final bool Function()? isAccountCurrent;
  bool get current =>
      accountScope != null &&
      generation == controller.accountGeneration &&
      accountScope == controller.accountScope &&
      !controller.isLoading &&
      controller.groupById(groupId) != null &&
      (isAccountCurrent?.call() ?? true);
}

class NetworkSourceScaffold extends StatelessWidget {
  const NetworkSourceScaffold({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => ThemePackBackground(
    slot: ThemeAssetSlot.otherBg,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w600),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: actions,
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class NetworkSourcePanel extends StatelessWidget {
  const NetworkSourcePanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      GlassSurface(radius: 20, child: GlassPanelTint(radius: 20, child: child));
}

class NetworkSourceNotice extends StatelessWidget {
  const NetworkSourceNotice(
    this.message, {
    super.key,
    this.error = false,
    this.empty = false,
  });
  final String message;
  final bool error;
  final bool empty;
  @override
  Widget build(BuildContext context) {
    final text = Text(
      message,
      style: TextStyle(
        color: error
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: empty
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ThemePackEmptyIllustration(fallback: SizedBox.shrink()),
                text,
              ],
            )
          : text,
    );
  }
}

const networkSourceUnavailable = Center(
  child: Padding(
    padding: EdgeInsets.all(24),
    child: Text('分组已删除或账号已切换，请返回片源页重新打开'),
  ),
);

void networkSourceMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

bool networkSourceAccountMatches(
  NetworkSourceController store,
  AuthService? auth,
  Room? room,
) {
  if (auth == null) return true;
  if (!store.isRoomBound) return auth.accountScope == store.accountScope;
  return room != null &&
      store.isBoundTo(auth.cacheScope(room), room.id, room.data['generation']);
}

String networkSourceErrorMessage(Object error) {
  final code = error is NetworkGroupsException
      ? error.code
      : error is SourceFailure
      ? error.code
      : null;
  if (code == null) {
    if (error is FormatException) {
      return safeNetworkImportMessage(error.message);
    }
    final failure = networkSourceFailure(error);
    if (error is IOException ||
        error is TimeoutException ||
        {
          'timeout',
          'dns',
          'connection',
          'certificate',
          'http',
        }.contains(failure.code)) {
      return failure.message;
    }
  }
  return switch (code) {
    'LIMIT_REACHED' => '分组或规则数量已达上限',
    'INVALID_INPUT' => '规则格式或参数无效，请检查后重试',
    'PAYLOAD_TOO_LARGE' => '导入数据过大，请分批导入',
    'FORBIDDEN' => '需房主或管理员权限',
    'NOT_ALLOWED' => '当前房间不允许此操作，请联系房主',
    'NOT_CONNECTED' || 'STALE_REQUEST' => '房间或账号已变化，请返回片源页重试',
    _ => '操作失败，请检查网络后重试',
  };
}

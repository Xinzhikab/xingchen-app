import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../session.dart';
import '../library_upload.dart';
import '../live_service.dart';
import '../widgets.dart';
import 'tmdb_key.dart';
import 'quickwin_routes.dart';

class MetadataSettings extends StatefulWidget {
  const MetadataSettings({super.key});
  @override
  State<MetadataSettings> createState() => _MetadataSettingsState();
}

class _MetadataSettingsState extends State<MetadataSettings> {
  final s = AppSession.I, input = TextEditingController();
  late final Object scope;
  late final LibraryCall call;
  bool busy = false;
  String? message;
  bool get valid =>
      mounted &&
      s.connected &&
      s.isRoomOwner &&
      s.sourceV2Enabled &&
      scope == (currentQuickwinScope(s), s.roomMembershipEpoch);
  @override
  void initState() {
    super.initState();
    scope = (currentQuickwinScope(s), s.roomMembershipEpoch);
    call = s.tmdbKeyAccess();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> test() async {
    if (!valid || busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await lookupTmdb(call, 'movie', query: 'Test');
      message = '服务器已连通 TMDB，已保存的凭据可用';
    } on TmdbFailure catch (e) {
      message = e.message;
    } catch (_) {
      message = '测试失败，请稍后重试';
    } finally {
      if (valid) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('元数据服务')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          AppGroupedSection(
            title: '本房 TMDB',
            children: [
              if (valid)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TmdbKeyField(
                        controller: input,
                        call: call,
                        busy: busy,
                        valid: () => valid,
                      ),
                      TextButton.icon(
                        onPressed: busy ? null : test,
                        icon: const Icon(Icons.network_check),
                        label: const Text('测试已保存的凭据'),
                      ),
                      const Text('通过房间服务器搜索固定词 Test，不会修改片库。'),
                      if (message != null) Text(message!),
                    ],
                  ),
                )
              else
                const ListTile(title: Text('请连接原房间，由房主管理凭据')),
            ],
          ),
          const SizedBox(height: 20),
          AppGroupedSection(
            title: '资料来源',
            children: [
              const ListTile(
                title: Text('影视 · TMDB'),
                subtitle: Text('优先简体中文，其次繁体中文、英文'),
              ),
              ListTile(
                title: const Text('动漫 · Bangumi / AniList'),
                subtitle: Text(
                  s.roomState['capabilities']?['libraryMetadata'] == true
                      ? '按年份、类型、片名关联，补充空缺字段'
                      : '当前房间服务器尚未开放关联',
                ),
              ),
              const ListTile(
                title: Text('服务端图片缓存'),
                subtitle: Text('海报 500 px · 背景 780 px · 7 天过期'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class ThirdPartyAccounts extends StatefulWidget {
  const ThirdPartyAccounts({super.key});
  @override
  State<ThirdPartyAccounts> createState() => _AccountsState();
}

class _AccountsState extends State<ThirdPartyAccounts> {
  final service = LiveService.I;
  final scope = LiveService.profileScope();
  String? message;
  QrImage? qr;
  bool busy = false;
  int run = 0;
  bool get active => mounted && scope == LiveService.profileScope();
  @override
  void initState() {
    super.initState();
    task(service.loadAccounts);
  }

  Future<void> task(Future<void> Function() action) async {
    if (busy || !active) return;
    setState(() {
      message = null;
      busy = true;
    });
    try {
      await action();
    } catch (_) {
      message = '无法使用本机安全存储或登录服务，请稍后重试';
    } finally {
      if (active) setState(() => busy = false);
    }
  }

  Future<void> login() async {
    final id = ++run;
    bool valid() => active && id == run;
    final result = await service.startBiliQrLogin();
    if (!valid()) return;
    final uri = Uri.tryParse(result.url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'bilibili.com' || uri.host.endsWith('.bilibili.com')) ||
        uri.userInfo.isNotEmpty ||
        result.qrcodeKey.isEmpty) {
      message = '二维码暂不可用';
      return;
    }
    setState(
      () => qr = QrImage(QrCode(payload: QrPayload.fromString(result.url))),
    );
    try {
      for (int i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!valid()) return;
        final status = await service.pollBiliQrLogin(
          result.qrcodeKey,
          valid: valid,
        );
        if (!valid()) return;
        if (status.done) {
          message = '已登录哔哩哔哩';
          return;
        }
        if (status.code == 86038 || status.code < 0) break;
      }
      message = '登录未完成，请重新获取二维码';
    } finally {
      if (valid()) qr = null;
    }
  }

  Future<void> clear(bool bili) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('清除本机登录状态？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (ok == true && active) {
      await service.saveCookies(
        bilibili: bili ? '' : null,
        douyin: bili ? null : '',
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppSession.I,
    builder: (_, _) => Scaffold(
      appBar: AppBar(title: const Text('第三方账号')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          if (!active || scope.isEmpty)
            const Text('请先登录星辰，再打开第三方账号')
          else if (!Platform.isAndroid)
            const Text('当前设备未接入安全存储，可使用游客模式')
          else ...[
            AppGroupedSection(
              title: '仅本机使用',
              children: [
                ListTile(
                  title: const Text('哔哩哔哩'),
                  subtitle: Text(
                    service.biliCookie.isEmpty ? '游客模式' : '本机已保存登录状态',
                  ),
                  trailing: TextButton(
                    onPressed: busy
                        ? null
                        : () => task(
                            service.biliCookie.isEmpty
                                ? login
                                : () => clear(true),
                          ),
                    child: Text(service.biliCookie.isEmpty ? '扫码登录' : '退出'),
                  ),
                ),
                ListTile(
                  title: const Text('抖音直播'),
                  subtitle: Text(
                    service.douyinCookie.isEmpty ? '游客模式' : '本机已保存登录状态',
                  ),
                  trailing: service.douyinCookie.isEmpty
                      ? null
                      : TextButton(
                          onPressed: busy
                              ? null
                              : () => task(() => clear(false)),
                          child: const Text('退出'),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (qr != null) ...[
              const Text('请使用哔哩哔哩客户端扫码确认', textAlign: TextAlign.center),
              Center(
                child: CustomPaint(
                  size: const Size.square(232),
                  painter: _Qr(qr!),
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  run++;
                  qr = null;
                }),
                child: const Text('取消登录'),
              ),
            ] else if (busy)
              const LinearProgressIndicator(),
            if (message != null) Text(message!),
            const Text('第三方登录状态仅在本机加密保存，按星辰账号隔离。使用时如提示失效，请重新登录。'),
          ],
        ],
      ),
    ),
  );
}

class _Qr extends CustomPainter {
  _Qr(this.image);
  final QrImage image;
  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount, step = size.width / (n + 8);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final ink = Paint()
      ..isAntiAlias = false
      ..color = Colors.black;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * step, (y + 4) * step, step, step),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Qr old) => image != old.image;
}

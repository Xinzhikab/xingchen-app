import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.onConnected,
    this.connectFn,
  });

  final VoidCallback onConnected;

  /// 可选连接回调（用于单测注入，默认走 `AppSession.I.connectServer`）
  final Future<bool> Function(String rawUrl)? connectFn;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final TextEditingController _ctrl = TextEditingController(
    text: AppSession.I.recents.isNotEmpty
        ? AppSession.I.recents.first
        : '192.168.5.20:20311',
  );
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    AppSession.I.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppSession.I.removeListener(_onSessionChanged);
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _connect([String? value]) async {
    if (_busy) return;
    if (value != null) _ctrl.text = value;
    setState(() {
      _busy = true;
      _err = null;
    });
    var ok = false;
    try {
      final fn = widget.connectFn ?? AppSession.I.connectServer;
      ok = await fn(_ctrl.text);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _err = e.toString();
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _err = ok ? null : AppSession.I.lastError;
    });
    if (ok) widget.onConnected();
  }

  @override
  Widget build(BuildContext context) {
    final recents = AppSession.I.recents;
    final statusText = AppSession.I.status.trim();
    return Scaffold(
      backgroundColor: P.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(P.pageH, 28, P.pageH, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 品牌：上重下轻，标题顶到左边界
              const Wordmark(size: 32),
              const SizedBox(height: 34),
              Text('把你的放映厅\n装进手机', style: T2.pageTitle.copyWith(fontSize: 30, height: 1.24)),
              const SizedBox(height: 10),
              Text('填服务器地址，直接连你自己 NAS 上的 SyncWatch',
                  style: T2.muted.copyWith(height: 1.5)),
              const SizedBox(height: 56),
              AppSquircleCard(
                radius: P.rCardLg,
                elevated: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TicketField(
                      controller: _ctrl,
                      hint: '192.168.5.20:20311',
                      label: '服务器地址',
                      keyboard: TextInputType.url,
                      icon: Icons.dns_outlined,
                      onSubmitted: _busy ? null : (v) => _connect(v),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: PillButton(
                        label: '连接',
                        height: 54,
                        fontSize: 16.5,
                        loading: _busy,
                        onTap: _busy ? null : () => _connect(),
                      ),
                    ),
                  ],
                ),
              ),
              if (_busy && statusText.isNotEmpty) ...[
                const SizedBox(height: 14),
                Center(
                  child: AppGlassPill(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Text(
                      statusText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: t(12.5,
                          w: FontWeight.w500, color: P.ink2, height: 1.4),
                    ),
                  ),
                ),
              ] else if (_err != null) ...[
                const SizedBox(height: 14),
                AppSquircleCard(
                  radius: P.rTile,
                  color: P.errorContainer,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline,
                          size: 16, color: P.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_err!,
                            style: t(12.5,
                                w: FontWeight.w500,
                                color: P.onErrorContainer,
                                height: 1.4)),
                      ),
                    ],
                  ),
                ),
              ],
              if (recents.isNotEmpty) ...[
                const SizedBox(height: 26),
                AppGroupedSection(
                  title: '最近连接',
                  radius: P.rCard,
                  dividerIndent: 44,
                  children: [
                    for (final r in recents)
                      AnimatedOpacity(
                        opacity: _busy ? 0.55 : 1.0,
                        duration: const Duration(milliseconds: 160),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: _busy ? null : () => _connect(r),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                              child: Row(
                                children: [
                                  Icon(Icons.history, size: 17, color: P.ink2),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(r,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t(13.5,
                                            w: FontWeight.w600, color: P.ink)),
                                  ),
                                  Icon(Icons.chevron_right,
                                      size: 18, color: P.ink3),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 36),
              Text('支持 http:// 与 https:// · 局域网 IP 或隧道域名',
                  style: t(11.5, w: FontWeight.w500, color: P.ink3, height: 1.5)),
            ],
          ),
        ),
      ),
    );
  }
}

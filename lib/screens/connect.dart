import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.onConnected});
  final VoidCallback onConnected;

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
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _connect([String? value]) async {
    if (value != null) _ctrl.text = value;
    setState(() {
      _busy = true;
      _err = null;
    });
    final ok = await AppSession.I.connectServer(_ctrl.text);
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
              const SizedBox(height: 96), // 下沉：非对称留白
              TicketField(
                controller: _ctrl,
                hint: '192.168.5.20:20311',
                label: '服务器地址',
                keyboard: TextInputType.url,
                icon: Icons.dns_outlined,
                onSubmitted: (v) => _connect(v),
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
              if (_err != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: P.errorContainer,
                    borderRadius: BorderRadius.circular(P.rTile),
                  ),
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
                const SizedBox(height: 30),
                Text('最近连接', style: t(12.5, w: FontWeight.w700, color: P.ink2, ls: 0.4)),
                const SizedBox(height: 10),
                for (final r in recents)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: P.surface,
                      borderRadius: BorderRadius.circular(P.rCard),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _connect(r),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 13),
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

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

class SiteNoticePanel extends StatefulWidget {
  const SiteNoticePanel({
    super.key,
    required this.server,
    required this.fetch,
    this.hideWhenEmpty = true,
    this.liveNotice,
    this.liveMaintenance,
  });
  final String server;
  final Future<Map<String, dynamic>> Function() fetch;
  final bool hideWhenEmpty;
  final String? liveNotice;
  final bool? liveMaintenance;
  @override
  State<SiteNoticePanel> createState() => SiteNoticePanelState();
}

class SiteNoticePanelState extends State<SiteNoticePanel> {
  Map<String, dynamic>? _data;
  bool _busy = false;
  bool _failed = false;
  int _request = 0;
  bool _expanded = false;
  Future<void> refresh() => _load();
  @override
  void initState() {
    super.initState();
    if (widget.server.isNotEmpty) _load();
  }

  @override
  void didUpdateWidget(covariant SiteNoticePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.server != oldWidget.server) {
      _request++;
      _busy = false;
      _data = null;
      _failed = false;
      _expanded = false;
      if (widget.server.isNotEmpty) _load();
    } else if (widget.liveNotice != oldWidget.liveNotice ||
        widget.liveMaintenance != oldWidget.liveMaintenance) {
      _failed = false;
      if (widget.liveNotice != oldWidget.liveNotice) _expanded = false;
    }
  }

  Future<void> _load() async {
    if (_busy || widget.server.isEmpty) return;
    final request = ++_request;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await widget.fetch();
      if (!mounted || request != _request) return;
      if (result['code'] == 'STALE_REQUEST') return;
      setState(() {
        _data = result['success'] == true ? result : null;
        _failed = result['success'] != true;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.server.isEmpty) return const SizedBox.shrink();
    final notice = widget.liveNotice ?? (_data?['siteNotice'] ?? '').toString();
    final maintenance = widget.liveMaintenance ?? _data?['maintenance'] == true;
    if (widget.hideWhenEmpty && !_failed && notice.isEmpty && !maintenance) {
      return const SizedBox.shrink();
    }
    return AppSquircleCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('站点公告', style: T2.rowTitle)),
              TextButton(
                onPressed: _busy ? null : _load,
                child: Text(_failed ? '重试配置' : '刷新公告'),
              ),
            ],
          ),
          if (_failed) Text('配置暂不可用，请重试', style: T2.caption),
          if (notice.isNotEmpty ||
              !_failed && (_data != null || widget.liveNotice != null))
            Text(
              notice.isEmpty ? '暂无站点公告' : notice,
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
              style: T2.caption,
            ),
          if (notice.isNotEmpty)
            TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(_expanded ? '收起公告' : '展开公告'),
            ),
          if (maintenance)
            Text('站点维护中，普通登录暂不可用；管理员可独立认证解除维护', style: T2.caption),
        ],
      ),
    );
  }
}

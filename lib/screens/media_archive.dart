import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

String _fmtMediaSec(int sec) {
  if (sec <= 0) return '';
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String _fmtIso(String raw) {
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return '';
  final mm = dt.month.toString().padLeft(2, '0');
  final dd = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$mm-$dd $hh:$min';
}

/// 弹出某部影片 / 某一集的弹幕与聊天归档底部弹窗
Future<void> showMediaArchiveSheet(
  BuildContext context, {
  required String fileId,
  required String title,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _MediaArchiveSheet(fileId: fileId, title: title),
  );
}

class _MediaArchiveSheet extends StatefulWidget {
  const _MediaArchiveSheet({required this.fileId, required this.title});

  final String fileId;
  final String title;

  @override
  State<_MediaArchiveSheet> createState() => _MediaArchiveSheetState();
}

class _MediaArchiveSheetState extends State<_MediaArchiveSheet> {
  bool _loading = true;
  String _error = '';
  int _tab = 0; // 0 弹幕 / 1 聊天
  String _resolvedTitle = '';
  List<Map<String, dynamic>> _danmaku = const [];
  List<Map<String, dynamic>> _chat = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    final resp = await AppSession.I.getMediaArchive(fileId: widget.fileId);
    if (!mounted) return;
    if (resp['success'] != true) {
      setState(() {
        _loading = false;
        _error = (resp['error'] ?? resp['message'] ?? '读取归档失败（服务端需升级到最新）')
            .toString();
      });
      return;
    }
    List<Map<String, dynamic>> asList(dynamic v) => v is List
        ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];

    setState(() {
      _loading = false;
      _resolvedTitle = (resp['title'] ?? '').toString().trim();
      _danmaku = asList(resp['danmaku']);
      _chat = asList(resp['chat']);
    });
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.78;
    final list = _tab == 0 ? _danmaku : _chat;
    final headerTitle = widget.title.trim().isNotEmpty
        ? widget.title.trim()
        : (_resolvedTitle.isNotEmpty ? _resolvedTitle : '影片归档');

    return Material(
      color: P.surface,
      shape: P.squircleTop(P.rSheet),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: P.line,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            headerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: T2.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '共 ${_danmaku.length} 条弹幕 · ${_chat.length} 条聊天',
                            style: T2.caption,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppGlassButton(
                      onTap: _loading ? null : _load,
                      icon: Icons.refresh_rounded,
                      size: 38,
                      iconSize: 19,
                      tooltip: '刷新',
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    segments: [
                      ButtonSegment(
                        value: 0,
                        icon: const Icon(Icons.subtitles_outlined, size: 17),
                        label: Text('弹幕 (${_danmaku.length})'),
                      ),
                      ButtonSegment(
                        value: 1,
                        icon: const Icon(Icons.chat_bubble_outline, size: 17),
                        label: Text('聊天 (${_chat.length})'),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (v) => setState(() => _tab = v.first),
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: LoadingBlock(label: '读取归档中…'),
                )
              else if (_error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
                  child: AppSquircleCard(
                    radius: P.rCard,
                    color: P.errorContainer,
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        _error,
                        style: t(13, color: P.onErrorContainer, height: 1.4),
                      ),
                    ),
                  ),
                )
              else if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 44),
                  child: Center(
                    child: Text(
                      _tab == 0 ? '这一集还没有归档弹幕' : '这一集还没有归档聊天',
                      style: T2.caption,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 18),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final m = list[i];
                      final sender =
                          (m['fromName'] ?? m['from'] ?? '匿名').toString();
                      final text = (m['text'] ?? '').toString();
                      final imageName = (m['imageName'] ?? '').toString();
                      final mediaSec = (m['mediaTime'] as num?)?.toInt() ?? 0;
                      final posStr = _fmtMediaSec(mediaSec);
                      final timeStr = _fmtIso((m['timestamp'] ?? '').toString());
                      final shown = text.isNotEmpty
                          ? text
                          : (imageName.isNotEmpty
                              ? '[图片 $imageName]'
                              : '[消息]');

                      return AppSquircleCard(
                        radius: P.rTile,
                        color: P.surfaceHigh,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (posStr.isNotEmpty) ...[
                                  DecoratedBox(
                                    decoration: ShapeDecoration(
                                      color: P.secondaryContainer,
                                      shape: P.squircle(P.rCta),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      child: Text(
                                        posStr,
                                        style: T2.tabular(t(10.5,
                                            w: FontWeight.w700,
                                            color: P.onSecondaryContainer)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Text(
                                    sender,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t(12,
                                        w: FontWeight.w600, color: P.ink2),
                                  ),
                                ),
                                if (timeStr.isNotEmpty)
                                  Text(
                                    timeStr,
                                    style: T2.tabular(t(11, color: P.ink3)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              shown,
                              style: tEmoji(14, color: P.ink, height: 1.4),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 全部已归档影片 / 分集的弹幕与聊天总览页
class MediaArchiveListScreen extends StatefulWidget {
  const MediaArchiveListScreen({super.key});

  @override
  State<MediaArchiveListScreen> createState() => _MediaArchiveListScreenState();
}

class _MediaArchiveListScreenState extends State<MediaArchiveListScreen> {
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    final resp = await AppSession.I.getMediaArchive();
    if (!mounted) return;
    if (resp['success'] != true) {
      setState(() {
        _loading = false;
        _error = (resp['error'] ?? resp['message'] ?? '读取归档列表失败（服务端需升级到最新）')
            .toString();
      });
      return;
    }
    final raw = resp['list'];
    final list = raw is List
        ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    setState(() {
      _loading = false;
      _items = list;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Center(
          child: AppGlassButton(
            onTap: () => Navigator.pop(context),
            icon: Icons.arrow_back_ios_new_rounded,
            size: 38,
            iconSize: 18,
            tooltip: '返回',
          ),
        ),
        title: Text('弹幕与聊天归档', style: T2.titleLarge),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: P.pageH),
            child: Center(
              child: AppGlassButton(
                onTap: _loading ? null : _load,
                icon: Icons.refresh_rounded,
                size: 38,
                iconSize: 19,
                tooltip: '刷新',
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const LoadingBlock(label: '加载归档列表…')
            : _error.isNotEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppSquircleCard(
                            radius: P.rCard,
                            color: P.errorContainer,
                            padding: const EdgeInsets.all(14),
                            child: Text(
                              _error,
                              textAlign: TextAlign.center,
                              style: t(13, color: P.onErrorContainer),
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: _load,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _items.isEmpty
                    ? Center(
                        child: Text(
                          '还没有归档记录\n看完一集后会自动保存当时的弹幕和聊天',
                          textAlign: TextAlign.center,
                          style: T2.caption.copyWith(height: 1.6),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.separated(
                          padding:
                              const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 24),
                          itemCount: _items.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final it = _items[i];
                            final fid = (it['fileId'] ?? '').toString();
                            final storedTitle = (it['title'] ?? '').toString();
                            final resolved = s.nameOfFile(fid);
                            final title = (resolved.isNotEmpty &&
                                    resolved != fid &&
                                    !resolved.startsWith('http'))
                                ? resolved
                                : (storedTitle.isNotEmpty ? storedTitle : fid);
                            final dmCount =
                                (it['danmakuCount'] as num?)?.toInt() ?? 0;
                            final chatCount =
                                (it['chatCount'] as num?)?.toInt() ?? 0;
                            final updated =
                                _fmtIso((it['updatedAt'] ?? '').toString());
                            return AppSquircleCard(
                              radius: P.rCard,
                              elevated: true,
                              padding: const EdgeInsets.all(14),
                              onTap: () => showMediaArchiveSheet(
                                context,
                                fileId: fid,
                                title: title,
                              ),
                              child: Row(
                                children: [
                                  DecoratedBox(
                                    decoration: ShapeDecoration(
                                      color: P.primaryContainer,
                                      shape: P.squircle(P.rChip),
                                    ),
                                    child: SizedBox(
                                      width: 42,
                                      height: 42,
                                      child: Icon(Icons.forum_outlined,
                                          size: 20,
                                          color: P.onPrimaryContainer),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: T2.rowTitle,
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            _countChip('弹幕 $dmCount'),
                                            _countChip('聊天 $chatCount'),
                                            if (updated.isNotEmpty)
                                              Text(
                                                updated,
                                                style: T2.tabular(
                                                    t(11, color: P.ink3)),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(Icons.chevron_right_rounded,
                                      size: 20, color: P.ink3),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
      ),
    );
  }

  Widget _countChip(String label) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: P.secondaryContainer,
        shape: P.squircle(P.rCta),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          label,
          style: T2.labelSmall.copyWith(color: P.onSecondaryContainer),
        ),
      ),
    );
  }
}

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../collection_cover.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../theme_pack/theme_pack_widgets.dart';
import 'douyin_account.dart';
import 'douyin_auth.dart';
import 'douyin_favorite_page.dart';
import 'douyin_favorite_store.dart';
import 'douyin_models.dart';
import 'douyin_parser.dart';
import 'douyin_service.dart';
import 'douyin_web_parse_page.dart';

/// The integration owns the service and selection callback. Nothing here
/// contacts a room server or serializes the local account credential.
class DouyinWatchPage extends StatefulWidget {
  const DouyinWatchPage({
    super.key,
    this.auth,
    required this.service,
    required this.onSelectVideo,
    this.canSelect = true,
  });
  final DouyinAuth? auth;
  final DouyinService service;
  final ValueChanged<DouyinSelectionResult> onSelectVideo;
  final bool canSelect;
  @override
  State<DouyinWatchPage> createState() => _DouyinWatchPageState();
}

class _DouyinWatchPageState extends State<DouyinWatchPage> {
  final _input = TextEditingController();
  final _store = DouyinFavoriteStore.instance;
  late int _session;
  late int? _generation;
  int _request = 0;
  bool _busy = false, _retired = false;
  String? _error, _fallbackId;
  DouyinVideoDetail? _detail;
  DouyinPlaySource? _source;
  List<DouyinSearchResult>? _results;
  @override
  void initState() {
    super.initState();
    _session = _store.generation;
    _generation = widget.auth?.accountGeneration;
    widget.auth?.addListener(_authChanged);
    _store.addListener(_favoriteChanged);
  }

  void _reset() {
    _request++;
    _busy = false;
    _error = null;
    _fallbackId = null;
    _detail = null;
    _source = null;
    _results = null;
  }

  void _authChanged() {
    if (_generation != widget.auth?.accountGeneration) {
      _input.clear();
      setState(() {
        _reset();
        _retired = true;
      });
    }
  }

  void _favoriteChanged() {
    if (_session != _store.generation) {
      _input.clear();
      setState(() {
        _reset();
        _retired = true;
      });
    } else {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(DouyinWatchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.auth != widget.auth) {
      oldWidget.auth?.removeListener(_authChanged);
      widget.auth?.addListener(_authChanged);
    }
    if (oldWidget.service != widget.service || oldWidget.auth != widget.auth) {
      _reset();
      _input.clear();
      _retired = false;
      _generation = widget.auth?.accountGeneration;
      _session = _store.generation;
    }
  }

  @override
  void dispose() {
    widget.auth?.removeListener(_authChanged);
    _store.removeListener(_favoriteChanged);
    _request++;
    _input.dispose();
    super.dispose();
  }

  bool _current(int request) =>
      mounted &&
      !_retired &&
      request == _request &&
      _generation == widget.auth?.accountGeneration &&
      _session == _store.generation;
  Future<void> _paste() async {
    final request = ++_request;
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!_current(request)) return;
      if (text == null || text.trim().isEmpty) throw const FormatException();
      _input.text = text;
      _submit();
    } catch (_) {
      if (_current(request)) setState(() => _error = '未读到剪贴板内容，请手动输入');
    }
  }

  Future<void> _submit([String? input]) async {
    if (_retired) return;
    FocusScope.of(context).unfocus();
    final raw = input ?? _input.text;
    setState(() {
      _reset();
      _busy = true;
    });
    final request = _request;
    try {
      final parsed = parseDouyinInput(raw);
      if (parsed.kind == DouyinInputKind.liveLink) {
        throw const DouyinException(douyinLiveLinkMessage);
      }
      if (parsed.kind == DouyinInputKind.keyword) {
        final results = await widget.service.searchVideos(parsed.value);
        if (_current(request)) {
          setState(() {
            _results = results;
            _busy = false;
          });
        }
        return;
      }
      final id = parsed.kind == DouyinInputKind.shortLink
          ? await widget.service.resolveShortLink(parsed.value)
          : parsed.value;
      if (!_current(request)) return;
      _fallbackId = id;
      final detail = await widget.service.fetchVideoDetail(id);
      if (!_current(request)) return;
      if (detail.sources.isEmpty) {
        throw const DouyinException('暂未找到播放地址，请尝试网页内解析');
      }
      setState(() {
        _detail = detail;
        _source = detail.sources.first;
        _busy = false;
      });
    } catch (e) {
      if (_current(request)) {
        setState(() {
          _busy = false;
          _error = e is DouyinException ? e.message : '解析失败，请稍后重试或使用网页内解析';
        });
      }
    }
  }

  Future<void> _web() async {
    final id = _fallbackId;
    if (id == null || _retired) return;
    final request = ++_request;
    final detail = await Navigator.push<DouyinVideoDetail>(
      context,
      MaterialPageRoute(
        builder: (_) => DouyinWebParsePage(awemeId: id, auth: widget.auth),
      ),
    );
    if (!_current(request) || detail == null || detail.sources.isEmpty) return;
    setState(() {
      _detail = detail;
      _source = detail.sources.first;
      _error = null;
    });
  }

  Future<void> _favorites() async {
    final request = ++_request;
    final url = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => DouyinFavoritePage(session: _session)),
    );
    if (!_current(request) || url == null) return;
    _input.text = url;
    _submit();
  }

  Future<void> _toggle() async {
    final detail = _detail, request = _request;
    if (!_current(request) || detail == null) return;
    final changed = await _store.toggle(
      DouyinFavoriteItem(
        awemeId: detail.awemeId,
        title: detail.title,
        author: detail.author,
        cover: detail.cover,
        savedAt: DateTime.now(),
      ),
    );
    if (mounted && _current(request)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            changed
                ? (_store.isFavorite(detail.awemeId) ? '已收藏' : '已取消收藏')
                : '收藏保存失败，请重试',
          ),
        ),
      );
    }
  }

  void _select() {
    final detail = _detail, source = _source;
    if (!_current(_request) ||
        !widget.canSelect ||
        detail == null ||
        source == null) {
      return;
    }
    try {
      widget.service.toPartySource(detail, source);
      widget.onSelectVideo(
        DouyinSelectionResult(detail: detail, source: source),
      );
    } on DouyinException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Widget _card(Widget child) {
    final colors = Theme.of(context).colorScheme;
    final pack = ThemePackScope.resolve(context).data;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 16),
      color: pack.cardFill(colors.surfaceContainerLow),
      shape: RoundedRectangleBorder(
        borderRadius: pack.radiusForCard(20),
        side: pack.cardSide(
          BorderSide(
            color: colors.outlineVariant.withValues(alpha: .65),
            width: .5,
          ),
        ),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surface,
    child: ThemePackBackground(
      slot: ThemeAssetSlot.otherBg,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('抖音片源'),
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          actions: [
            if (_detail != null)
              IconButton(
                tooltip: _store.isFavorite(_detail!.awemeId) ? '取消收藏' : '收藏视频',
                onPressed: !_retired && _store.available ? _toggle : null,
                icon: Icon(
                  _store.isFavorite(_detail!.awemeId)
                      ? Icons.favorite_rounded
                      : Icons.favorite_outline_rounded,
                ),
              ),
            IconButton(
              tooltip: '抖音收藏',
              onPressed: _retired ? null : _favorites,
              icon: const Icon(Icons.video_library_outlined),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: _retired
                  ? const Center(child: Text('账号已切换，请重新打开抖音片源'))
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (widget.auth case final auth?) DouyinAccount(auth),
                        _card(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _input,
                                onSubmitted: (_) => _submit(),
                                decoration: InputDecoration(
                                  labelText: '链接 / 分享口令 / 关键词',
                                  hintText: '粘贴抖音视频分享口令',
                                  suffixIcon: IconButton(
                                    tooltip: '粘贴',
                                    onPressed: _paste,
                                    icon: const Icon(
                                      Icons.content_paste_rounded,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: _busy ? null : () => _submit(),
                                icon: const Icon(Icons.search_rounded),
                                label: const Text('解析 / 搜索'),
                              ),
                            ],
                          ),
                        ),
                        if (_busy) const Center(child: LoadingIndicator()),
                        if (_error != null)
                          _card(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  _error!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton(
                                      onPressed: () => _submit(),
                                      child: const Text('重试'),
                                    ),
                                    if (_fallbackId != null)
                                      TextButton(
                                        onPressed: _web,
                                        child: const Text('网页内解析'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        if (_detail case final detail?)
                          _card(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    CollectionCover(
                                      detail.cover,
                                      placeholder: Icons.smart_display_outlined,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            detail.title,
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium,
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            '${detail.author} · ${detail.durationSec} 秒',
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                const Text('选择清晰度'),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final source in detail.sources)
                                      ChoiceChip(
                                        label: Text(source.label),
                                        selected: identical(source, _source),
                                        onSelected: (_) =>
                                            setState(() => _source = source),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  onPressed: widget.canSelect ? _select : null,
                                  icon: const Icon(Icons.groups_outlined),
                                  label: const Text('同房一起看'),
                                ),
                              ],
                            ),
                          ),
                        if (_results case final results?) ...[
                          Text(
                            '搜索结果 · ${results.length}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 12),
                          for (final result in results)
                            _card(
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: CollectionCover(
                                  result.cover,
                                  placeholder: Icons.smart_display_outlined,
                                ),
                                title: Text(
                                  result.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${result.author} · ${result.durationSec} 秒',
                                ),
                                onTap: () => _submit(result.awemeId),
                              ),
                            ),
                        ],
                        if (!_busy &&
                            _detail == null &&
                            _results == null &&
                            _error == null)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              '粘贴作品链接即可解析；搜索需先绑定本机抖音 Cookie。',
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    ),
  );
}

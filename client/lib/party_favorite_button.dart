import 'package:material_ui/material_ui.dart';

import 'account_collection.dart';
import 'bilibili/bili_favorite_store.dart';
import 'bilibili/bili_models.dart';
import 'kazumi/bean/dialog/dialog_helper.dart';
import 'live/live_follow_store.dart';
import 'live/live_models.dart';
import 'party_covers.dart';
import 'party_source.dart';
import 'network_sources/network_favorite_store.dart';
import 'network_sources/network_playback_session.dart';

/// Bound once per room selection. Only the heart listens to local changes.
class PartyFavoriteButton extends StatefulWidget {
  PartyFavoriteButton({
    super.key,
    required this.source,
    required this.current,
    required this.liveDetail,
    required this.videoDetail,
    this.networkSession,
  }) : session = source.isNetwork
           ? NetworkFavoriteStore.instance.generation
           : source.isLive
           ? LiveFollowStore.instance.generation
           : BiliFavoriteStore.instance.generation;
  final NetworkPlaybackSession? Function()? networkSession;
  final PartySource source;
  final bool Function() current;
  final LiveRoomDetail? Function() liveDetail;
  final Future<BiliVideoDetail>? Function() videoDetail;
  final int session;

  @override
  State<PartyFavoriteButton> createState() => _PartyFavoriteButtonState();
}

class _PartyFavoriteButtonState extends State<PartyFavoriteButton> {
  bool _saving = false;
  PartySource get _source => widget.source;
  AccountCollection get _store => _source.isNetwork
      ? NetworkFavoriteStore.instance
      : _source.isLive
      ? LiveFollowStore.instance
      : BiliFavoriteStore.instance;
  bool get _current =>
      mounted && widget.session == _store.generation && widget.current();
  bool get _active => _source.isNetwork
      ? NetworkFavoriteStore.instance.isFavorite(
          _network!.ruleName,
          _network!.detailUrl,
        )
      : _source.isLive
      ? LiveFollowStore.instance.isFollowed(
          _source.platform!.name,
          _source.roomId!,
        )
      : BiliFavoriteStore.instance.isFavorite(_source.video!.bvid);

  NetworkPlaybackSession? get _network {
    final session = widget.networkSession?.call();
    return session != null &&
            session.descriptor == _source.descriptor &&
            session.ruleName.trim().isNotEmpty &&
            session.detailUrl.trim().isNotEmpty
        ? session
        : null;
  }

  Future<bool> _toggleNetwork() async {
    final session = _network;
    if (session == null) return false;
    try {
      return await NetworkFavoriteStore.instance.toggle(
        NetworkFavoriteEntry(
          groupId: session.groupId,
          groupName: session.groupName.trim().isEmpty
              ? '网络片源'
              : session.groupName,
          ruleId: session.ruleId,
          ruleName: session.ruleName,
          ruleType: session.plugin.type,
          title: session.title,
          detailUrl: session.detailUrl,
          savedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } on FormatException {
      return false;
    }
  }

  Future<bool> _saveVideo(BiliWatchPayload video) async {
    final store = BiliFavoriteStore.instance;
    if (_active) return store.remove(video.bvid);
    BiliVideoDetail? detail;
    try {
      // Reuse the player's episode request, including for a very early tap.
      detail = await widget.videoDetail()?.timeout(const Duration(seconds: 2));
    } catch (_) {
      // The room descriptor remains usable when optional details are unavailable.
    }
    if (!_current || _active) return false;
    return store.toggle(
      BiliFavoriteEntry(
        bvid: video.bvid,
        title: detail?.title.isNotEmpty == true ? detail!.title : video.title,
        upName: detail?.author ?? '',
        cover: PartyCovers.firstSafe([
          detail?.cover ?? '',
          video.cover,
          PartyCovers.shared.cached(_source),
        ]),
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<bool> _toggleLive() {
    final detail = widget.liveDetail();
    final id = _source.roomId!;
    final store = LiveFollowStore.instance;
    if (_active) return store.remove(_source.platform!.name, id);
    final cover = PartyCovers.shared.cached(_source);
    return store.toggle(
      detail == null
          ? LiveFollowEntry(
              siteId: _source.platform!.name,
              roomId: id,
              anchorName: '',
              title: _source.title,
              cover: cover,
              followedAtMs: DateTime.now().millisecondsSinceEpoch,
            )
          : LiveFollowEntry.fromRoom(detail, id, listCover: cover),
    );
  }

  Future<void> _toggle() async {
    if (_saving || !_current || (_source.isNetwork && _network == null)) return;
    setState(() => _saving = true);
    final saved = await (_source.isNetwork
        ? _toggleNetwork()
        : _source.isLive
        ? _toggleLive()
        : _saveVideo(_source.video!));
    if (!mounted) return;
    setState(() => _saving = false);
    if (!_current || (_source.isNetwork && _network == null)) return;
    KazumiDialog.showToast(
      context: context,
      message: !saved
          ? '保存失败，请重试'
          : _source.isNetwork
          ? (_active ? '已收藏，可在片库「我的收藏」查看' : '已取消收藏')
          : _source.isLive
          ? (_active ? '已关注主播' : '已取消关注')
          : (_active ? '已收藏，可在 B 站片源页右上角查看链接' : '已取消收藏'),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (_, _) {
      if (_source.isNetwork && _network == null) return const SizedBox.shrink();
      if (!_store.available || widget.session != _store.generation) {
        return const SizedBox.shrink();
      }
      final active = _active;
      return IconButton(
        tooltip: _source.isLive
            ? (active ? '取消关注' : '关注主播')
            : (active ? '取消收藏' : '收藏视频'),
        icon: Icon(
          active ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
          color: active ? const Color(0xffff758b) : Colors.white,
        ),
        onPressed: _saving ? null : _toggle,
      );
    },
  );
}

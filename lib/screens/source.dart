import 'package:flutter/material.dart';

import '../log.dart';
import '../session.dart';
import '../theme.dart';
import '../voice.dart';
import '../widgets.dart';
import 'hongguo.dart';
import 'live.dart';
import 'quark.dart';
import 'screen_share.dart';

/// 片源页：添加云端直链视频（服务端 add-remote-video，要求 https 公网直链）
class SourceScreen extends StatefulWidget {
  const SourceScreen({super.key});

  @override
  State<SourceScreen> createState() => _SourceScreenState();
}

class _SourceScreenState extends State<SourceScreen> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  String _result = '';

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _result = '先粘贴一个视频直链');
      return;
    }
    if (!url.toLowerCase().startsWith('https://')) {
      setState(() => _result = '必须 https:// 开头（服务端不接受 http 或内网地址）');
      return;
    }
    setState(() {
      _busy = true;
      _result = '正在提交…';
    });
    final resp = await AppSession.I.addRemoteVideo(
      url: url,
      name: _name.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = resp['success'] == true
          ? '已添加并加入队列：${resp['file']?['originalName'] ?? ''}'
          : '失败：${AppSession.I.lastError ?? resp['error'] ?? resp['message']}';
    });
    if (resp['success'] == true) {
      _url.clear();
      _name.clear();
    }
    Log.i('source', _result);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final v = VoiceService.I;
    return ListenableBuilder(
      listenable: Listenable.merge([s, v]),
      builder: (context, _) {
        final inRoom = s.roomState.isNotEmpty;
        final remotes = s.remoteVideos;
        return SafeArea(
          bottom: false,
          child: ListView(
            padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 0),
            children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('片源', style: T2.pageTitle),
              const SizedBox(width: 10),
              Text('云端直链', style: T2.caption),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            inRoom
                ? '当前房间：${(s.roomState['name'] ?? s.roomState['id'] ?? '').toString()}'
                : '还没进房间，先去「一起看」进房再添加',
            style: T2.caption,
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: P.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.link_rounded,
                          size: 20, color: P.onSecondaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('粘贴视频直链', style: T2.cardTitle),
                          Text('mp4 / m3u8 / mkv / webm / mov / avi',
                              style: T2.caption),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TicketField(
                  controller: _url,
                  hint: 'https://example.com/video.mp4',
                  icon: Icons.public,
                  keyboard: TextInputType.url,
                ),
                const SizedBox(height: 10),
                TicketField(
                  controller: _name,
                  hint: '可留空，自动取链接里的文件名',
                  label: '标题（可选，需带扩展名）',
                  icon: Icons.title,
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: PillButton(
                    label: '添加到房间',
                    height: 50,
                    fontSize: 15.5,
                    loading: _busy,
                    onTap: _busy ? null : _add,
                  ),
                ),
                if (_result.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(_result,
                      style: t(12,
                          w: FontWeight.w500,
                          color: _result.startsWith('失败') || _result.contains('必须')
                              ? P.danger
                              : P.ink2,
                          height: 1.4)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          // ---- 一起看屏幕（P2P WebRTC 实时屏幕共享）----
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ScreenShareScreen()),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.screen_share_rounded,
                          size: 20, color: Color(0xFF38BDF8)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('一起看屏幕', style: T2.cardTitle),
                              if (v.localScreenSharing ||
                                  v.remoteScreenSharing) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF4ADE80)
                                        .withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    v.localScreenSharing ? '共享中' : '对方共享中',
                                    style: t(10.5,
                                        w: FontWeight.w700,
                                        color: const Color(0xFF4ADE80)),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text('实时共享手机屏幕给对方看，支持边看边聊',
                              style: T2.caption),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22, color: P.ink3),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // ---- 一起看直播（B站 + 抖音独立通道，不混入影视片库）----
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LiveScreen()),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFB7299).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.live_tv_rounded,
                          size: 20, color: Color(0xFFFB7299)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('一起看直播', style: T2.cardTitle),
                          Text('B站 · 抖音 独立通道，搜直播间或贴分享链接',
                              style: T2.caption),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22, color: P.ink3),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // ---- 红果短剧（内嵌 com.hongguo.api 原生取流核心）----
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const HongguoScreen()),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: P.tertiaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.local_movies_rounded,
                          size: 20, color: P.onTertiaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('红果短剧', style: T2.cardTitle),
                          Text('搜短剧、收藏进片库，本机解密同步看', style: T2.caption),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22, color: P.ink3),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: P.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const QuarkScreen()),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: P.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.cloud_rounded,
                          size: 20, color: P.onSecondaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('夸克片库', style: T2.cardTitle),
                          Text('连 OpenList 浏览夸克网盘，点视频直接播放',
                              style: T2.caption),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22, color: P.ink3),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          SectionHeader(
            title: '云端片源',
            trailing: '${remotes.length} 部',
            onTrailing: () => s.loadFiles(),
          ),
          const SizedBox(height: 10),
          if (remotes.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 18),
              decoration: BoxDecoration(
                color: P.surface,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: P.surfaceHigh,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.cloud_queue_rounded,
                        size: 24, color: P.ink2),
                  ),
                  const SizedBox(height: 10),
                  Text('还没有云端片源', style: t(14, w: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text('粘一条 https 直链，添加后所有人在房间片库里都能选播',
                      textAlign: TextAlign.center, style: T2.caption),
                ],
              ),
            )
          else
            for (var i = 0; i < remotes.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: P.surface,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () async {
                      final resp = await s
                          .selectFile((remotes[i]['id'] ?? '').toString());
                      if (!mounted || !context.mounted) return;
                      if (resp['success'] == false) {
                        showToast(context,
                            (resp['error'] ?? '播放失败').toString());
                      } else {
                        showToast(context, '已切到这部片，回「一起看」页观看');
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: P.secondaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(Icons.cloud_done_outlined,
                                size: 20, color: P.onSecondaryContainer),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (remotes[i]['originalName'] ?? '').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      t(13.5, w: FontWeight.w600, color: P.ink),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '云端直链 · 点一下切播',
                                  style: t(11.5,
                                      w: FontWeight.w500, color: P.ink3),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.play_circle_outline_rounded,
                              size: 22, color: P.primary),
                          const SizedBox(width: 4),
                          Builder(builder: (ctx) {
                            final id = (remotes[i]['id'] ?? '').toString();
                            return IconButton(
                              onPressed: () => _confirmDelete(ctx, id,
                                  (remotes[i]['originalName'] ?? '').toString()),
                              icon: Icon(Icons.delete_outline_rounded,
                                  size: 20, color: P.ink3),
                              visualDensity: VisualDensity.compact,
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }

  /// 删除云端片源：二次确认后调 DELETE /api/files/:id
  Future<void> _confirmDelete(
      BuildContext ctx, String id, String name) async {
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: Text('删除「$name」？'),
        content: const Text('删除后本房间片库里就没有这部片了，此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: Text('删除', style: TextStyle(color: P.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final resp = await AppSession.I.removeFile(id);
    if (!mounted || !context.mounted) return;
    showToast(context,
        resp['success'] == true ? '已删除' : '删除失败：${resp['error']}');
    // 删除成功后 loadFiles 同步远端（removeFile 内部已本地移除，这里再保险一次）
    if (resp['success'] == true) {
      await AppSession.I.loadFiles();
      if (mounted) setState(() {});
    }
  }
}

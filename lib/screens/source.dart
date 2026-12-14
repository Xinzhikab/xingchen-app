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
            padding: EdgeInsets.fromLTRB(
              P.pageH,
              10,
              P.pageH,
              CapsuleTabBar.floatingBottomSpace(context),
            ),
            children: [
          Row(
            children: [
              Text('片源', style: T2.pageTitle),
              const SizedBox(width: 10),
              AppGlassPill(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                child: Text(
                  '云端直链',
                  style: T2.caption1.copyWith(
                    fontWeight: FontWeight.w600,
                    color: P.ink2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            inRoom
                ? '当前房间：${(s.roomState['name'] ?? s.roomState['id'] ?? '').toString()}'
                : '还没进房间，先去「一起看」进房再添加',
            style: T2.caption,
          ),
          const SizedBox(height: 16),
          AppSquircleCard(
            radius: P.rCardLg,
            elevated: true,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: P.secondaryContainer,
                        shape: P.squircle(P.rChip),
                      ),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(Icons.link_rounded,
                            size: 20, color: P.onSecondaryContainer),
                      ),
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
          AppSquircleCard(
            radius: P.rCard,
            elevated: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ScreenShareScreen()),
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.14),
                    shape: P.squircle(P.rChip),
                  ),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.screen_share_rounded,
                        size: 20, color: Color(0xFF38BDF8)),
                  ),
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
                            DecoratedBox(
                              decoration: ShapeDecoration(
                                color: P.successContainer,
                                shape: P.squircle(P.rCta),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                child: Text(
                                  v.localScreenSharing ? '共享中' : '对方共享中',
                                  style: T2.caption2.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: P.onSuccessContainer,
                                  ),
                                ),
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
          const SizedBox(height: 12),
          // ---- 一起看直播（B站 + 抖音独立通道，不混入影视片库）----
          AppSquircleCard(
            radius: P.rCard,
            elevated: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LiveScreen()),
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: const Color(0xFFFB7299).withValues(alpha: 0.14),
                    shape: P.squircle(P.rChip),
                  ),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.live_tv_rounded,
                        size: 20, color: Color(0xFFFB7299)),
                  ),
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
          const SizedBox(height: 12),
          // ---- 红果短剧（内嵌 com.hongguo.api 原生取流核心）----
          AppSquircleCard(
            radius: P.rCard,
            elevated: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HongguoScreen()),
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: P.tertiaryContainer,
                    shape: P.squircle(P.rChip),
                  ),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.local_movies_rounded,
                        size: 20, color: P.onTertiaryContainer),
                  ),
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
          const SizedBox(height: 12),
          AppSquircleCard(
            radius: P.rCard,
            elevated: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const QuarkScreen()),
            ),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: P.secondaryContainer,
                    shape: P.squircle(P.rChip),
                  ),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.cloud_rounded,
                        size: 20, color: P.onSecondaryContainer),
                  ),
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
          const SizedBox(height: 22),
          SectionHeader(
            title: '云端片源',
            trailing: '${remotes.length} 部',
            onTrailing: () => s.loadFiles(),
          ),
          const SizedBox(height: 10),
          if (remotes.isEmpty)
            AppSquircleCard(
              radius: P.rCard,
              padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 18),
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
                  Text('还没有云端片源', style: T2.headline),
                  const SizedBox(height: 6),
                  Text('粘一条 https 直链，添加后所有人在房间片库里都能选播',
                      textAlign: TextAlign.center, style: T2.caption),
                ],
              ),
            )
          else
            AppGroupedSection(
              radius: P.rCard,
              elevated: true,
              dividerIndent: 68,
              children: [
                for (var i = 0; i < remotes.length; i++)
                  Material(
                    color: Colors.transparent,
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
                            DecoratedBox(
                              decoration: ShapeDecoration(
                                color: P.secondaryContainer,
                                shape: P.squircle(P.rChip),
                              ),
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Icon(Icons.cloud_done_outlined,
                                    size: 20, color: P.onSecondaryContainer),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (remotes[i]['originalName'] ?? '')
                                        .toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: T2.rowTitle,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '云端直链 · 点一下切播',
                                    style: T2.caption1.copyWith(color: P.ink3),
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
                                onPressed: () => _confirmDelete(
                                    ctx,
                                    id,
                                    (remotes[i]['originalName'] ?? '')
                                        .toString()),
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
              ],
            ),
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
      builder: (dctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: AppGlassDialogSurface(
          radius: P.rCardLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('删除「$name」？', style: T2.title2),
              const SizedBox(height: 10),
              Text(
                '删除后本房间片库里就没有这部片了，此操作不可撤销。',
                style: T2.subheadline.copyWith(color: P.ink2),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(dctx).pop(false),
                    child: Text('取消', style: T2.subheadline.copyWith(color: P.ink2)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(dctx).pop(true),
                    style: FilledButton.styleFrom(
                      backgroundColor: P.destructive,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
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

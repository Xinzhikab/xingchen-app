import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import '../live_service.dart';
import 'live_danmaku_client.dart';

/// 直播间弹幕屏蔽词管理弹窗（支持普通关键词与 SimpleLive `/正则/` 语法，
/// 同时展示从 SimpleLive WebDAV 与伴侣分享口令同步过来的屏蔽词）。
Future<void> showLiveShieldWordsSheet(BuildContext context) async {
  await LiveDanmakuPrefs.I.ensureLoaded();
  await LiveService.I.ensureLoaded();
  if (!context.mounted) return;
  final ctrl = TextEditingController();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx2, setSheet) {
        final words = LiveDanmakuPrefs.I.shieldWords;

        Future<void> addInput() async {
          final raw = ctrl.text.trim();
          if (raw.isEmpty) return;
          // 支持一次粘贴多行、中英文逗号/分号批量添加
          final parts = raw
              .split(RegExp(r'[\r\n,，;；]+'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          if (parts.isEmpty) return;
          final invalidRegex = parts.where((p) {
            if (!LiveDanmakuPrefs.isRegexWord(p)) return false;
            try {
              RegExp(p.substring(1, p.length - 1));
              return false;
            } catch (_) {
              return true;
            }
          }).toList();
          final added = await LiveDanmakuPrefs.I.addShieldWords(parts);
          ctrl.clear();
          if (!ctx2.mounted) return;
          setSheet(() {});
          if (invalidRegex.isNotEmpty) {
            showToast(ctx2, '已新增 $added 条，忽略 ${invalidRegex.length} 条非法正则');
          } else if (added > 0) {
            showToast(ctx2, '已添加 $added 条屏蔽词');
          } else {
            showToast(ctx2, '关键词已存在');
          }
        }

        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx2).viewInsets.bottom,
          ),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx2).size.height * 0.72,
            ),
            decoration: ShapeDecoration(
              color: P.surface,
              shape: P.squircleTop(P.rCardLg),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Icon(Icons.block_rounded, size: 19, color: P.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '直播弹幕屏蔽词（${words.length}）',
                        style: T2.cardTitle,
                      ),
                    ),
                    if (words.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await LiveDanmakuPrefs.I.clearShieldWords();
                          if (ctx2.mounted) setSheet(() {});
                        },
                        child: Text(
                          '清空',
                          style: t(12.5, w: FontWeight.w600, color: P.danger),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(child: Text('接收平台弹幕', style: T2.body)),
                    AppSwitch(
                      value: LiveDanmakuPrefs.I.enabled,
                      onChanged: (value) async {
                        await LiveDanmakuPrefs.I.setEnabled(value);
                        if (ctx2.mounted) setSheet(() {});
                      },
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: Text('平台弹幕飘屏', style: T2.body)),
                    AppSwitch(
                      value: LiveDanmakuPrefs.I.flyOnScreen,
                      onChanged: LiveDanmakuPrefs.I.enabled ? (value) async {
                        await LiveDanmakuPrefs.I.setFlyOnScreen(value);
                        if (ctx2.mounted) setSheet(() {});
                      } : null,
                    ),
                  ],
                ),
                DropdownButtonFormField<LiveQualityPreference>(
                  initialValue: LiveService.I.playbackPolicy.quality,
                  decoration: const InputDecoration(labelText: '默认直播画质'),
                  items: const [
                    DropdownMenuItem(value: LiveQualityPreference.automatic, child: Text('自动')),
                    DropdownMenuItem(value: LiveQualityPreference.highest, child: Text('优先高画质')),
                    DropdownMenuItem(value: LiveQualityPreference.smooth, child: Text('优先流畅')),
                  ],
                  onChanged: (value) async {
                    if (value == null) return;
                    await LiveService.I.setPlaybackPolicy(LivePlaybackPolicy(
                      quality: value, latency: LiveService.I.playbackPolicy.latency,
                    ));
                    if (ctx2.mounted) setSheet(() {});
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<LiveLatencyPreference>(
                  initialValue: LiveService.I.playbackPolicy.latency,
                  decoration: const InputDecoration(labelText: '直播线路策略'),
                  items: const [
                    DropdownMenuItem(value: LiveLatencyPreference.balanced, child: Text('均衡')),
                    DropdownMenuItem(value: LiveLatencyPreference.lowDelay, child: Text('低延迟优先（FLV 优先）')),
                  ],
                  onChanged: (value) async {
                    if (value == null) return;
                    await LiveService.I.setPlaybackPolicy(LivePlaybackPolicy(
                      quality: LiveService.I.playbackPolicy.quality, latency: value,
                    ));
                    if (ctx2.mounted) setSheet(() {});
                  },
                ),
                const SizedBox(height: 8),
                Text('本机偏好用于支持该能力的来源。授权直播以服务器提供的画质和线路为准，实际延迟取决于平台和网络。', style: T2.caption),
                Text(
                  '支持关键词或 /正则/（兼容 Simple Live WebDAV 与伴侣口令同步，不影响你们互相发的弹幕）。',
                  style: T2.caption.copyWith(height: 1.4),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TicketField(
                        controller: ctrl,
                        hint: '输入屏蔽词或 /正则/（可逗号分隔批量加）',
                        icon: Icons.filter_alt_outlined,
                        onSubmitted: (_) => addInput(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PillButton(label: '添加', height: 44, onTap: addInput),
                  ],
                ),
                const SizedBox(height: 12),
                words.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          child: Center(
                            child: Text(
                              '暂无屏蔽词，可手动添加或从 Simple Live WebDAV 同步',
                              style: T2.caption,
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final w in words)
                                InputChip(
                                  shape: P.squircle(P.rField),
                                  label: Text(
                                    w,
                                    style: t(
                                      12.5,
                                      color: LiveDanmakuPrefs.isRegexWord(w)
                                          ? P.primary
                                          : P.ink,
                                    ),
                                  ),
                                  deleteIcon: const Icon(Icons.close, size: 15),
                                  onDeleted: () async {
                                    await LiveDanmakuPrefs.I.removeShieldWord(
                                      w,
                                    );
                                    if (ctx2.mounted) setSheet(() {});
                                  },
                                ),
                            ],
                          ),
                        ),
              ],
            )),
          ),
        );
      },
    ),
  );

  ctrl.dispose();
}

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'live_danmaku_client.dart';

/// 直播间弹幕屏蔽词管理弹窗（支持普通关键词与 SimpleLive `/正则/` 语法，
/// 同时展示从 SimpleLive WebDAV 与伴侣分享口令同步过来的屏蔽词）。
Future<void> showLiveShieldWordsSheet(BuildContext context) async {
  await LiveDanmakuPrefs.I.ensureLoaded();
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
            showToast(
              ctx2,
              '已新增 $added 条，忽略 ${invalidRegex.length} 条非法正则',
            );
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
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(P.rSheet)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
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
                    PillButton(
                      label: '添加',
                      height: 44,
                      onTap: addInput,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: words.isEmpty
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
                                    await LiveDanmakuPrefs.I
                                        .removeShieldWord(w);
                                    if (ctx2.mounted) setSheet(() {});
                                  },
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  ctrl.dispose();
}

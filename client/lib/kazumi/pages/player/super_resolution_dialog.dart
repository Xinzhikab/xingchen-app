import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/tonal_card.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/connected_button_group.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/bean/widget/state_presentation.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/utils/constants.dart';

typedef SuperResolutionSelection = (SuperResolutionMode, SuperResolutionShader);

Future<void> showSuperResolutionCompatibility(BuildContext context) {
  const message =
      'MediaCodec 渲染器不支持超分辨率功能。\n\n'
      '如需使用超分辨率，请在播放设置中将视频渲染器切换为 gpu 或 gpu-next。';
  void close(BuildContext context) => KazumiDialog.dismiss(context: context);
  return PlayerSheet.compatibility.show<void>(
    context,
    builder: (context) => PlayerSheetBody(
      header: MaterialBottomSheetHeader(
        title: '兼容性提示',
        onClose: () => close(context),
      ),
      children: [
        const TonalCard(padding: EdgeInsets.all(16), child: Text(message)),
        FilledButton(onPressed: () => close(context), child: const Text('确定')),
      ],
    ),
    landscapeDialog: (context) => AlertDialog(
      title: const Text('兼容性提示'),
      content: const Text(message),
      scrollable: true,
      actions: [
        TextButton(onPressed: () => close(context), child: const Text('确定')),
      ],
    ),
  );
}

Future<SuperResolutionSelection?> showSuperResolutionPicker(
  BuildContext context, {
  required SuperResolutionMode mode,
  required SuperResolutionShader shader,
}) {
  Widget editor(BuildContext _) =>
      SuperResolutionDialog(mode: mode, shader: shader);
  return PlayerSheet.resolution.show<SuperResolutionSelection>(
    context,
    builder: editor,
    landscapeDialog: editor,
  );
}

class SuperResolutionDialog extends StatefulWidget {
  const SuperResolutionDialog({
    super.key,
    required this.mode,
    required this.shader,
  });

  final SuperResolutionMode mode;
  final SuperResolutionShader shader;

  @override
  State<SuperResolutionDialog> createState() => _SuperResolutionDialogState();
}

class _SuperResolutionDialogState extends State<SuperResolutionDialog> {
  late SuperResolutionMode _mode = widget.mode;
  late SuperResolutionShader _shader = widget.shader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttonStyle = StateActionButton.styleOf(context);
    final size = MediaQuery.sizeOf(context);
    final compact = size.height < LayoutBreakpoint.compact['height']!;
    final sideBySide =
        compact &&
        size.width >= LayoutBreakpoint.compact['width']! &&
        SuperResolutionShader.selectable;

    final modeGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupHeader(
          title: '档位',
          entries: [
            for (final mode in SuperResolutionMode.values)
              if (mode.description != null) (mode.label, mode.description!),
          ],
        ),
        const SizedBox(height: 8),
        ConnectedButtonGroup<SuperResolutionMode>(
          color: colors.surfaceContainerHighest,
          segments: [
            for (final mode in SuperResolutionMode.values)
              ButtonSegment(value: mode, label: Text(mode.label)),
          ],
          selected: _mode,
          onSelected: (mode) => setState(() => _mode = mode),
        ),
        _SelectionWarning(
          visible: _mode == SuperResolutionMode.quality,
          message: '图形性能不足时可能卡顿',
        ),
      ],
    );
    final shaderGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupHeader(
          title: '着色器',
          entries: [
            for (final shader in SuperResolutionShader.values)
              (shader.label, shader.description),
          ],
        ),
        const SizedBox(height: 8),
        ConnectedButtonGroup<SuperResolutionShader>(
          color: colors.surfaceContainerHighest,
          segments: [
            for (final shader in SuperResolutionShader.values)
              ButtonSegment(value: shader, label: Text(shader.label)),
          ],
          selected: _shader,
          onSelected: (shader) => setState(() => _shader = shader),
        ),
        _SelectionWarning(
          visible:
              Platform.isAndroid && _shader == SuperResolutionShader.compute,
          message: '仅较新的 Android 设备支持',
        ),
      ],
    );

    final actions = <Widget>[
      TextButton(
        style: buttonStyle,
        onPressed: () => KazumiDialog.dismiss(context: context),
        child: const Text('取消'),
      ),
      FilledButton(
        style: buttonStyle,
        onPressed: () => KazumiDialog.dismiss<SuperResolutionSelection>(
          context: context,
          popWith: (_mode, _shader),
        ),
        child: const Text('应用'),
      ),
    ];
    if (MediaQuery.orientationOf(context) == Orientation.portrait) {
      return PlayerSheetBody(
        header: MaterialBottomSheetHeader(
          title: '超分辨率',
          onClose: () => KazumiDialog.dismiss(context: context),
        ),
        children: [
          ContentSection.group(
            title: '画面增强',
            children: [
              Padding(padding: const EdgeInsets.all(12), child: modeGroup),
              if (SuperResolutionShader.selectable)
                Padding(padding: const EdgeInsets.all(12), child: shaderGroup),
            ],
          ),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            children: actions,
          ),
        ],
      );
    }
    return AlertDialog(
      constraints: BoxConstraints(
        minWidth: 280,
        maxWidth: sideBySide ? 560 : 440,
      ),
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colors.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      scrollable: true,
      iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      icon: compact
          ? null
          : Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onPrimaryContainer,
                  size: 28,
                ),
              ),
            ),
      titlePadding: EdgeInsets.fromLTRB(24, compact ? 24 : 16, 24, 0),
      title: Text(
        '超分辨率',
        textAlign: compact ? TextAlign.start : TextAlign.center,
      ),
      titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w600,
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      content: SizedBox(
        width: sideBySide ? 512 : 392,
        child: sideBySide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 24,
                children: [
                  Expanded(child: modeGroup),
                  Expanded(child: shaderGroup),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  modeGroup,
                  if (SuperResolutionShader.selectable) ...[
                    const SizedBox(height: 20),
                    shaderGroup,
                  ],
                ],
              ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      actionsOverflowButtonSpacing: 8,
      actions: actions,
    );
  }
}

class _SelectionWarning extends StatelessWidget {
  const _SelectionWarning({required this.visible, required this.message});

  final bool visible;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: visible
          ? Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.entries});

  final String title;
  final List<(String, String)> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        SectionHeader(title: Text(title)),
        const SizedBox(width: 4),
        Tooltip(
          triggerMode: TooltipTriggerMode.tap,
          mouseCursor: SystemMouseCursors.help,
          positionDelegate: _richTooltipPosition,
          showDuration: const Duration(seconds: 5),
          constraints: const BoxConstraints(maxWidth: 312),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            boxShadow: kElevationToShadow[3],
          ),
          richMessage: TextSpan(
            children: [
              for (final (index, (label, description)) in entries.indexed) ...[
                if (index > 0)
                  const TextSpan(text: '\n\n', style: TextStyle(fontSize: 6)),
                TextSpan(
                  text: '$label\n',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                TextSpan(
                  text: description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          child: SizedBox.square(
            dimension: 32,
            child: Icon(
              Icons.help_outline_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

// Compose rich tooltip placement: start-aligned, above the anchor if it fits.
Offset _richTooltipPosition(TooltipPositionContext context) {
  const spacing = 4.0;
  final anchor = Rect.fromCenter(
    center: context.target,
    width: context.targetSize.width,
    height: context.targetSize.height,
  );
  final size = context.tooltipSize;
  var x = anchor.left;
  if (x + size.width > context.overlaySize.width) {
    x = anchor.right - size.width;
  }
  var y = anchor.top - size.height - spacing;
  if (y < 0) {
    y = anchor.bottom + spacing;
  }
  return Offset(x, y);
}

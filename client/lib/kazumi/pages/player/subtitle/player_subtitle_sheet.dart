import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/video_log.dart';

import '../player_sheet.dart';
import 'player_subtitle_controller.dart';
import 'subtitle_models.dart';
import 'subtitle_parser.dart';

Future<void> showPlayerSubtitleSheet({
  required BuildContext context,
  required PlayerSubtitleController controller,
  bool? useSidePanel,
  bool disableAnimations = false,
  KazumiDialogHandle<void>? handle,
  FilePicker? filePicker,
}) => PlayerSheet.subtitles.show<void>(
  context,
  useSidePanel: useSidePanel,
  disableAnimations: disableAnimations,
  handle: handle,
  builder: (context) => PlayerSubtitleSheet(
    controller: controller,
    filePicker: filePicker,
    onClose: () => Navigator.of(context).pop(),
  ),
);

/// Validate metadata AND actual streamed size: picker metadata is untrusted.
Future<Uint8List> readSubtitleFile(PlatformFile file) async {
  if (!SubtitleParser.extensions.contains(
    SubtitleParser.extensionOf(file.name),
  )) {
    throw const SubtitleException(SubtitleParser.unsupported);
  }
  if (file.size > SubtitleParser.maxBytes) {
    throw const SubtitleException(SubtitleParser.tooLarge);
  }
  try {
    final bytes = BytesBuilder(copy: false);
    final stream =
        file.readStream ??
        (file.path != null
            ? File(file.path!).openRead()
            : file.bytes != null
            ? Stream.value(file.bytes!)
            : null);
    if (stream == null) throw const SubtitleException('无法读取字幕文件，请重新选择');
    await for (final chunk in stream.timeout(const Duration(seconds: 30))) {
      if (bytes.length + chunk.length > SubtitleParser.maxBytes) {
        throw const SubtitleException(SubtitleParser.tooLarge);
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  } on SubtitleException {
    rethrow;
  } catch (_) {
    throw const SubtitleException('无法读取字幕文件，请重新选择');
  }
}

class PlayerSubtitleSheet extends StatefulWidget {
  const PlayerSubtitleSheet({
    super.key,
    required this.controller,
    this.filePicker,
    this.onClose,
  });
  final PlayerSubtitleController controller;
  final FilePicker? filePicker;
  final VoidCallback? onClose;

  @override
  State<PlayerSubtitleSheet> createState() => _PlayerSubtitleSheetState();
}

class _PlayerSubtitleSheetState extends State<PlayerSubtitleSheet> {
  bool _importing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller.initialize();
  }

  Future<void> _select(String? id) async {
    try {
      await widget.controller.selectTrack(id);
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '字幕切换失败，请重试');
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    final controller = widget.controller, epoch = widget.controller.epoch;
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final result = await (widget.filePicker ?? FilePicker.platform).pickFiles(
        type: FileType.any,
        withData: false,
        withReadStream: true,
      );
      if (!mounted ||
          controller.epoch != epoch ||
          result == null ||
          result.files.isEmpty) {
        return;
      }
      final file = result.files.first;
      final bytes = await readSubtitleFile(file);
      if (!mounted || controller.epoch != epoch) return;
      await controller.importBytes(
        bytes,
        name: file.name,
        expectedEpoch: epoch,
      );
    } on SubtitleException catch (error) {
      VideoLog.instance.add('字幕 · 本地导入失败');
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      VideoLog.instance.add('字幕 · 本地导入失败');
      if (mounted) setState(() => _error = '无法读取字幕文件，请重新选择');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Observer(
    builder: (_) {
      final controller = widget.controller, style = controller.subtitleStyle;
      final tracks = controller.subtitleTracks;
      final native = tracks
          .where((e) => e.source == SubtitleSource.embedded)
          .toList();
      final external = tracks
          .where((e) => e.source == SubtitleSource.external)
          .toList();
      final delay = controller.subtitleDelayMs;
      final delayText =
          '${delay >= 0 ? '+' : ''}${(delay / 1000).toStringAsFixed(1)}s';
      final canDelay = controller.canAdjustDelay;
      return PlayerSheetBody(
        header: MaterialBottomSheetHeader(title: '字幕', onClose: widget.onClose),
        children: [
          Text('字幕轨道', style: Theme.of(context).textTheme.titleSmall),
          _track(context, '关闭字幕', null),
          if (native.isEmpty) const Text('当前视频未检测到内封字幕，可导入本地字幕'),
          for (final track in native) _track(context, track.displayName, track),
          if (external.isNotEmpty)
            Text('本地外挂字幕', style: Theme.of(context).textTheme.titleSmall),
          for (final track in external)
            _track(context, track.displayName, track),
          OutlinedButton.icon(
            onPressed: _importing ? null : _import,
            icon: _importing
                ? const SizedBox.square(
                    dimension: 20,
                    child: LoadingIndicator(),
                  )
                : const Icon(Icons.file_open_outlined),
            label: Text(_importing ? '正在读取字幕' : '导入本地字幕'),
          ),
          if (_error != null)
            Text(
              _error!,
              key: const Key('subtitle-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Text('时间轴微调', style: Theme.of(context).textTheme.titleSmall),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('subtitle-delay-minus'),
                  onPressed: canDelay && delay > -10000
                      ? () => controller.adjustDelay(-500)
                      : null,
                  child: const Text('-0.5s'),
                ),
              ),
              Expanded(
                child: TextButton(
                  key: const Key('subtitle-delay-reset'),
                  onPressed: canDelay
                      ? () => controller.adjustDelay(-delay)
                      : null,
                  child: Text(delayText),
                ),
              ),
              Expanded(
                child: OutlinedButton(
                  key: const Key('subtitle-delay-plus'),
                  onPressed: canDelay && delay < 10000
                      ? () => controller.adjustDelay(500)
                      : null,
                  child: const Text('+0.5s'),
                ),
              ),
            ],
          ),
          Text(
            canDelay ? '正值提前显示，点击当前偏移归零（±10.0s）' : '外挂字幕或软解播放支持时间微调',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text('字幕样式', style: Theme.of(context).textTheme.titleSmall),
          Text('字号 ${style.fontScale.toStringAsFixed(1)}x'),
          Slider(
            key: const Key('subtitle-font-scale'),
            min: .7,
            max: 1.6,
            divisions: 9,
            value: style.fontScale,
            label: '${style.fontScale.toStringAsFixed(1)}x',
            onChanged: (value) =>
                controller.setStyle(style.copyWith(fontScale: value)),
          ),
          Text('底部位置 ${(style.bottomPaddingFraction * 100).round()}%'),
          Slider(
            key: const Key('subtitle-bottom-padding'),
            min: .04,
            max: .24,
            divisions: 20,
            value: style.bottomPaddingFraction,
            onChanged: (value) => controller.setStyle(
              style.copyWith(bottomPaddingFraction: value),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final background in SubtitleBackgroundStyle.values)
                ChoiceChip(
                  label: Text(background.label),
                  selected: style.background == background,
                  onSelected: (_) => controller.setStyle(
                    style.copyWith(background: background),
                  ),
                ),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: style.background.opacity),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '字幕样式预览',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18 * style.fontScale,
                color: Colors.white,
                shadows: const [Shadow(color: Colors.black, blurRadius: 3)],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _track(
    BuildContext context,
    String label,
    PlayerSubtitleTrack? track,
  ) {
    final selected = widget.controller.activeSubtitleTrackId == track?.id;
    return ListTile(
      key: ValueKey('subtitle-track-${track?.id ?? 'off'}'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      selected: selected,
      enabled: track?.supported ?? true,
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
      ),
      title: Text(label),
      subtitle: track?.supported == false ? const Text('当前内核不支持此字幕格式') : null,
      onTap: () => _select(track?.id),
    );
  }
}

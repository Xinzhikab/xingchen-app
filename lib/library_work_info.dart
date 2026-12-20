import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'library_title_fold.dart';

/// 本地片库和房间片目共用同一组关键词，同一作品的不同名称可以分别命中。
class TitleQuery {
  TitleQuery(String value) : text = foldTitle(value);
  final String text;
  late final terms = text
      .split(RegExp(r'\s+'))
      .where((s) => s.isNotEmpty)
      .toList();
  bool matches(String title, Iterable<String> aliases) {
    if (text.isEmpty) return true;
    final names = [title, ...aliases].map(foldTitle).toList();
    return terms.every((term) => names.any((name) => name.contains(term)));
  }

  List<T> rank<T>(List<T> items, String Function(T) title) {
    if (text.isEmpty) return items;
    final exact = <T>[], rest = <T>[];
    for (final item in items) {
      (foldTitle(title(item)) == text ? exact : rest).add(item);
    }
    return [...exact, ...rest];
  }
}

String filmRuntime(int minutes) {
  if (minutes <= 0) return '';
  return [
    if (minutes >= 60) '${minutes ~/ 60} 小时',
    if (minutes % 60 != 0) '${minutes % 60} 分钟',
  ].join(' ');
}

List<String> workNames(Object? data) {
  final values = data is List ? data : [data];
  final names = <String>{};
  for (final value in values) {
    final name = value is Map ? value['name'] : value;
    if (name is String && name.trim().isNotEmpty) names.add(name.trim());
  }
  return names.toList();
}

class WorkInfo {
  const WorkInfo({
    this.year = '',
    this.summary = '',
    this.overview = '',
    this.aliases = const [],
    this.directors = const [],
    this.cast = const [],
    this.rating,
  });
  final String year, summary, overview;
  final List<String> aliases, directors, cast;
  final double? rating;
  factory WorkInfo.fromRoom(
    Map<String, dynamic>? data, {
    required bool movie,
    required int episodes,
  }) {
    final runtime = int.tryParse('${data?['runtime']}') ?? 0;
    final year = RegExp(r'^\d{4}\b')
        .firstMatch('${data?['year'] ?? data?['releaseDate']}')
        ?.group(0);
    final score = double.tryParse('${data?['rating']}');
    return WorkInfo(
      year: year ?? '',
      summary: movie
          ? filmRuntime(runtime)
          : episodes > 0
          ? '共 $episodes 集'
          : '',
      overview: data?['overview'] is String
          ? (data!['overview'] as String).trim()
          : '',
      aliases: workNames(data?['aliases']),
      directors: workNames(data?['directors'] ?? data?['director']),
      cast: workNames(data?['cast'] ?? data?['actors']),
      rating: score != null && score > 0 && score <= 10 ? score : null,
    );
  }
}

class WorkSummary extends StatelessWidget {
  const WorkSummary({
    super.key,
    required this.info,
    this.listen,
    this.allowed,
    this.showMetadata = true,
    this.avatar,
  }) : assert((listen == null) == (allowed == null));
  final WorkInfo info;
  final bool showMetadata;
  final Widget Function(int index, Widget fallback)? avatar;
  final Listenable? listen;
  final bool Function()? allowed;
  String get story =>
      info.overview.trim().isEmpty ? '暂无简介' : info.overview.trim();
  String get metadata => [
    info.year,
    info.summary,
    if (info.rating != null) '★ ${info.rating!.toStringAsFixed(1)}',
  ].where((s) => s.isNotEmpty).join(' · ');

  Widget _actor(int index, String name) {
    final fallback = CircleAvatar(
      radius: 27,
      child: Text(name.characters.first),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: 54,
        child: avatar?.call(index, fallback) ?? fallback,
      ),
    );
  }

  void _open(BuildContext context) {
    if (allowed?.call() == false) return;
    var invalidated = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .84,
      ),
      builder: (context) {
        final details = _details(context);
        if (listen == null) return details;
        return ListenableBuilder(
          listenable: listen!,
          child: details,
          builder: (_, child) {
            invalidated |= !allowed!();
            return invalidated
                ? const SafeArea(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('片目已失效，请重新选择'),
                    ),
                  )
                : child!;
          },
        );
      },
    );
  }

  Widget _details(BuildContext context) {
    final theme = Theme.of(context);
    Widget label(String value) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(value, style: theme.textTheme.titleSmall),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('作品资料', style: theme.textTheme.titleLarge),
                ),
                const CloseButton(),
              ],
            ),
            if (metadata.isNotEmpty)
              Text(metadata, style: theme.textTheme.bodyMedium),
            label('剧情简介'),
            Text(
              story,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
            ),
            if (info.aliases.isNotEmpty) ...[
              label('别名'),
              Text(info.aliases.join(' / ')),
            ],
            if (info.directors.isNotEmpty) ...[
              label('导演'),
              Text(info.directors.join('、')),
            ],
            if (info.cast.isNotEmpty) ...[
              label('主演'),
              SizedBox(
                height: 66 + MediaQuery.textScalerOf(context).scale(16) * 3.2,
                child: ListView.builder(
                  key: const Key('cast-strip'),
                  scrollDirection: Axis.horizontal,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                  itemExtent: 88,
                  itemCount: info.cast.length,
                  itemBuilder: (_, index) {
                    final name = info.cast[index];
                    return Column(
                      children: [
                        _actor(index, name),
                        const SizedBox(height: 6),
                        Text(
                          name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showMetadata && metadata.isNotEmpty)
          Text(metadata, style: theme.textTheme.bodySmall),
        InkWell(
          onTap: () => _open(context),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  story,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '查看资料',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> shareWorkTitle(BuildContext context, String title) async {
  final text = title.trim();
  try {
    await const MethodChannel('top.syncwe.sw_app/share_title')
        .invokeMethod<void>('share', text);
    return;
  } on MissingPluginException {
    // Desktop and test hosts without the Android chooser.
  } on PlatformException {
    if (!context.mounted) return;
  }
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('片名已复制，可粘贴分享')));
  }
}

import 'package:material_ui/material_ui.dart';

import 'ui/liquid_glass/controls.dart';

Future<String?> showWorkMatchSearch(BuildContext context) {
  var query = '';
  return showGlassDialog<String>(
    context: context,
    builder: (dialog) {
      void search() {
        if (query.trim().isNotEmpty &&
            ModalRoute.of(dialog)?.isCurrent == true) {
          Navigator.pop(dialog, query.trim());
        }
      }

      return AlertDialog(
        title: const Text('纠正本机匹配'),
        content: TextField(
          maxLength: 120,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入片名并搜索',
            prefixIcon: Icon(Icons.search_rounded),
          ),
          textInputAction: TextInputAction.search,
          onChanged: (value) => query = value,
          onSubmitted: (_) => search(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: search, child: const Text('搜索')),
        ],
      );
    },
  );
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
    final score = double.tryParse(
      '${data?['rating'] ?? data?['vote_average']}',
    );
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

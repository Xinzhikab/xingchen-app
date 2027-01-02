import 'package:material_ui/material_ui.dart';

import 'party_covers.dart';

class CollectionCover extends StatelessWidget {
  const CollectionCover(this.url, {super.key, required this.placeholder});
  final String url;
  final IconData placeholder;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(placeholder, color: colors.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 96,
        height: 64,
        child: url.isEmpty
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                headers: publicCoverHeaders(url),
                cacheWidth: 320,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

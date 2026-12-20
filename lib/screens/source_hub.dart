import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'live.dart';
import 'source_v2_pages.dart';

enum MediaSourceCategory {
  drive('网盘', Icons.cloud_outlined, '房间专属 OpenList 挂载'),
  rules('规则', Icons.description_outlined, 'Kazumi / TVBox 格式'),
  live('直播', Icons.sensors_outlined, 'B站 / 抖音直播'),
  apps('App', Icons.apps_outlined, '哔哩哔哩 · 同步播放');

  const MediaSourceCategory(this.label, this.icon, this.description);
  final String label;
  final IconData icon;
  final String description;
}

class SourceCategoryIcon extends StatelessWidget {
  const SourceCategoryIcon({super.key, required this.category});
  final MediaSourceCategory category;
  @override
  Widget build(BuildContext context) {
    final colors = switch (category) {
      MediaSourceCategory.drive => const [Color(0xFF70BDFF), Color(0xFF456BE0)],
      MediaSourceCategory.rules => const [Color(0xFFB99BFF), Color(0xFF8055D9)],
      MediaSourceCategory.live => const [Color(0xFFFFBAA6), Color(0xFFE75086)],
      MediaSourceCategory.apps => const [Color(0xFF7BDCD7), Color(0xFF348FAD)],
    };
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: .4)),
        boxShadow: [
          BoxShadow(
            color: colors.last.withValues(alpha: .2),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: .22),
              Colors.transparent,
              Colors.black.withValues(alpha: .08),
            ],
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              top: 2,
              left: 5,
              right: 5,
              height: 20,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: .34),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(0, 2),
              child: Icon(
                category.icon,
                size: 27,
                color: colors.last.withValues(alpha: .55),
              ),
            ),
            Icon(category.icon, size: 27, color: Colors.white),
          ],
        ),
      ),
    );
  }
}

class MediaSourceEntries extends StatelessWidget {
  const MediaSourceEntries({super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns =
          MediaQuery.textScalerOf(context).scale(1) > 1.3 || box.maxWidth < 280
          ? 2
          : 4;
      return AppGlassSurface(
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final category in MediaSourceCategory.values)
              SizedBox(
                width: (box.maxWidth - 12 - (columns - 1) * 8) / columns,
                child: Semantics(
                  button: true,
                  label: category.label,
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MediaSourceCategoryScreen(category: category),
                      ),
                    ),
                    child: Padding(
                      key: ValueKey('source-${category.name}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 12,
                      ),
                      child: Column(
                        children: [
                          SourceCategoryIcon(category: category),
                          const SizedBox(height: 6),
                          Text(
                            category.label,
                            style: T2.caption,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class MediaSourceCategoryScreen extends StatelessWidget {
  const MediaSourceCategoryScreen({super.key, required this.category});
  final MediaSourceCategory category;

  @override
  Widget build(BuildContext context) {
    if (category == MediaSourceCategory.drive) return const SourceV2Page();
    if (category == MediaSourceCategory.rules) {
      return const SourceV2Page(catalog: true);
    }
    return Scaffold(
      appBar: AppBar(title: Text(category.label)),
      body: ListView(
        padding: const EdgeInsets.all(P.pageH),
        children: [
          if (category == MediaSourceCategory.live) ...[
            AppSquircleCard(
              padding: const EdgeInsets.all(16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SourceV2Page(liveOnly: true),
                ),
              ),
              child: const ListTile(
                leading: Icon(Icons.live_tv_outlined),
                title: Text('房间直播'),
                subtitle: Text('已授权的房间直播资源 · 投票一起看'),
                trailing: Icon(Icons.chevron_right_rounded),
              ),
            ),
            const SizedBox(height: 12),
            AppSquircleCard(
              padding: const EdgeInsets.all(16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LiveScreen()),
              ),
              child: const ListTile(
                leading: Icon(Icons.live_tv_outlined),
                title: Text('本机直播关注'),
                subtitle: Text('保留 B站 / 抖音关注 · 播放需授权资源'),
                trailing: Icon(Icons.chevron_right_rounded),
              ),
            ),
          ],
          if (category == MediaSourceCategory.apps) ...[
            for (final app in [(label: 'B站同步', provider: 'bilibili-app')])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppSquircleCard(
                  padding: const EdgeInsets.all(16),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SourceV2Page(appProvider: app.provider),
                    ),
                  ),
                  child: ListTile(
                    title: Text(app.label),
                    subtitle: const Text('房间已授权内容 · 各设备独立授权'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class SourceAvailabilityCard extends StatelessWidget {
  const SourceAvailabilityCard({
    super.key,
    required this.title,
    required this.message,
  });
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => AppSquircleCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: T2.cardTitle),
        const SizedBox(height: 10),
        Text(message, style: T2.caption),
      ],
    ),
  );
}

class SourceConfigurationScreen extends StatelessWidget {
  const SourceConfigurationScreen({super.key, this.kinds});
  final Set<String>? kinds;

  @override
  Widget build(BuildContext context) =>
      SourceV2Page(configuration: true, configurationKinds: kinds);
}

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'playback.dart';

List<Map> availableProviders(List providers, String action) => providers
    .whereType<Map>()
    .where(
      (p) =>
          p['configured'] == true &&
          p['ownerActions'] is List &&
          p['ownerActions'].contains(action),
    )
    .toList();

Future<List<Map>> ruleResults(AuthService auth, Room room, String query) async {
  final rules = await auth.driveRequest(room, {'action': 'rules'});
  final results = <Map>[];
  for (final rule in (rules['rules'] as List).whereType<Map>()) {
    if (rule['enabled'] != true ||
        !['kazumi', 'tvbox'].contains(rule['kind']) ||
        rule['update']?['requiresConfirmation'] == true) {
      continue;
    }
    try {
      final data = await auth.driveRequest(room, {
        'action': 'ruleSearch',
        'ruleId': rule['uid'],
        'query': query,
      });
      for (final item in (data['items'] as List).whereType<Map>()) {
        results.add({...item, 'ruleId': rule['uid'], 'source': rule['name']});
      }
    } catch (_) {
      /* independent upstream */
    }
  }
  return results;
}

Future<void> chooseStream(
  BuildContext context,
  Room room,
  Map item,
  VoidCallback open,
) async {
  final auth = AuthService.instance;
  try {
    final file = item['ruleId'] == null
        ? item
        : (await auth.driveRequest(room, {
                'action': 'rulePlay',
                'ruleId': item['ruleId'],
                'candidate': item['id'],
              }))['resource']
              as Map;
    if (!context.mounted) return;
    await playFile(room, file);
    if (context.mounted) open();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('片源不可用或选片未通过，请刷新后重试')));
    }
  }
}

Future<void> browseMount(
  BuildContext context,
  Room room,
  VoidCallback library,
) async {
  final auth = AuthService.instance;
  final folders = <Map>[];
  int page = 1;
  try {
    final services = await auth.provider(room, 'providers', {});
    if (!availableProviders(
      services['providers'],
      'browse',
    ).any((p) => p['id'] == 'openlist' && p['ownerActions'].contains('import'))) {
      throw StateError('未授权');
    }
    while (context.mounted) {
      final response = await auth.provider(room, 'browse', {
        'entryId': ?folders.lastOrNull?['id'],
        'page': page,
        'perPage': 50,
      });
      if (!context.mounted) return;
      final choice = await showModalBottomSheet<Map>(
        context: context,
        useSafeArea: true,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(folders.lastOrNull?['title'] ?? '已授权的 OpenList 挂载'),
                leading: folders.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () => Navigator.pop(c, {'back': true}),
                        icon: const Icon(Icons.arrow_back),
                      ),
              ),
              if ((response['entries'] as List).isEmpty)
                const ListTile(title: Text('没有可用文件')),
              for (final entry in response['entries'])
                ListTile(
                  title: Text(entry['title']),
                  leading: Icon(
                    entry['directory'] == true ? Icons.folder : Icons.movie,
                  ),
                  trailing: entry['directory'] == true
                      ? null
                      : const Text('导入'),
                  onTap: () => Navigator.pop(c, entry),
                ),
              if (page > 1)
                TextButton(
                  onPressed: () => Navigator.pop(c, {'page': page - 1}),
                  child: const Text('上一页'),
                ),
              if (page * 50 < (response['total'] ?? 0))
                TextButton(
                  onPressed: () => Navigator.pop(c, {'page': page + 1}),
                  child: const Text('下一页'),
                ),
            ],
          ),
        ),
      );
      if (choice == null || !context.mounted) return;
      if (choice['back'] == true) {
        folders.removeLast();
        page = 1;
      } else if (choice['page'] != null) {
        page = choice['page'];
      } else if (choice['directory'] == true) {
        folders.add(choice);
        page = 1;
      } else {
        final imported = await auth.provider(room, 'import', {
          'entryIds': [choice['id']],
        });
        auth.mergeEntries(room, imported['entries']);
        if (context.mounted) library();
        return;
      }
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('挂载未授权或目录已失效')));
    }
  }
}

Future<List<Map>> channels(Room r) async {
  final auth = AuthService.instance;
  final result = {
    for (final file in r.files)
      if (file['isLive'] == true) file['id']: file,
  };
  if (auth.canControl(r) && r.data['capabilities']?['sourceV2'] == true) {
    try {
      final services = await auth.provider(r, 'providers', {});
      for (final p in availableProviders(
        services['providers'],
        'catalog',
      ).where((p) => p['kind'] == 'iptv')) {
        final response = await auth.provider(r, 'catalog', {
          'providerId': p['id'],
        });
        for (final entry in (response['entries'] as List).whereType<Map>()) {
          if (entry['isLive'] == true) result[entry['id']] = entry;
        }
      }
      auth.mergeEntries(r, result.values.toList());
    } catch (_) {
      /* Room channels remain available */
    }
  }
  return result.values.toList();
}

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'folder_import.dart';
import 'playback.dart';
import 'party_source.dart';
import 'live/live_hub_page.dart';
import 'bilibili/bili_models.dart';
import 'bilibili/bili_watch_page.dart';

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

/// Mount imports keep the server-provided entry id. Only derive display
/// fields for explicit SxxExx filenames, never fabricate a room work id.
RowData mountFile(Map entry) {
  final title = entry['title'];
  final episode = title is String
      ? RegExp(
          r'S([0-9]{1,2})E([0-9]{1,4})(?![0-9])',
          caseSensitive: false,
        ).firstMatch(title)
      : null;
  return {
    'ref': entry['id'],
    'name': title,
    'directory': entry['directory'],
    if (episode != null && entry['directory'] == false) ...{
      'season': int.parse(episode[1]!),
      'episode': int.parse(episode[2]!),
    },
  };
}

Future<bool?> importMountFolder(
  BuildContext context,
  AuthService auth,
  Room room,
  Map folder,
) {
  final scope = auth.cacheScope(room);
  bool valid() =>
      context.mounted &&
      scope != null &&
      auth.cacheScope(room) == scope &&
      auth.canControl(room);
  if (!valid() || folder['id'] is! String || folder['directory'] != true) {
    return Future.value(false);
  }
  return Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => FolderImportPage(
        managed: false,
        root: folder['id'],
        title: folder['title'],
        valid: valid,
        read: (parent, page) async {
          final response = await auth.provider(room, 'browse', {
            'entryId': parent,
            'page': page,
            'perPage': 50,
          });
          final items = (response['entries'] as List)
              .cast<Map>()
              .map(mountFile)
              .toList();
          return (items: items, more: page * 50 < (response['total'] ?? 0));
        },
        add: (file) async {
          final result = await auth.provider(room, 'import', {
            'entryIds': [file['ref']],
          });
          final entry = (result['entries'] as List).whereType<Map>().firstWhere(
            (v) => v['id'] == file['ref'] && v['directory'] != true,
          );
          if (!valid()) throw const SourceFailure('STALE_REQUEST');
          auth.mergeEntries(room, [
            {
              ...entry,
              if (file['episode'] != null && entry['episode'] == null) ...{
                'season': file['season'],
                'episode': file['episode'],
              },
            },
          ]);
          return 1;
        },
      ),
    ),
  );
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
    if (!availableProviders(services['providers'], 'browse').any(
      (p) => p['id'] == 'openlist' && p['ownerActions'].contains('import'),
    )) {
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
              if (folders.isNotEmpty)
                OutlinedButton.icon(
                  icon: const Icon(Icons.drive_folder_upload_outlined),
                  label: const Text('导入当前文件夹'),
                  onPressed: () =>
                      Navigator.pop(c, {'importFolder': folders.last}),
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
                      ? TextButton(
                          onPressed: () =>
                              Navigator.pop(c, {'importFolder': entry}),
                          child: const Text('导入'),
                        )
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
      if (choice['importFolder'] is Map) {
        final open = await importMountFolder(
          context,
          auth,
          room,
          choice['importFolder'],
        );
        if (!context.mounted) return;
        if (open == true) {
          library();
          return;
        }
      } else if (choice['back'] == true) {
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
      if (file['isLive'] == true && file['party'] != true) file['id']: file,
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

Future<void> openPartyPicker(
  BuildContext context,
  Room room,
  VoidCallback open, {
  required bool live,
}) async {
  final auth = AuthService.instance;
  final scope = auth.cacheScope(room);
  if (scope == null) return;
  final bili = auth.biliAuth;
  try {
    await bili.bind(auth.accountScope);
  } on BiliException catch (error) {
    if (context.mounted && scope == auth.cacheScope(room)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
    return;
  }
  if (!context.mounted || scope != auth.cacheScope(room)) return;
  final generation = bili.accountGeneration;
  final service = bili.service();
  try {
    final selection = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (pageContext) => live
            ? LiveHubPage(
                auth: bili,
                onPlayLive: (item) => Navigator.pop(pageContext, item),
              )
            : BiliWatchPage(
                service: service,
                auth: bili,
                onSelectVideo: (item) => Navigator.pop(pageContext, item),
              ),
      ),
    );
    if (selection == null ||
        !context.mounted ||
        generation != bili.accountGeneration ||
        scope != auth.cacheScope(room))
      return;
    final current = auth.room.value!;
    if (!auth.canControl(current)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请由房主选择房间片源')));
      return;
    }
    final (target, quality, line) = switch (selection) {
      LivePlaybackRequest item => (
        PartySource.live(
          item.room.platform,
          item.publicRoomId ?? item.room.roomId,
          item.room.title,
        ),
        item.quality.id,
        item.line,
      ),
      BiliSelectionResult item => (
        PartySource.video(item.payload),
        item.source.quality.toString(),
        0,
      ),
      _ => throw const FormatException(),
    };
    auth.partyChoice = (
      scope: scope,
      descriptor: target.descriptor,
      quality: quality,
      line: line,
    );
    await playParty(auth, current, target);
    if (context.mounted &&
        auth.cacheScope(room) == scope &&
        auth.room.value?.party?.descriptor == target.descriptor)
      open();
  } catch (_) {
    if (context.mounted && auth.cacheScope(room) == scope) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('房间选片失败，请重试')));
    }
  } finally {
    service.close();
  }
}

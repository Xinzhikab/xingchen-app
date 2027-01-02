import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_store.dart';
import 'package:xingchen/room.dart';

Map<String, dynamic> uiRuleJson(String name) => {
  'name': name,
  'version': '2',
  'api': '1',
  'type': 'video',
  'baseURL': 'https://rules.example',
  'searchURL': 'https://rules.example/search?wd=@keyword',
  'referer': 'https://rules.example/',
  'userAgent': 'Synthetic-UA',
};
Plugin uiRule(String name) => Plugin.fromJson(uiRuleJson(name));

class NetworkUiFixture {
  late Directory directory;
  late NetworkSourceController store;
  late NetworkSourceGroup group;
  Future<void> setUp() async {
    directory = await Directory.systemTemp.createTemp('network-ui-');
    store = NetworkSourceController(storageDirectory: directory);
    await store.bind('account-a');
    group = store.createGroup('我的影视');
  }

  Future<void> tearDown() async {
    store.dispose();
    await directory.delete(recursive: true);
  }
}

class NetworkTestAuth extends AuthService {
  NetworkTestAuth() : super.forTest(const MethodChannel('test/network')) {
    signedIn.value = true;
    room.value = Room.parse({
      'id': 'R',
      'generation': 1,
      'playback': {'selectionVersion': 1},
    });
  }
  String? account = 'account-a';
  bool control = true;
  bool manager = false;
  final requests = <Map<String, dynamic>>[];
  NetworkGroupsRequest? networkHandler;
  @override
  Future<Map<String, dynamic>> networkGroupsRequest(
    Room r,
    Map<String, dynamic> fields, {
    bool write = false,
  }) async => networkHandler == null
      ? {'success': true, 'groups': []}
      : networkHandler!(fields, write: write);
  @override
  String? get accountScope => account;
  @override
  String? cacheScope(Room expected) =>
      account != null &&
          room.value?.id == expected.id &&
          room.value?.data['generation'] == expected.data['generation']
      ? '$account/${expected.id}'
      : null;
  @override
  bool canControl(Room r) => control;
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => manager;
  @override
  bool get isDriveOwner => manager;
  @override
  Uri get adminPage => Uri.parse('https://room.example');
  @override
  Future<Map<String, dynamic>> driveRequest(
    Room room,
    Map<String, dynamic> fields,
  ) async => {'drives': []};
  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    requests.add({'event': event, ...fields});
    if (event == 'play-remote') {
      room.value = Room.parse({
        ...r.data,
        'playback': {
          'fileId': 'remote:${fields['quarkPath']}',
          'remote': fields,
          'selectionVersion': r.selection + 1,
          'isPlaying': true,
        },
      });
    }
    return {};
  }
}

Widget networkTestApp(
  Widget page, {
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  home: page,
);

Future<void> networkTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class NetworkRoomServer {
  NetworkRoomServer(this.store);
  final NetworkSourceController store;
  final calls = <Map<String, dynamic>>[];
  bool allowed = true;
  Future<Map<String, dynamic>> request(
    Map<String, dynamic> fields, {
    bool write = false,
  }) async {
    calls.add({...fields, 'write': write});
    if (write && !allowed) return {'success': false, 'code': 'FORBIDDEN'};
    final id = fields['groupId']?.toString() ?? '';
    Map<String, dynamic> result = {};
    switch (fields['op']) {
      case 'list':
        break;
      case 'createGroup':
        result['groupId'] = store.createGroup(fields['name'] as String).id;
      case 'renameGroup':
        store.renameGroup(id, fields['name'] as String);
      case 'deleteGroup':
        store.deleteGroup(id);
      case 'importRules':
        final counts = store.importRules(
          id,
          (fields['plugins'] as List)
              .map((p) => Plugin.fromJson(Map<String, dynamic>.from(p as Map)))
              .toList(),
          origin: fields['origin'] as String?,
        );
        result.addAll({
          'added': counts.added,
          'updated': counts.updated,
          'skipped': counts.skipped,
        });
      case 'setRuleEnabled':
        store.setRuleEnabled(
          id,
          fields['ruleId'] as String,
          fields['enabled'] as bool,
        );
      case 'removeRule':
        store.removeRule(id, fields['ruleId'] as String);
      case 'reorderRules':
        final group = store.groupById(id)!;
        final byId = {for (final rule in group.rules) rule.id: rule};
        group.rules = (fields['ruleIds'] as List)
            .map((id) => byId[id]!)
            .toList();
      default:
        throw StateError('Unknown operation');
    }
    return {
      'success': true,
      ...result,
      'groups': store.groups.map((g) => g.toJson()).toList(),
    };
  }
}

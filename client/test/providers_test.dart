import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/providers.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';

class _Rules extends Fake implements AuthService {
  @override
  Future<Map<String, dynamic>> driveRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) async {
    if (fields['action'] == 'rules') {
      return {
        'rules': [
          for (final kind in ['kazumi', 'tvbox', 'disabled'])
            {
              'uid': kind,
              'kind': kind == 'disabled' ? 'kazumi' : kind,
              'enabled': kind != 'disabled',
              'name': kind,
            },
        ],
      };
    }
    expect(fields['action'], 'ruleSearch');
    expect(fields['query'], '旅行');
    return {
      'items': [
        {'id': 'candidate', 'title': '旅行 第一集'},
      ],
    };
  }
}

void main() {
  test('按配置和授权过滤挂载和直播入口', () {
    final services = [
      for (final name in ['迅雷', 'UC'])
        {
          'id': 'openlist',
          'title': name,
          'configured': true,
          'ownerActions': ['browse', 'import'],
        },
      {
        'id': 'iptv',
        'configured': false,
        'ownerActions': ['catalog'],
      },
      {'id': 'member', 'configured': true, 'ownerActions': []},
    ];
    expect(availableProviders(services, 'browse').length, 2);
    expect(availableProviders(services, 'catalog'), isEmpty);
  });
  test('只搜索已启用的 Kazumi 和 TVBox 规则', () async {
    expect(
      (await ruleResults(
        _Rules(),
        Room.parse({'id': 'A'})!,
        '旅行',
      )).map((v) => v['ruleId']),
      ['kazumi', 'tvbox'],
    );
  });
}

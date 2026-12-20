import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:sw_app/screens/rule_subscriptions.dart';

void main() {
  testWidgets('TVBox 只在手动确认后更新，带上旧版本，拒绝静默覆盖', (tester) async {
    final sent = <Map>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              RuleSubscriptions(
                kind: 'tvbox',
                call: (args) async {
                  sent.add(args);
                  return {
                    'success': true,
                    'rules': [
                      {
                        'uid': 'site',
                        'name': '示例',
                        'kind': 'tvbox',
                        'version': '1',
                        'enabled': true,
                        'repo': 'local',
                        'update': {
                          'latest': '2',
                          'versions': ['1', '2'],
                          'failed': false,
                        },
                      },
                    ],
                  };
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(sent.single, {'action': 'rules'});
    await tester.tap(find.text('更新至 2'));
    await tester.pumpAndSettle();
    expect(sent.length, 1);
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(sent[1], {
      'action': 'ruleSave',
      'ruleId': 'site',
      'expectedVersion': '1',
      'rule': {'name': '示例', 'kind': 'tvbox', 'repo': 'local', 'version': '2'},
    });
    expect(sent.last, {'action': 'rules'});
  });
  test('只接受指定仓库，规则摘要不携带脚本或账号', () {
    expect(
      ruleAddress('https://github.com/AzlmZ-del/Kazumi-Plus-Rules'),
      indexUrl,
    );
    expect(ruleAddress(indexUrl), indexUrl);
    for (final url in [
      'https://github.com.evil.test/AzlmZ-del/Kazumi-Plus-Rules',
      'http://localhost/',
      'https://github.com/AzlmZ-del/Kazumi-Plus-Rules?key=secret',
    ]) {
      expect(() => ruleAddress(url), throwsFormatException);
    }
    final rules = readRules({
      'sites': [
        {'name': '示例', 'api': 'private', 'token': 'secret'},
      ],
    }, local: true);
    expect(rules.single, {
      'kind': 'tvbox',
      'name': '示例',
      'version': '1',
      'repo': 'local',
    });
  });
}

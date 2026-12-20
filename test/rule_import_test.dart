import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/rule_import.dart';
import 'package:sw_app/library_upload.dart';

void main() {
  testWidgets('查找才请求规则，选定作品后确认上传，保留集数校正', (tester) async {
    final calls = <Entry>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RuleImport(
          rule: const {'uid': 'r', 'name': '测试'},
          owner: false,
          valid: () => true,
          call: (p) async {
            calls.add(p);
            return {
              'success': true,
              'items': [
                if (p['action'] == 'ruleSearch')
                  {'id': 'candidate', 'title': '候选作品'}
                else
                  {'external': 'tv:10', 'title': '资料作品'},
              ],
            };
          },
        ),
      ),
    );
    Future<void> tap(String label) async {
      final item = find.text(label).last;
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), '候选');
    expect(calls, isEmpty);
    await tap('查找片源');
    await tap('候选作品');
    expect(calls.single['action'], 'ruleSearch');
    expect(find.textContaining('Key'), findsNothing);
    await tap('查询作品资料');
    await tap('资料作品');
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '-1');
    await tap('确认入库');
    expect(calls.length, 2);
    await tester.enterText(find.byType(TextField).last, '3');
    await tap('确认入库');
    expect(calls.last, {
      'action': 'ruleAttach',
      'ruleId': 'r',
      'candidate': 'candidate',
      'metadata': {'external': 'tv:10', 'title': '资料作品'},
      'season': 1,
      'episode': 1,
      'offset': 3,
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/kazumi_plus.dart';

void main() {
  testWidgets('番名搜索只提交关键词，分集只提交已有结果的编号，切房后清空', (tester) async {
    final calls = <Map<String, dynamic>>[];
    Widget app(String key) => MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            KazumiPlusPanel(
              key: ValueKey(key),
              call: (p) async {
                calls.add(p);
                return {
                  'success': true,
                  'items': [
                    {'title': '星夜', 'id': '7', 'year': '2025'},
                  ],
                  'episodes': ['第01集'],
                };
              },
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app('room1'));
    await tester.enterText(find.byType(TextField), '星夜');
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    expect(find.text('第01集'), findsOneWidget);
    expect(calls, [
      {'query': '星夜'},
      {'series': '7'},
    ]);
    await tester.pumpWidget(app('room2'));
    await tester.pumpAndSettle();
    expect(find.text('第01集'), findsNothing);
    expect(find.text('星夜'), findsNothing);
  });
}

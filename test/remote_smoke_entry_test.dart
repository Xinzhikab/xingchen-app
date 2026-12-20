import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/connect.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/smoke_config.dart';

void main() {
  const remote = bool.fromEnvironment('XC_REMOTE_SMOKE');
  test('remote entry requires both smoke build and remote opt-in', () {
    expect(
      kSmokeServerUrl,
      kSmokeBuild && remote
          ? 'https://xc-smoke.xzkb0703.xyz'
          : 'http://127.0.0.1:18212',
    );
  });

  testWidgets('remote smoke pins HTTPS without enabling HTTP', (tester) async {
    final session = AppSession.forTesting();
    for (final wrong in [
      'http://127.0.0.1:18212',
      'http://xc-smoke.xzkb0703.xyz',
      'https://xc-smoke.xzkb0703.xyz.invalid',
    ]) {
      expect(await session.connectTrustedServer(wrong), isFalse);
      expect(await session.connectServer(wrong), isFalse);
    }
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ConnectScreen(
          onConnected: () {},
          connectFn: (url) async {
            calls.add(url);
            return false;
          },
        ),
      ),
    );
    final fill = find.text('填入远程小测地址');
    await tester.ensureVisible(fill);
    await tester.tap(fill);
    await tester.pump();
    expect(calls, isEmpty);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(calls, [kSmokeServerUrl]);
  }, skip: !kSmokeBuild || !remote);
}

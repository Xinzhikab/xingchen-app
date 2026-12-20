import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/source_v2_pages.dart';
import 'package:sw_app/source_provider.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show providerJson, resource, resourceId, bind;

void main() {
  testWidgets('App受信provider登记公共ID后仅提案，配置只展示声明字段', (tester) async {
    final calls = <String>[];
    final votes = <String>[];
    final model = SourceV2Controller(
      post: (action, _) async {
        calls.add(action);
        return action == 'providers'
            ? {
                'success': true,
                'providers': [
                  providerJson(
                    id: 'sync',
                    kind: 'hongguo-app',
                    fields: [],
                    actions: ['content'],
                  ),
                ],
              }
            : {
                'success': true,
                'resource': {
                  ...resource(),
                  'provider': 'hongguo-app',
                  'syncOnly': true,
                },
              };
      },
      propose: (id, _) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SourceV2Page(controller: model, appProvider: 'hongguo-app'),
      ),
    );
    await tester.tap(find.text('刷新授权来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('红果同步 · sync').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'public-id');
    await tester.ensureVisible(find.text('登记同步内容'));
    await tester.tap(find.text('登记同步内容'));
    await tester.pumpAndSettle();
    expect(calls, ['providers', 'content']);
    expect(votes, isEmpty);
    await tester.ensureVisible(find.text('一起看'));
    await tester.tap(find.text('一起看'));
    await tester.pumpAndSettle();
    expect(votes, [resourceId]);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(model, enabled: false);
  });

  test('受信枚举拒绝额外凭据字段，迟到列表不污染新房', () async {
    expect(
      () => SourceProvider.fromJson({
        ...providerJson(),
        'credentialFields': ['adminKey'],
      }),
      throwsFormatException,
    );
    final pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(post: (_, _) => pending.future);
    addTearDown(model.dispose);
    bind(model);
    final loading = model.loadProviders();
    bind(model, scope: 'other-room');
    pending.complete({
      'success': true,
      'providers': [providerJson()],
    });
    await loading;
    expect(model.providers, isEmpty);
  });

  test('provider配置仅声明字段，导入只传本房ID，content仅登记不resolve', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final model = SourceV2Controller(
      post: (action, body) async {
        calls.add((action, Map.of(body)));
        return switch (action) {
          'providers' => {
            'success': true,
            'providers': [
              providerJson(),
              providerJson(
                id: 'sync',
                kind: 'hongguo-app',
                fields: [],
                actions: ['content'],
              ),
            ],
          },
          'configure' => {
            'success': true,
            'configured': true,
            'providerId': body['providerId'],
          },
          'content' => {
            'success': true,
            'resource': {
              ...resource(),
              'provider': 'hongguo-app',
              'syncOnly': true,
            },
          },
          _ => {
            'success': true,
            'entries': [resource()],
          },
        };
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await model.loadProviders();
    final drive = model.providers.first;
    expect(
      await model.configureProvider(drive, {
        'token': 'synthetic',
        'adminKey': 'forbidden',
      }),
      isTrue,
    );
    expect(calls.last.$2.keys, unorderedEquals(['providerId', 'credentials']));
    expect(calls.last.$2['credentials'], isEmpty); // await结束即清
    await model.list();
    await model.importResource(model.entries.single);
    expect(calls.last.$1, 'import');
    expect(calls.last.$2, {
      'entryIds': [resourceId],
    });
    await model.createContent(model.providers.last, 'public-id');
    expect(calls.last.$1, 'content');
    expect(calls.last.$2, {'providerId': 'sync', 'contentId': 'public-id'});
    expect(calls.any((call) => call.$1 == 'resolve'), isFalse);
    expect(model.entries.single.syncOnly, isTrue);
    bind(model, owner: false);
    expect(
      await model.configureProvider(drive, {'token': 'synthetic'}),
      isFalse,
    );
  });

  for (final kind in ['kazumi', 'tvbox']) {
    testWidgets('$kind受信下拉选择检索，用户不手填providerId', (tester) async {
      final calls = <(String, Map<String, dynamic>)>[];
      final model = SourceV2Controller(
        post: (action, body) async {
          calls.add((action, Map.of(body)));
          return action == 'providers'
              ? {
                  'success': true,
                  'providers': [
                    providerJson(
                      id: 'trusted-$kind',
                      kind: kind,
                      fields: [],
                      actions: ['catalog'],
                    ),
                  ],
                }
              : {
                  'success': true,
                  'entries': [resource()],
                };
        },
      );
      addTearDown(model.dispose);
      bind(model);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: SourceV2Page(controller: model, catalog: true),
        ),
      );
      await tester.tap(find.text('刷新授权来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('trusted-$kind').last);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '合成检索');
      await tester.ensureVisible(find.text('检索授权来源'));
      await tester.tap(find.text('检索授权来源'));
      await tester.pumpAndSettle();
      expect(calls.last.$2, {'providerId': 'trusted-$kind', 'query': '合成检索'});
      await tester.pumpWidget(const SizedBox.shrink());
      bind(model, enabled: false);
    });
  }

  test('公开授权与短期私有授权分型，拒绝可撤销或伪装过期', () {
    final public = {
      'mode': 'licensed-public-direct',
      'url': 'https://public.example.invalid/media',
      'expiresAt': null,
      'revocable': false,
    };
    final result = SourcePlaybackAuthorization.fromJson(
      public,
      DateTime.utc(2026),
    );
    expect(result, isA<SourcePublicAuthorization>());
    expect((result as SourcePublicAuthorization).revocable, isFalse);
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        ...public,
        'revocable': true,
      }, DateTime.utc(2026)),
      throwsFormatException,
    );
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        ...public,
        'expiresAt': 1,
      }, DateTime.utc(2026)),
      throwsFormatException,
    );
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        ...public,
        'url': 'http://public.example.invalid/media',
      }, DateTime.utc(2026)),
      throwsFormatException,
    );
  });
}

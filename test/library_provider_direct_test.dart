import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/source_provider.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show bind, providerJson, resource, resourceId;

Map<String, dynamic> provider(String mode) {
  final json = providerJson(id: 'room-drive');
  return {
    ...json,
    'url': 'https://private.example.invalid/video?token=synthetic-secret',
    'features': {...json['features'] as Map, 'playbackMode': mode},
  };
}

void main() {
  test('provider直链声明只改变可确认的播放说明，不保留URL', () {
    final direct = SourceProvider.fromJson(provider('provider-direct'));
    expect(direct.guidance, contains('NAS 不转发视频'));
    expect(direct.guidance, contains('不代表链接到期'));
    expect(direct.guidance, contains('无法主动撤回'));
    expect(direct.features.keys, isNot(contains('url')));
    for (final mode in ['unavailable', 'authorized-direct', 'unknown']) {
      final other = SourceProvider.fromJson(provider(mode));
      expect(other.guidance, isNot(contains('NAS 不转发视频')));
    }
    expect(
      SourceProvider.fromJson({
        ...provider('provider-direct'),
        'status': 'authorization-required',
      }).guidance,
      contains('本房授权'),
    );
  });

  late SourceV2Controller source;
  late LibrarySources library;
  late List<String> calls;
  late List<String> votes;

  Future<void> open(
    WidgetTester tester, {
    String mode = 'provider-direct',
    double scale = 1,
    Future<Map<String, dynamic>>? pending,
    bool providerDenied = false,
    String? proposalError,
    List<Map<String, dynamic>>? providers,
    List<Map<String, dynamic>>? rows,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 752);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    calls = [];
    votes = [];
    source = SourceV2Controller(
      post: (action, body) async {
        calls.add(action);
        if (action == 'providers') {
          return pending ??
              Future.value(
                providerDenied
                    ? {'success': false, 'code': 'FORBIDDEN'}
                    : {
                        'success': true,
                        'providers': providers ?? [provider(mode)],
                      },
              );
        }
        return {
          'success': true,
          'entries': rows ?? [resource()],
        };
      },
      propose: (id, version) async {
        votes.add(id);
        return proposalError == null
            ? {'success': true}
            : {
                'success': false,
                'code': proposalError,
                'message': 'https://private.example.invalid/video?token=synthetic-secret',
              };
      },
    );
    addTearDown(source.dispose);
    bind(source, owner: false);
    library = LibrarySources(source)..bindIdentity('server', 'account', 'A');
    addTearDown(library.dispose);
    await library.refresh();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: LibraryScreen(initialGroups: const [], sources: library),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('authorized-catalog-$resourceId'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('room-work-detail')), findsOneWidget);
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('320宽/$scale字：真实片目入口确认原始直链，只提案不取流', (tester) async {
      await open(tester, scale: scale);
      expect(find.text('网盘原始直链'), findsNothing);
      expect(find.textContaining('NAS 不转发视频'), findsNothing);
      expect(find.textContaining('synthetic-secret'), findsNothing);
      expect(find.textContaining('https://'), findsNothing);
      expect(find.byIcon(Icons.download), findsNothing);
      await tester.ensureVisible(find.text('一起看'));
      await tester.tap(find.text('一起看'));
      await tester.pumpAndSettle();
      expect(votes, [resourceId]);
      expect(find.text('等待投票'), findsOneWidget);
      expect(calls, ['list', 'providers']);
      expect(tester.takeException(), isNull);
      bind(source, enabled: false);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final mode in ['unavailable', 'authorized-direct']) {
    testWidgets('$mode不冒充原始直链能力', (tester) async {
      await open(tester, mode: mode);
      expect(find.text('网盘原始直链'), findsNothing);
      expect(votes, isEmpty);
      bind(source, enabled: false);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('播放方式无权读取时保留片目，不误报未配置', (tester) async {
    await open(tester, providerDenied: true);
    expect(find.text('网盘原始直链'), findsNothing);
    expect(find.text('一起看'), findsOneWidget);
    expect(source.code, isEmpty);
    expect(library.resources, hasLength(1));
    bind(source, enabled: false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('同类来源播放方式不一致时不推断直链能力', (tester) async {
    await open(
      tester,
      providers: [
        provider('provider-direct'),
        {...provider('unavailable'), 'id': 'another-drive'},
      ],
    );
    expect(find.text('网盘原始直链'), findsNothing);
    expect(votes, isEmpty);
    bind(source, enabled: false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('换源展示声明的播放方式，选择规则来源后清除网盘直链说明', (tester) async {
    const otherId = '12345678-1234-1234-1234-123456789abd';
    await open(
      tester,
      rows: [
        {...resource(), 'work': 'fixture'},
        {
          ...resource(id: otherId),
          'work': 'fixture',
          'provider': 'kazumi',
          'title': '合成备选',
        },
      ],
    );
    expect(find.text('网盘原始直链'), findsNothing);
    await tester.ensureVisible(find.text('换源'));
    await tester.tap(find.text('换源'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('网盘 · 原始直链 · 优先级'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('合成备选'));
    await tester.pumpAndSettle();
    expect(find.text('网盘原始直链'), findsNothing);
    expect(votes, isEmpty);
    await tester.ensureVisible(find.text('一起看'));
    await tester.tap(find.text('一起看'));
    await tester.pumpAndSettle();
    expect(votes, [otherId]);
    expect(calls, ['list', 'providers']);
    bind(source, enabled: false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('片目页挂起的播放方式请求切房后不能回填', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    await open(tester, pending: pending.future);
    expect(find.text('网盘原始直链'), findsNothing);
    bind(source, scope: 'B', owner: false);
    await tester.pumpAndSettle();
    pending.complete({
      'success': true,
      'providers': [provider('provider-direct')],
    });
    await tester.pumpAndSettle();
    expect(find.text('网盘原始直链'), findsNothing);
    expect(find.text('片目已失效，请重新选择'), findsOneWidget);
    expect(votes, isEmpty);
    expect(tester.takeException(), isNull);
    bind(source, enabled: false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final entry in {
    'OPENLIST_DIRECT_UNAVAILABLE': '网盘未提供可用的原始直链，请稍后重试或联系房主',
    'OPENLIST_DIRECT_UNVERIFIED': '网盘原始直链未通过验证，请联系房主检查网盘配置',
  }.entries) {
    testWidgets('${entry.key}在片目页及返回片库后展示固定错误，不暴露响应', (tester) async {
      await open(tester, proposalError: entry.key);
      await tester.ensureVisible(find.text('一起看'));
      await tester.tap(find.text('一起看'));
      await tester.pumpAndSettle();
      expect(source.code, entry.key);
      expect(find.text(entry.value), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
      expect(find.text('一起看'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
      expect(find.byTooltip('刷新本房片目'), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
      expect(votes, [resourceId]);
      expect(calls, ['list', 'providers']);
      bind(source, enabled: false);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

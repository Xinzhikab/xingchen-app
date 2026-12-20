import 'dart:async';

import 'package:sw_app/screens/live_platforms.dart';
import 'package:sw_app/screens/source_settings.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/live_service.dart';

import 'package:sw_app/bilibili_source.dart';
import 'package:sw_app/screens/source_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/screens/source_hub.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

void main() {
  testWidgets('小屏大字访客可查看元数据说明，不能编辑凭据或发起扫码', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> page(Widget child) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: child,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await page(const MetadataSettings());
    expect(find.byType(TextField), findsNothing);
    await page(const ThirdPartyAccounts());
    expect(find.text('扫码登录'), findsNothing);
  });
  test('直播关注可见性按本机账号和房间保存，访客不写入', () async {
    SharedPreferences.setMockInitialValues({});
    final session = AppSession.forTesting()
      ..baseUrl = 'https://synthetic.invalid'
      ..me = {'username': 'one'}
      ..roomState = {'id': 'A'};
    Future<LiveVisibility> load() async {
      final v = LiveVisibility(session);
      addTearDown(v.dispose);
      await Future<void>.delayed(Duration.zero);
      return v;
    }

    final a = await load();
    expect(a.hidden, isEmpty);
    await a.show(LivePlatform.douyin, false);
    expect((await load()).hidden, {LivePlatform.douyin});
    session.roomState = {'id': 'B'};
    expect((await load()).hidden, isEmpty);
    session.roomState = {'id': 'A'};
    session.me = {'username': 'other'};
    expect((await load()).hidden, isEmpty);
    session.me = {'username': 'one', 'guest': true};
    expect((await load()).editable, false);
  });
  test('B站只提取官方视频 BV 和分 P，移除跟踪字段', () {
    const id = 'BV1234567890';
    expect(BilibiliSource.fromInput(id)?.contentId, id);
    final part = BilibiliSource.fromInput(
      'https://www.bilibili.com/video/$id/?share=ignored&p=12#other',
    );
    expect(part?.contentId, '${id}_p12');
    expect(
      BilibiliSource.fromId(part!.contentId)?.officialUrl,
      'https://www.bilibili.com/video/$id/?p=12',
    );
    for (final value in [
      'https://www.bilibili.com.invalid/video/$id',
      'https://a@www.bilibili.com/video/$id',
      'https://www.bilibili.com/video/$id?p=1&p=2',
      'https://www.bilibili.com/video/$id?p=0',
      'http://www.bilibili.com/video/$id',
      'https://b23.tv/$id',
      '${id}_p4',
    ]) {
      expect(BilibiliSource.fromInput(value), isNull);
    }
    expect(BilibiliSource.fromId('${id}_p1_other'), isNull);
  });
  test('片库按作品类型分组，动画优先，无资料不猜类型', () {
    expect(contentKind({'external': 'movie:1'}), '电影');
    expect(contentKind({'external': 'tv:1'}), '电视剧');
    expect(
      contentKind({
        'external': 'tv:2',
        'genres': ['动画'],
      }),
      '动漫',
    );
    expect(contentKind(null), isEmpty);
  });
  test('网络查询只读，三分钟缓存按站点和版本区分，切房丢弃迟到结果', () async {
    var now = DateTime.utc(2026);
    final calls = <String>[];
    final pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(
      now: () => now,
      post: (action, body) async {
        expect(action, 'room-drive');
        calls.add(body['action']);
        if (body['query'] == 'hold') return pending.future;
        return {
          'success': true,
          'items': [
            {'title': '结果'},
          ],
        };
      },
    );
    addTearDown(model.dispose);
    model.bind(scope: 'A', enabled: true, owner: true);
    final lookup = NetworkLookup(model);
    final rule = {'uid': 'one', 'name': '站点', 'kind': 'kazumi', 'version': '1'};
    expect(calls, isEmpty);
    expect((await lookup.search(rule, 'abc')).single.title, '结果');
    await lookup.search(rule, ' ABC ');
    expect(calls.length, 1);
    await lookup.search({...rule, 'version': '2'}, 'abc');
    await lookup.search({...rule, 'uid': 'two'}, 'abc');
    now = now.add(const Duration(minutes: 3));
    await lookup.search(rule, 'abc');
    final late = lookup.search(rule, 'hold');
    model.bind(scope: 'B', enabled: true, owner: true);
    pending.complete({'success': true, 'items': []});
    await expectLater(late, throwsStateError);
    await expectLater(lookup.search(rule, 'abc'), throwsStateError);
    expect(calls, List.filled(5, 'ruleSearch'));
  });
  testWidgets('成员四卡两列，不能新增，拖动顺序按房间隔离', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final model = SourceV2Controller(
      post: (action, body) async => {'success': true, 'providers': []},
    );
    addTearDown(model.dispose);
    void bind(String id) => model.bind(scope: id, enabled: true, owner: false);
    bind('A');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(controller: model)),
      ),
    );
    await tester.pumpAndSettle();
    Finder card(String id) => find.byKey(ValueKey('source-config-$id'));
    Offset pos(String id) => tester.getCenter(card(id));
    expect(pos('drive').dy, pos('rules').dy);
    expect(pos('drive').dx, lessThan(pos('rules').dx));
    expect(find.byType(SourceCategoryIcon), findsNWidgets(4));
    final target = pos('rules');
    final drag = await tester.startGesture(pos('drive'));
    await tester.pump(const Duration(milliseconds: 650));
    await drag.moveTo(target);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(pos('drive').dx, greaterThan(pos('rules').dx));
    bind('B');
    await tester.pumpAndSettle();
    expect(pos('drive').dx, lessThan(pos('rules').dx));
    bind('A');
    await tester.pumpAndSettle();
    expect(pos('drive').dx, greaterThan(pos('rules').dx));
    await tester.tap(card('rules'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('添加规则'), findsNothing);
    expect(find.textContaining('暂无'), findsWidgets);
  });
}

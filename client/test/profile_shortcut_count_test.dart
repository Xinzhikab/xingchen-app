import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/watch_album.dart';
import 'package:xingchen/watch_history.dart';

import 'package:xingchen/network_sources/network_favorite_store.dart';

import 'watch_history_album_test.dart' show alice, entry, media, photo;

class _WatchAuth extends AuthService {
  _WatchAuth() : super.forTest(const MethodChannel('test/profile-watch')) {
    signedIn.value = true;
  }

  String scope = alice;
  final activities = <MemberActivity>[];
  @override
  void reportMemberActivity(MemberActivity activity) =>
      activities.add(activity);

  @override
  String get accountScope => scope;
  @override
  String cacheScope(Room expected) => '$scope/${expected.id}';
}

void main() {
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
  }

  testWidgets('切回我的首帧直接显示三项计数，后台刷新新值并隔离房间', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 900);
    addTearDown(t.view.reset);
    final auth = _WatchAuth()..room.value = Room.parse({'id': 'A'});
    SharedPreferences.setMockInitialValues({
      'library.local.$alice/A': <String>['a', 'b'],
    });
    await WatchHistoryStore.instance.save(alice, entry(media(), 3000));
    await WatchAlbumStore.instance.add(alice, photo(1));
    await t.pumpWidget(MaterialApp(home: MainPage(auth: auth)));
    await t.tap(find.text('我的'));
    await settle(t);
    void check() {
      // The outgoing room card also shows the album count on the first frame.
      for (final (id, label) in const [
        ('history', '1 条记录'),
        ('album', '1 张照片'),
        ('favorites', '2 部收藏'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('profile.shortcut.$id')),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      for (final label in ['查看记录', '查看照片', '本机收藏']) {
        expect(find.text(label), findsNothing);
      }
    }

    check();
    await t.tap(find.text('房间'));
    await settle(t);
    await (await SharedPreferences.getInstance()).setStringList(
      'library.local.$alice/A',
      ['a'],
    );
    await t.tap(find.text('我的'));
    await t.pump();
    check();
    await settle(t);
    expect(find.text('1 部收藏'), findsOneWidget);
    auth.room.value = Room.parse({'id': 'B'});
    await t.pump();
    expect(find.text('1 部收藏'), findsNothing);
    await settle(t);
    expect(find.text('0 部收藏'), findsOneWidget);
    await t.tap(find.byTooltip('设置'));
    await settle(t);
    await t.pageBack();
    await settle(t);
    expect(auth.activities, [
      MemberActivity.home,
      MemberActivity.mine,
      MemberActivity.home,
      MemberActivity.mine,
      MemberActivity.settings,
      MemberActivity.mine,
    ]);
  });

  testWidgets('我的收藏计数实时合并网络剧集，切号后立即隔离', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 900);
    addTearDown(t.view.reset);
    final auth = _WatchAuth()..room.value = Room.parse({'id': 'A'});
    SharedPreferences.setMockInitialValues({
      'library.local.$alice/A': ['room-film'],
    });
    final store = NetworkFavoriteStore.instance;
    await store.load(null);
    await store.load(alice);
    addTearDown(() => store.load(null));
    await t.pumpWidget(MaterialApp(home: MainPage(auth: auth)));
    await t.tap(find.text('我的'));
    await settle(t);
    expect(find.text('1 部收藏'), findsOneWidget);
    final item = NetworkFavoriteEntry(
      groupId: 'g',
      groupName: '合成分组',
      ruleId: 'r',
      ruleName: '合成规则',
      title: '合成动画',
      detailUrl: '/detail',
      savedAtMs: 1,
      ruleType: 'anime',
    );
    await store.toggle(item);
    await t.pump();
    expect(find.text('2 部收藏'), findsOneWidget);
    await store.toggle(item);
    await t.pump();
    expect(find.text('1 部收藏'), findsOneWidget);
    await store.toggle(item);
    auth.scope = 'bob';
    await store.load('bob');
    auth.signedIn.notifyListeners();
    await settle(t);
    expect(find.text('2 部收藏'), findsNothing);
    expect(find.text('0 部收藏'), findsOneWidget);
  });
}

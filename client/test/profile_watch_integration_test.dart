import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/watch_album.dart';
import 'package:xingchen/watch_album_page.dart';
import 'package:xingchen/watch_history.dart';
import 'package:xingchen/watch_history_page.dart';

import 'watch_history_album_test.dart'
    show alice, aliceElsewhere, bob, entry, media, photo;

class _WatchAuth extends AuthService {
  _WatchAuth() : super.forTest(const MethodChannel('test/profile-watch')) {
    signedIn.value = true;
  }

  String scope = alice;

  @override
  String get accountScope => scope;
}

void main() {
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
  }

  testWidgets('我的页实时显示真实计数、打开历史与相册并隔离切换账号', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 900);
    addTearDown(t.view.reset);
    final auth = _WatchAuth();
    final history = WatchHistoryStore.instance;
    final album = WatchAlbumStore.instance;
    await history.save(alice, entry(media(), 3000));
    await album.add(alice, photo(1));
    await album.add(alice, photo(2));
    await album.add(bob, photo(3, title: '另一部影片'));
    await album.add(aliceElsewhere, photo(4));
    await t.pumpWidget(MaterialApp(home: MainPage(auth: auth)));

    Future<void> tapProfile() async {
      await t.tap(find.text('我的'));
      await settle(t);
    }

    Finder tile(String name) => find.byKey(ValueKey('profile.shortcut.$name'));

    void expectCounts(String history, String album) {
      expect(
        find.descendant(of: tile('history'), matching: find.text(history)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile('album'), matching: find.text(album)),
        findsOneWidget,
      );
    }

    await tapProfile();
    expectCounts('1 条记录', '2 张照片');
    await album.add(alice, photo(5));
    await settle(t);
    expectCounts('1 条记录', '3 张照片');

    await t.tap(tile('history'));
    await settle(t);
    expect(find.byType(WatchHistoryPage), findsOneWidget);
    expect(find.text('远行'), findsOneWidget);
    auth.signedIn.value = false;
    auth.scope = bob;
    auth.signedIn.value = true;
    await settle(t);
    expect(find.text('远行'), findsNothing);
    expect(find.text('登录后可查看观影历史'), findsOneWidget);
    await t.pageBack();
    await settle(t);

    await tapProfile();
    expectCounts('0 条记录', '1 张照片');
    await t.tap(tile('album'));
    await settle(t);
    expect(find.byType(WatchAlbumPage), findsOneWidget);
    expect(find.text('另一部影片'), findsOneWidget);
    expect(find.text('远行'), findsNothing);
    auth.signedIn.value = false;
    auth.scope = aliceElsewhere;
    auth.signedIn.value = true;
    await settle(t);
    expect(find.text('另一部影片'), findsNothing);
    expect(find.text('远行'), findsNothing);
    await t.pageBack();
    await settle(t);

    await tapProfile();
    expectCounts('0 条记录', '1 张照片');
    expect(t.takeException(), isNull);
  });
}

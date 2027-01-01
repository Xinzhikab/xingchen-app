import 'support/library_network_binding.dart';

import 'package:xingchen/kazumi/info/info_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/playback_sheet.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

class _Offline extends Fake with LibraryNetworkBinding implements AuthService {
  @override
  String accountScope = 'alice';
  @override
  String cacheScope(Room room) => '$accountScope/${room.id}';
  @override
  bool get isDriveOwner => false;
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => true;
  final operations = <String>[];
  @override
  Future<Map<String, dynamic>> libraryRequest(
    Room r,
    Map<String, dynamic> fields,
  ) async {
    operations.add(fields['op']);
    throw StateError('offline');
  }

  @override
  Future<Map<String, dynamic>> driveRequest(
    Room r,
    Map<String, dynamic> fields,
  ) async {
    operations.add('network');
    throw StateError('offline');
  }
}

void main() {
  late _Offline auth;
  late LibraryMetadataCache catalog;
  setUp(() {
    auth = _Offline();
    catalog = LibraryMetadataCache();
    SharedPreferences.setMockInitialValues({
      'library.local.alice/A': ['old'],
    });
  });
  Widget page({String room = 'A', bool favorites = false}) => MaterialApp(
    home: Scaffold(
      body: SourceTab(
        service: auth,
        libraryCache: catalog,
        activity: favorites ? '我的收藏' : null,
        library: true,
        preview: null,
        room: Room.parse({
          'id': room,
          'capabilities': {'libraryActivity': true},
          'files': [
            {'id': 'old', 'title': '旧收藏'},
            for (final i in [1, 2])
              {
                'id': 'file$i',
                'work': 'series',
                'workTitle': '旅程',
                'season': 1,
                'episode': i,
                'episodeId': 'ep$i',
              },
            {'id': 'other', 'title': '其他'},
          ],
        }),
        openLibrary: () {},
        openSources: () {},
        openRoom: () {},
      ),
    ),
  );
  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  testWidgets('有片库接口但离线也能按作品收藏，重建后可在我的收藏取消', (t) async {
    await t.pumpWidget(page());
    await t.pumpAndSettle();
    await tap(t, find.text('旅程'));
    expect(find.byType(InfoPage), findsOneWidget);
    expect(find.byType(PlaybackSheet), findsNothing);
    expect(find.byType(TabBarView), findsOneWidget);
    await tap(t, find.byTooltip('收藏片目'));
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(
      prefs.getStringList('library.local.alice/A'),
      unorderedEquals(['old', 'series']),
    );
    await tap(t, find.byTooltip('返回'));
    await tap(t, find.byTooltip('我的收藏'));
    expect(find.text('旅程'), findsOneWidget);
    expect(find.text('其他'), findsNothing);
    await t.pumpWidget(const SizedBox());
    catalog = LibraryMetadataCache();
    await t.pumpWidget(page(favorites: true));
    await t.pumpAndSettle();
    expect(find.text('旧收藏'), findsOneWidget);
    await tap(t, find.text('旅程'));
    await tap(t, find.byTooltip('取消收藏'));
    await tap(t, find.byTooltip('返回'));
    expect(find.text('旅程'), findsNothing);
    await prefs.reload();
    expect(prefs.getStringList('library.local.alice/A'), ['old']);
    expect(auth.operations, everyElement(isIn(['search', 'history'])));
  });
  testWidgets('账号与房间独立，收藏搜索不查询外部片源', (t) async {
    await t.pumpWidget(page(favorites: true));
    await t.pumpAndSettle();
    expect(find.text('旧收藏'), findsOneWidget);
    await t.enterText(find.byType(TextField), '未命中');
    await t.pump(const Duration(seconds: 1));
    expect(find.text('没有匹配的收藏'), findsOneWidget);
    await t.pumpWidget(page(room: 'B', favorites: true));
    await t.pumpAndSettle();
    expect(find.text('旧收藏'), findsNothing);
    auth.accountScope = 'bob';
    await t.pumpWidget(page(favorites: true));
    await t.pumpAndSettle();
    expect(find.text('旧收藏'), findsNothing);
    auth.accountScope = 'alice';
    await t.pumpWidget(page(favorites: true));
    await t.pumpAndSettle();
    expect(find.text('旧收藏'), findsOneWidget);
    expect(auth.operations, everyElement(isIn(['search', 'history'])));
  });
}

import 'support/library_network_binding.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

class _Service extends Fake with LibraryNetworkBinding implements AuthService {
  @override
  String accountScope = 'user';
  @override
  String cacheScope(Room expected) => '$accountScope/${expected.id}';
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => false;
  final searches = <Completer<Map<String, dynamic>>>[];
  @override
  Future<Map<String, dynamic>> libraryRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) async {
    if (fields['op'] != 'search') return {'items': []};
    final result = Completer<Map<String, dynamic>>();
    searches.add(result);
    return result.future;
  }
}

void main() {
  late LibraryMetadataCache cache;
  late _Service service;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cache = LibraryMetadataCache();
    service = _Service();
  });
  Widget page([String id = 'A', int generation = 1]) => MaterialApp(
    home: Scaffold(
      body: SourceTab(
        libraryCache: cache,
        service: service,
        library: true,
        preview: null,
        room: Room.parse({
          'id': id,
          'generation': generation,
          'capabilities': {'libraryActivity': true},
          'files': [
            {'id': 'first', 'work': 'w', 'episode': 1, 'title': '湖边'},
          ],
        }),
        openLibrary: () {},
        openSources: () {},
        openRoom: () {},
      ),
    ),
  );
  const response = {
    'items': [
      {
        'uid': 'w',
        'year': 2024,
        'genres': ['纪录片'],
      },
    ],
  };
  testWidgets('初次等待不猜剧集，返回首帧保留年份分类且不重复索取资料', (t) async {
    await t.pumpWidget(page());
    await t.pump();
    // The category filter is the only visible occurrence.
    expect(find.text('剧集'), findsOneWidget);
    expect(find.text('湖边'), findsOneWidget);
    service.searches.single.complete(response);
    await t.pumpAndSettle();
    expect(find.text('2024 · 纪录片'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(page());
    expect(find.text('2024 · 纪录片'), findsOneWidget);
    await t.pump();
    expect(service.searches, hasLength(1));
    await t.pumpAndSettle();
    expect(find.text('2024 · 纪录片'), findsOneWidget);
  });
  testWidgets('房间与账号隔离，旧请求不能覆盖新房间，缺资料显示文件分类', (t) async {
    await t.pumpWidget(page());
    await t.pump();
    service.searches.single.complete(response);
    await t.pumpAndSettle();
    await t.pumpWidget(page('B'));
    expect(find.text('2024 · 纪录片'), findsNothing);
    await t.pump();
    final stale = service.searches.last;
    service.accountScope = 'other';
    await t.pumpWidget(page('B'));
    await t.pump();
    service.searches.last.complete({'items': []});
    await t.pumpAndSettle();
    stale.complete(response);
    await t.pumpAndSettle();
    expect(find.text('2024 · 纪录片'), findsNothing);
    expect(find.text('剧集'), findsNWidgets(3));
    await t.pumpWidget(page('B', 2));
    await t.pump();
    expect(service.searches, hasLength(4));
    service.searches.last.complete(response);
    await t.pumpAndSettle();
    expect(find.text('2024 · 纪录片'), findsOneWidget);
  });
  testWidgets('本机匹配优先于房间资料，切回瞬间也保留', (t) async {
    SharedPreferences.setMockInitialValues({
      'match.user/A.w': '{"year":2020,"genres":["动画"]}',
    });
    await t.pumpWidget(page());
    await t.pump();
    service.searches.single.complete(response);
    await t.pumpAndSettle();
    expect(find.text('2020 · 动漫'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(page());
    expect(find.text('2020 · 动漫'), findsOneWidget);
    expect(service.searches, hasLength(1));
    await t.pumpAndSettle();
  });
}

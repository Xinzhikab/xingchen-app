import 'support/library_network_binding.dart';

import 'package:xingchen/drive_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_drive.dart';
import 'package:xingchen/pan115_qr.dart';
import 'package:xingchen/sources.dart';

class _LocalAccount extends Fake
    with LibraryNetworkBinding
    implements AuthService {
  @override
  String get accountScope => 'viewer';
  @override
  String cacheScope(Room expected) => 'viewer/${expected.id}';
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => false;
  @override
  bool get isDriveOwner => false;
}

class _Pan115QrFake extends Pan115QrClient {
  _Pan115QrFake();
  @override
  Future<Pan115QrSession> start() async => const Pan115QrSession(
    uid: 'uid_token_123',
    time: 1,
    sign: 'sign_token_123',
    qrcode: 'https://115.com/scan',
  );

  @override
  Future<Pan115QrStatus> poll(Pan115QrSession session) async =>
      Pan115QrStatus.confirmed;
}

void main() {
  test('网盘入口同时要求房间能力和管理权限', () {
    final room = Room.parse({
      'id': 'A',
      'ownerUsername': 'a',
      'users': [
        {'username': 'b', 'isRoomAdmin': true},
        {'username': 'c'},
      ],
      'capabilities': {'drivePairing': true},
    })!;
    expect(room.managesSource('a', 'drivePairing'), isTrue);
    expect(room.managesSource('b', 'drivePairing'), isTrue);
    expect(room.managesSource('c', 'drivePairing'), isFalse);
    expect(room.managesSource(null, 'drivePairing'), isFalse);
    expect(room.managesSource('a', 'kazumiPlus'), isFalse);
  });
  Widget view(DriveRequest request, {bool owner = true}) => MaterialApp(
    home: Scaffold(
      body: RoomDrive(
        request: request,
        owner: owner,
        roomId: 'ABC',

        openLibrary: () {},
      ),
    ),
  );
  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> openManagement(WidgetTester t) async {
    expect(find.textContaining('房间 ABC'), findsNothing);
    expect(find.text('房间 CX1219'), findsNothing);
    await t.tap(find.byTooltip('片源管理'));
    await t.pumpAndSettle();
  }

  Future<void> chooseQuark(WidgetTester t) async {
    await t.tap(find.byTooltip('添加片源'));
    await t.pumpAndSettle();
    expect(find.text('网络'), findsOneWidget);
    expect(find.text('直播'), findsOneWidget);
    await tap(t, '网盘');
    await tap(t, '夸克网盘');
  }

  final binding = {
    'name': '夸克网盘',
    'drive': 'd',
    'canBrowse': true,
    'scanEveryHours': 6,
  };
  testWidgets('网盘列表键盘留白可滚动且不缩小列表', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: RoomDrive(
            roomId: 'KEYBOARD',
            owner: false,
            request: (_) async => {'drives': []},
            otherSources: [
              for (var i = 0; i < 30; i++) ListTile(title: Text('片源$i')),
            ],
            openLibrary: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final list = find.byType(ListView);
    final before = t.getRect(list);
    final padding = t.widget<ListView>(list).padding! as EdgeInsets;
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(t.getRect(list), before);
    expect(
      (t.widget<ListView>(list).padding! as EdgeInsets).bottom,
      padding.bottom + 320,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('窄屏统一列表只显示真实片源，隐藏房间号并保留片源管理', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: RoomDrive(
              roomId: 'CX1219',
              owner: false,
              request: (p) async => {
                'drives': [
                  {...binding, 'name': '夸克网盘里的超长自定义名称测试'},
                ],
              },
              otherSources: const [ListTile(title: Text('Kazumi'))],
              network: true,
              openLibrary: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await openManagement(t);
    await tap(t, '刷新片源');
    expect(find.text('当前房间 · 2 个片源'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('已绑定'), findsOneWidget);
    expect(find.text('Kazumi'), findsOneWidget);
    expect(
      (t.getCenter(find.byTooltip('添加片源')).dy - t.getCenter(find.text('片源')).dy)
          .abs(),
      lessThan(3),
    );
    await openManagement(t);
    expect(find.text('TMDB 作品匹配'), findsNothing);
    expect(find.text('每 6 小时自动扫描'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await chooseQuark(t);
    expect(find.text('获取夸克授权码'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('扫码确认、保存、关闭定时扫描、分页、核对和导入多版本', (t) async {
    var saved = false, attempts = 0;
    final calls = <DriveData>[];
    await t.pumpWidget(
      view((fields) async {
        calls.add(fields);
        switch (fields['action']) {
          case 'list':
            return {
              'drives': [
                if (saved) {...binding},
              ],
            };
          case 'start':
            return {
              'flow': 'f',
              'remainingMs': 300000,
              'image': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            };
          case 'confirm':
            return {
              'folders': [
                {'name': '星辰影库', 'id': 'root-handle'},
              ],
            };
          case 'save':
            saved = true;
            return {'saved': true, 'drive': 'd'};
          case 'scanSchedule':
            return {'scanEveryHours': 0};
          case 'driveBrowse':
            if (fields['folder'] == 'dir') {
              return {
                'items': [
                  {
                    'ref': 'cut',
                    'name': '4K.mp4',
                    'directory': false,
                    'group': 'movie:42',
                  },
                ],
              };
            }
            if (fields['page'] == 1) return {'items': [], 'more': true};
            return {
              'items': [
                {'ref': 'dir', 'name': '[M][42]', 'directory': true},
              ],
            };
          case 'driveAdd':
            if (attempts++ == 0) throw const SourceFailure('BUSY');
            return {
              'changed': true,
              'work': 'w',
              'resourceId': 'r',
              'versions': 2,
            };
          default:
            throw StateError('unexpected');
        }
      }),
    );
    await t.pumpAndSettle();
    await chooseQuark(t);
    await tap(t, '获取夸克授权码');
    await tap(t, '已扫码，确认授权');
    await tap(t, '保存绑定');
    expect(calls.singleWhere((p) => p['action'] == 'save'), {
      'action': 'save',
      'flow': 'f',
      'folder': 'root-handle',
      'name': '夸克网盘',
    });
    expect(find.text('每 6 小时自动扫描'), findsNothing);
    expect(find.text('TMDB 作品匹配'), findsNothing);
    expect(find.text('当前房间 · 1 个片源'), findsOneWidget);
    await openManagement(t);
    await tap(t, '每 6 小时自动扫描');
    expect(calls.last, {
      'action': 'scanSchedule',
      'drive': 'd',
      'enabled': false,
    });
    await tap(t, '夸克网盘');
    await tap(t, '加载更多');
    await tap(t, '[M][42]');
    await tap(t, '4K.mp4');
    expect(attempts, 0);
    await tap(t, '确认导入');
    expect(find.textContaining('稍后重试'), findsOneWidget);
    expect(find.textContaining('已导入'), findsNothing);
    await tap(t, '确认导入');
    expect(calls.last, {
      'action': 'driveAdd',
      'drive': 'd',
      'resourceId': 'cut',
    });
    expect(find.textContaining('已导入 2 个版本'), findsOneWidget);
  });
  testWidgets('房管无密钥入口，离开后丢弃迟到的二维码并取消配对', (t) async {
    final response = Completer<DriveData>();
    final calls = <DriveData>[];
    await t.pumpWidget(
      view((p) async {
        calls.add(p);
        if (p['action'] == 'start') return response.future;
        return {'drives': []};
      }, owner: false),
    );
    await t.pumpAndSettle();
    expect(find.text('TMDB 作品匹配'), findsNothing);
    await chooseQuark(t);
    await t.tap(find.text('获取夸克授权码'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    response.complete({'flow': 'old'});
    await t.pump();
    expect(calls.last, {'action': 'cancel', 'flow': 'old'});
  });
  testWidgets('房间快照按同一集归并版本，显示首选', (t) async {
    final room = Room.parse({
      'id': 'ABC',
      'files': [
        for (final i in [1, 2])
          {'episodeId': 'x', 'title': '电影', 'priority': i == 1 ? 100 : 0},
      ],
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceTab(
            library: true,
            room: room,
            preview: null,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    expect(find.text('电影'), findsWidgets);
    await tap(t, '2 个版本');
    await tap(t, '开始观看');
    await tap(t, '换源');
    expect(find.byType(ListTile), findsNWidgets(2));
    final preferred = find.ancestor(
      of: find.textContaining('首选'),
      matching: find.byType(ListTile),
    );
    expect(t.widget<ListTile>(preferred).selected, isTrue);
    expect(
      find.descendant(of: preferred, matching: find.textContaining('优先级 100')),
      findsOneWidget,
    );
  });
  testWidgets('房主配置匹配服务，提交后清除输入且不展示服务端错误正文', (t) async {
    final operations = <String>[];
    await t.pumpWidget(
      view((p) async {
        if (p['action'] == 'list') return {'drives': []};
        operations.add(p['op']);
        if (p['op'] == 'status') return {'configured': false};
        throw const SourceFailure('UNEXPECTED_PRIVATE_DETAIL');
      }),
    );
    await t.pumpAndSettle();
    await openManagement(t);
    await tap(t, 'TMDB 作品匹配');
    expect(t.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
    await t.enterText(find.byType(TextField), 'test-only');
    await tap(t, '保存配置');
    expect(operations, ['status', 'save']);
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.textContaining('UNEXPECTED_PRIVATE_DETAIL'), findsNothing);
  });
  testWidgets('过期二维码从界面清除，不能继续确认', (t) async {
    await t.pumpWidget(
      view(
        (p) async => p['action'] == 'list'
            ? {'drives': []}
            : {
                'flow': 'f',
                'remainingMs': 10000,
                'image': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              },
      ),
    );
    await t.pumpAndSettle();
    await chooseQuark(t);
    await tap(t, '获取夸克授权码');
    await t.pump(const Duration(seconds: 11));
    await t.pumpAndSettle();
    expect(find.textContaining('二维码已过期'), findsOneWidget);
    expect(find.text('已扫码，确认授权'), findsNothing);
  });

  testWidgets('115 扫码确认后调用 start115 并保存 provider', (t) async {
    final calls = <DriveData>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomDrive(
            roomId: '115',
            owner: true,
            pan115Qr: _Pan115QrFake(),
            request: (fields) async {
              calls.add(fields);
              return switch (fields['action']) {
                'start115' => {
                  'flow': 'flow-115',
                  'provider': '115',
                  'folders': [
                    {'name': '星辰影库', 'id': 'root-115'},
                  ],
                  'remainingMs': 300000,
                },
                'save' => {'saved': true, 'drive': 'drive-115'},
                _ => {'drives': []},
              };
            },
            openLibrary: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('添加片源'));
    await t.pumpAndSettle();
    await tap(t, '网盘');
    await tap(t, '115 网盘');
    expect(find.text('绑定 115'), findsOneWidget);
    await tap(t, '获取 115 授权码');
    expect(find.text('等待扫码'), findsOneWidget);
    await tap(t, '已扫码，确认授权');
    await t.pumpAndSettle();
    expect(calls.singleWhere((call) => call['action'] == 'start115'), {
      'action': 'start115',
      'qrcodeToken': 'uid_token_123',
      'loginApp': 'tv',
    });
    expect(find.text('已验证目录 · 星辰影库'), findsOneWidget);
    await tap(t, '保存绑定');
    expect(find.text('115 网盘'), findsOneWidget);
  });

  testWidgets('115 Cookie 提交前清空输入并只发送白名单字段', (t) async {
    final calls = <DriveData>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomDrive(
            roomId: '115-cookie',
            owner: true,
            request: (fields) async {
              calls.add(fields);
              return fields['action'] == 'start115'
                  ? {
                      'flow': 'flow-cookie',
                      'provider': '115',
                      'folders': [
                        {'name': '星辰影库', 'id': 'root-cookie'},
                      ],
                      'remainingMs': 300000,
                    }
                  : {'drives': []};
            },
            openLibrary: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('添加片源'));
    await t.pumpAndSettle();
    await tap(t, '网盘');
    await tap(t, '115 网盘');
    await tap(t, '备用 Cookie');
    final field = find.byType(TextField);
    final controller = t.widget<TextField>(field).controller!;
    await t.enterText(field, 'UID=u; CID=c; SEID=s; SECRET=drop');
    await tap(t, '使用 Cookie 绑定');
    await t.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(calls.singleWhere((call) => call['action'] == 'start115'), {
      'action': 'start115',
      'cookie': 'UID=u; CID=c; SEID=s',
    });
  });
  testWidgets('只在手动刷新时请求，缓存隔离，失败保留列表，返回不请求', (t) async {
    SharedPreferences.setMockInitialValues({});
    await DriveCache.prepare();
    final calls = <String>[];
    final waiting = Completer<DriveData>();
    Future<DriveData> request(DriveData fields) async {
      calls.add(fields['action']);
      if (fields['action'] == 'driveBrowse') {
        return {
          'items': [
            if (fields['folder'] == null)
              {'ref': 'folder', 'directory': true, 'name': '影片目录'},
          ],
        };
      }
      if (calls.length == 1) return waiting.future;
      throw const SourceFailure('BUSY');
    }

    Widget page(String scope) => MaterialApp(
      home: Scaffold(
        body: RoomDrive(
          key: ValueKey(scope),
          cacheScope: scope,
          roomId: 'ABC',
          owner: true,
          request: request,
          openLibrary: () {},
        ),
      ),
    );
    await t.pumpWidget(page('account1'));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await tap(t, '刷新片源');
    expect(calls, ['list']);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    waiting.complete({
      'drives': [
        {...binding, 'unused': 'not-persisted'},
      ],
    });
    await t.pumpAndSettle();
    expect(find.text('夸克网盘'), findsOneWidget);
    expect(DriveCache('account1', 'ABC', true).read()!.single, binding);
    expect(DriveCache('account1', 'DEF', true).read(), isNull);
    expect(DriveCache('account1', 'ABC', false).read(), isNull);
    await t.pumpWidget(page('account2'));
    await t.pumpAndSettle();
    expect(find.text('夸克网盘'), findsNothing);
    await t.pumpWidget(page('account1'));
    await t.pumpAndSettle();
    expect(find.text('夸克网盘'), findsOneWidget);
    expect(calls, ['list']);
    await openManagement(t);
    await tap(t, '刷新片源');
    expect(find.text('夸克网盘'), findsOneWidget);
    await tap(t, '夸克网盘');
    await tap(t, '影片目录');
    for (int i = 0; i < 2; i++) {
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
    }
    expect(calls, ['list', 'list', 'driveBrowse', 'driveBrowse']);
    expect(find.text('夸克网盘'), findsOneWidget);
  });
  testWidgets('真实片库分类、观看记录、多集归并和收藏', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final room = Room.parse({
      'id': 'ROOM',
      'playback': {'fileId': 'a', 'currentTime': 71, 'duration': 100},
      'files': [
        {
          'id': 'a',
          'title': '海上日出',
          'year': 2024,
          'genres': ['纪录片'],
        },
        {'id': 'b', 'title': '城市旅行', 'year': 2025, 'type': 'movie'},
        {
          'id': 'c',
          'work': 'series',
          'episodeId': 'ep1',
          'episode': 1,
          'workTitle': '湖边',
          'title': '湖边 S01E01',
        },
        {
          'id': 'd',
          'work': 'series',
          'episodeId': 'ep2',
          'episode': 2,
          'workTitle': '湖边',
          'title': '湖边 S01E02',
        },
      ],
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceTab(
            service: _LocalAccount(),
            library: true,
            preview: null,
            room: room,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('已观看 1 分 11 秒'), findsOneWidget);
    expect(find.text('2 集'), findsOneWidget);
    expect(find.text('雪线之上'), findsNothing);
    await tap(t, '按年份');
    expect(
      t.getTopLeft(find.text('城市旅行')).dx,
      lessThan(t.getTopLeft(find.text('湖边')).dx),
    );
    await t.tap(find.text('剧集').first);
    await t.pumpAndSettle();
    expect(find.text('城市旅行'), findsNothing);
    expect(find.text('湖边'), findsOneWidget);
    await tap(t, '湖边');
    await t.tap(find.byTooltip('收藏片目'));
    await t.pumpAndSettle();
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    await t.tap(find.byTooltip('返回'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('我的收藏'));
    await t.pumpAndSettle();
    expect(find.text('湖边'), findsOneWidget);
    expect(find.text('城市旅行'), findsNothing);
  });
}

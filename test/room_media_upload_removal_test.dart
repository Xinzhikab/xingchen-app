import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:sw_app/screens/admin.dart';
import 'package:sw_app/screens/room.dart';
import 'package:sw_app/session.dart';

class _AdminSocket extends io.Socket {
  _AdminSocket()
      : super(io.io('http://unused.test', <String, dynamic>{
          'autoConnect': false,
        }).io, '/', {}) {
    connected = true;
  }

  final requests = <Map<String, dynamic>>[];

  @override
  void emitWithAck(String event, dynamic data,
      {Function? ack, bool binary = false}) {
    requests.add(Map<String, dynamic>.from(data as Map));
    ack?.call({'success': true});
  }
}

void main() {
  final session = AppSession.I;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session.roomState = {'id': 'ROOM_A', 'name': '已有房间'};
    session.me = {'username': 'owner'};
    session.files = [];
    session.playback = {};
    session.socket = null;
    session.dio = null;
    session.baseUrl = '';
    session.sessionToken = null;
  });

  test('direct URLs only carry server credentials for the same origin', () {
    session.baseUrl = 'https://watch.test:8443';
    session.sessionToken = 'local-session';
    for (final path in ['/media/existing.mp4',
      'https://watch.test:8443/media/existing.mp4']) {
      expect(session.mediaUrlWithToken(path),
          'https://watch.test:8443/media/existing.mp4?syncwatch_token=local-session');
      expect(session.mediaHeadersFor(path)['Authorization'], 'Bearer local-session');
    }
    for (final url in [
      'https://cdn.test/video.mp4?auth_key=external#part',
      'https://watch.test.evil.test/video.mp4',
      'https://watch.test/video.mp4',
      'http://watch.test:8443/video.mp4',
    ]) {
      expect(session.mediaUrlWithToken(url), url);
      expect(session.mediaHeadersFor(url), isEmpty);
    }
  });

  tearDown(() {
    session.socket = null;
    session.dio?.close(force: true);
    session.dio = null;
    session.roomState = {};
    session.me = {};
    session.files = [];
  });

  test('saving room settings sends only active settings and retains room data',
      () async {
    final socket = _AdminSocket();
    session.socket = socket;
    session.roomState['coverUrl'] = '/existing-cover.png';
    final result = await session.setRoom(
      roomName: '新名称', maxUsers: 12, allowGuests: false,
    );
    expect(result['success'], isTrue);
    expect(socket.requests.single, {
      'action': 'set-room', 'roomName': '新名称',
      'maxUsers': 12, 'allowGuests': false,
    });
    expect(session.roomState['id'], 'ROOM_A');
    expect(session.roomState['coverUrl'], '/existing-cover.png');
    expect(session.roomState['name'], '新名称');
    expect(session.roomState['allowGuests'], isFalse);
  });

  testWidgets('admin keeps room settings without upload approval controls',
      (tester) async {
    session.roomState['requireUploadApproval'] = true;
    session.files = [
      {'id': 'pending-file', 'originalName': '待审视频.mp4', 'status': 'pending'},
    ];
    await tester.pumpWidget(const MaterialApp(home: AdminScreen()));
    await tester.pump();
    expect(find.text('保存房间设置'), findsOneWidget);
    expect(find.text('允许游客进入'), findsOneWidget);
    expect(find.textContaining('上传'), findsNothing);
    expect(find.text('待审视频.mp4'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, -650));
    await tester.pump();
    expect(find.textContaining('上传审核'), findsNothing);
    expect(find.text('待审视频.mp4'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('room library refreshes existing videos without upload entry',
      (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var reads = 0;
    final dio = Dio(BaseOptions(baseUrl: 'http://local.test'));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.method, 'GET');
      expect(options.path, '/api/files');
      reads++;
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: [
        {'id': 'existing', 'originalName': '已有视频.mp4', 'category': 'video'},
      ]));
    }));
    session.dio = dio;
    await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
    await tester.pump();
    await tester.tap(find.text('换片投票 ›'));
    await tester.pump();
    expect(find.text('可贴链接解析播放，或刷新已有片库'), findsOneWidget);
    expect(find.text('上传到房间'), findsNothing);
    expect(find.byIcon(Icons.upload_file), findsNothing);
    await tester.tap(find.text('刷新').first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads, 1);
    expect(find.text('已有视频.mp4'), findsWidgets);
    expect(session.fileById('existing'), isNotNull);
    expect(find.text('1 部'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

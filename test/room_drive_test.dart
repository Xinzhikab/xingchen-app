import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/room_drive.dart';
import 'package:sw_app/screens/tmdb_key.dart';
import 'package:sw_app/library_upload.dart';
import 'package:sw_app/drive_scan.dart';

void main() {
  testWidgets('跨房后丢弃迟到的服务端扫描报告并停止轮询', (tester) async {
    final session = ValueNotifier(true);
    final task = DriveScan.of(session);
    final late = Completer<Entry>();
    final actions = <String>[];
    final job = task.start(
      drive: 'd',
      serverMode: 'incremental',
      valid: () => session.value,
      call: (body) async {
        actions.add(body['action']);
        if (body['action'] == 'scanStart')
          return {'success': true, 'started': true};
        return late.future;
      },
    );
    await tester.pump();
    expect(actions, ['scanStart', 'report']);
    session.value = false;
    session.value = true;
    late.complete({
      'success': true,
      'report': {'state': 'running'},
    });
    await expectLater(job, throwsStateError);
    await tester.pump(const Duration(seconds: 6));
    expect(actions, ['scanStart', 'report']);
    expect(task.message, isNull);
    expect(task.running, false);
  });
  testWidgets('新版网盘用服务端增量扫描，显示差异，支持关闭定时和强制全扫', (tester) async {
    final session = ValueNotifier(true);
    final calls = <Entry>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          session: session,
          valid: () => session.value,
          drive: 'd',
          initialAction: 'scan',
          call: (body) async {
            calls.add(body);
            return {
              'success': true,
              'drives': [
                {'drive': 'd', 'name': '影库', 'scanEveryHours': 6},
              ],
              'scanEveryHours': 0,
              'started': true,
              'report': {
                'state': 'complete',
                'mode': 'incremental',
                'waiting': 0,
                'reusedDirectories': 4,
                'delta': {
                  'added': 2,
                  'changed': 1,
                  'removed': 0,
                  'unchanged': 6,
                },
              },
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls.map((c) => c['action']), ['list', 'scanStart', 'report']);
    expect(calls[1]['mode'], 'incremental');
    expect(find.textContaining('新增 2'), findsOneWidget);
    expect(find.textContaining('复用 4 个目录'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(calls.last, {
      'action': 'scanSchedule',
      'drive': 'd',
      'enabled': false,
    });
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byTooltip('管理网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全量扫描'));
    await tester.pumpAndSettle();
    expect(calls[calls.length - 2], {
      'action': 'scanStart',
      'drive': 'd',
      'mode': 'full',
    });
  });
  for (final revoke in [false, true]) {
    testWidgets('返回片源页扫描继续，撤权后即使恢复也不再提交 revoke=$revoke', (tester) async {
      final session = ValueNotifier(true);
      final page = Completer<Entry>();
      final actions = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: RoomDrivePage(
            session: session,
            valid: () => session.value,
            drive: 'd',
            initialAction: 'scan',
            call: (body) async {
              actions.add(body['action']);
              if (body['action'] == 'page') return page.future;
              return {
                'success': true,
                'scan': 'scan',
                'root': 'root',
                'drives': [
                  {'drive': 'd', 'name': '影库'},
                ],
                'report': {'state': 'complete', 'waiting': 0},
              };
            },
          ),
        ),
      );
      await tester.pump();
      expect(actions, ['list', 'scan', 'page']);
      await tester.pumpWidget(const SizedBox.shrink());
      final task = DriveScan.of(session);
      expect(task.running, true);
      if (revoke) {
        session.value = false;
        session.value = true;
      }
      page.complete({'success': true, 'items': []});
      await tester.pumpAndSettle();
      expect(task.running, false);
      expect(actions, [
        'list',
        'scan',
        'page',
        if (!revoke) ...['stage', 'commit'],
      ]);
      if (revoke) {
        expect(task.message, isNull);
      } else {
        expect(task.message, contains('完成'));
      }
      task.clear();
      session.dispose();
    });
  }

  testWidgets('手动扫描由服务器连续补两部，查询只传类型和编号', (tester) async {
    final ops = <String>[], saved = <String>[], queries = <String>[];
    final sent = <Map>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          owner: true,
          session: ValueNotifier(true),
          valid: () => true,
          tmdbCall: (p) async {
            ops.add(p['op']);
            if (p['op'] == 'status') {
              return {'success': true, 'configured': true};
            }
            expect(p, {'op': 'lookup', 'type': 'movie', 'id': p['id']});
            queries.add(p['id']);
            return {
              'success': true,
              'items': [
                {'external': 'movie:${p["id"]}', 'title': '示例'},
              ],
            };
          },
          call: (p) async {
            sent.add(p);
            if (p['action'] == 'metadata') saved.add(p['metadata']['external']);
            return {
              'success': true,
              'scan': 's',
              'root': 'r',
              'drives': [
                {'name': '影库', 'drive': 'd'},
              ],
              'report': {'state': 'complete', 'waiting': 2, 'files': 2},
              'items': [
                for (final id in ['1', '2'])
                  if (p['action'] == 'page')
                    {'name': '[M][$id] 示例.mp4', 'ref': id, 'dir': false}
                  else
                    {'external': 'movie:$id'},
              ],
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新扫描'));
    await tester.pumpAndSettle();
    expect(ops, ['lookup', 'lookup']);
    expect(queries, ['1', '2']);
    expect(saved, ['movie:1', 'movie:2']);
    expect(sent.toString(), isNot(contains('synthetic-private')));
    expect(find.textContaining('待补资料 0 部'), findsOneWidget);
  });
  testWidgets('旧服不支持保存时仍能临时填入，输入和原始错误都不回显', (tester) async {
    final ops = <String>[];
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TmdbKeyField(
            controller: input,
            busy: false,
            valid: () => true,
            call: (p) async {
              ops.add(p['op']);
              if (p['op'] == 'save') throw StateError('sensitive-error');
              return {'success': false, 'code': 'INVALID_INPUT'};
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前服务器尚不支持保存'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'synthetic-temporary');
    expect(
      tester.widget<TextField>(find.byType(TextField).first).obscureText,
      isTrue,
    );
    await tester.tap(find.text('保存到服务器'));
    await tester.pumpAndSettle();
    expect(ops, ['status', 'save']);
    expect(find.textContaining('sensitive-error'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'synthetic-temporary',
    );
  });

  testWidgets('服务器查询时切房，旧房资料不得继续上传', (tester) async {
    final read = Completer<Map<String, dynamic>>();
    final session = ValueNotifier(true);
    var queries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          session: session,
          valid: () => session.value,
          owner: true,
          tmdbCall: (p) async => p['op'] == 'lookup'
              ? read.future
              : {'success': true, 'configured': true},
          call: (body) async {
            if (body['action'] == 'metadata') queries++;
            return {
              'success': true,
              'drives': [
                {'name': '影库', 'drive': 'd'},
              ],
              'report': {'state': 'complete', 'waiting': 1},
              'items': [
                {'external': 'movie:12'},
              ],
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描报告'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pump();
    session.value = false;
    read.complete({
      'success': true,
      'items': [
        {'external': 'movie:12', 'title': '示例'},
      ],
    });
    await tester.pumpAndSettle();
    expect(queries, 0);
    expect(find.textContaining('房间或权限已变化'), findsOneWidget);
  });
  testWidgets('房主显式保存，重开按需查询，更新和清除不把密钥带进网盘请求', (tester) async {
    String? saved;
    final ops = <String>[];
    final driveCalls = <Map>[];
    final session = ValueNotifier(true);
    var lookedUp = false;
    Future<void> open({bool owner = true, bool drive = false}) async {
      final input = TextEditingController();
      addTearDown(input.dispose);
      Future<Map<String, dynamic>> tmdbCall(Map<String, dynamic> p) async {
        ops.add(p['op']);
        if (p['op'] == 'save') saved = p['key'];
        if (p['op'] == 'clear') saved = null;
        if (p['op'] == 'lookup') {
          expect(saved, 'synthetic-second');
          expect(p, {'op': 'lookup', 'type': 'movie', 'id': '12'});
          lookedUp = true;
          return {
            'success': true,
            'items': [
              {'external': 'movie:12', 'title': '示例'},
            ],
          };
        }
        return {'success': true, 'configured': saved != null};
      }

      await tester.pumpWidget(
        MaterialApp(
          home: !drive && owner
              ? Scaffold(
                  body: TmdbKeyField(
                    key: UniqueKey(),
                    controller: input,
                    call: tmdbCall,
                    busy: false,
                    valid: () => true,
                  ),
                )
              : RoomDrivePage(
                  key: UniqueKey(),
                  owner: owner,
                  session: session,
                  valid: () => session.value,
                  tmdbCall: tmdbCall,
                  call: (p) async {
                    driveCalls.add(p);
                    return {
                      'success': true,
                      'drives': [
                        {'drive': 'd', 'name': '网盘'},
                      ],
                      'report': {
                        'state': 'complete',
                        'waiting': lookedUp ? 0 : 1,
                      },
                      'items': [
                        {'external': 'movie:12'},
                      ],
                    };
                  },
                ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open();
    await tester.enterText(find.byType(TextField).first, 'synthetic-first');
    expect(ops, ['status']);
    await tester.tap(find.text('保存到服务器'));
    await tester.pumpAndSettle();
    expect(saved, 'synthetic-first');
    await tester.enterText(find.byType(TextField).first, 'synthetic-second');
    await tester.tap(find.text('更新服务器凭据'));
    await tester.pumpAndSettle();
    await open();
    expect(find.textContaining('本房已保存'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    expect(ops, ['status', 'save', 'save', 'status']);
    await open(drive: true);
    await tester.tap(find.byTooltip('管理网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描报告'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(ops.last, 'lookup');
    expect(lookedUp, true);
    expect(driveCalls.toString(), isNot(contains('synthetic-')));
    await open();
    await tester.ensureVisible(find.text('清除'));
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    await open(owner: false);
    expect(ops.last, 'clear');
    expect(find.text('保存到服务器'), findsNothing);
  });
  testWidgets('补资料区分服务器查询失败和上传失败', (tester) async {
    final calls = <Map>[];
    String? failure;
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          owner: true,
          session: ValueNotifier(true),
          valid: () => true,
          tmdbCall: (p) async {
            if (p['op'] == 'status') {
              return {'success': true, 'configured': true};
            }
            if (failure != null) return {'success': false, 'code': failure};
            return {
              'success': true,
              'items': [
                {'external': 'movie:12', 'title': '示例'},
              ],
            };
          },
          call: (body) async {
            calls.add(body);
            return {
              'success': body['action'] != 'metadata',
              'drives': [
                {'name': '影库', 'drive': 'd'},
              ],
              'report': {'state': 'complete', 'waiting': 1},
              'items': [
                {'external': 'movie:12'},
              ],
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描报告'));
    await tester.pumpAndSettle();
    for (final (code, reason) in [
      ('TMDB_CREDENTIALS', TmdbFailure.credentials),
      ('TMDB_MISSING', TmdbFailure.missing),
      ('TMDB_LIMITED', TmdbFailure.limited),
      ('TMDB_NETWORK', TmdbFailure.network),
      ('SOURCE_CREDENTIALS_REQUIRED', TmdbFailure.requiredKey),
      (null, null),
    ]) {
      failure = code;
      final retry = find.text('重试');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.textContaining(reason?.message ?? '上传到房间失败'), findsOneWidget);
    }
    expect(calls.where((c) => c['action'] == 'metadata'), hasLength(1));
    expect(calls.toString(), isNot(contains('synthetic-key')));
  });
  testWidgets('夸克报设备数超限时保留当前申请，不提示修改影库或自动重扫', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          session: ValueNotifier(true),
          valid: () => true,
          call: (body) async {
            actions.add(body['action'] as String);
            if (body['action'] == 'confirm') {
              return {'success': false, 'code': 'QUARK_DEVICE_LIMIT'};
            }
            return {
              'success': true,
              'drives': [],
              'flow': 'flow',
              'image': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码绑定夸克网盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已扫码，检查星辰影库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('设备数超限'), findsOneWidget);
    expect(find.textContaining('网盘使用权限'), findsOneWidget);
    expect(find.textContaining('无法访问影库'), findsNothing);
    expect(find.text('绑定星辰影库'), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(actions, ['list', 'start', 'confirm']);
    await tester.tap(find.text('重新检查本次授权'));
    await tester.pumpAndSettle();
    expect(actions, ['list', 'start', 'confirm', 'confirm']);
    await tester.ensureVisible(find.text('取消绑定'));
    await tester.tap(find.text('取消绑定'));
    await tester.pumpAndSettle();
    expect(actions.last, 'cancel');
    expect(find.text('扫码绑定夸克网盘'), findsOneWidget);
    expect(find.text('重新检查本次授权'), findsNothing);
  });

  for (final disconnect in [false, true]) {
    testWidgets('单项补资料，切房中止=$disconnect', (tester) async {
      final session = ValueNotifier(true);
      final calls = <Map>[];
      var saved = false;
      await tester.pumpWidget(
        MaterialApp(
          home: RoomDrivePage(
            owner: true,
            session: session,
            valid: () => session.value,
            tmdbCall: (p) async {
              if (p['op'] == 'status') {
                return {'success': true, 'configured': true};
              }
              expect(p, {'op': 'lookup', 'type': 'tv', 'id': '12'});
              if (disconnect) session.value = false;
              return {
                'success': true,
                'items': [
                  {'external': 'tv:12', 'title': '示例'},
                ],
              };
            },
            call: (p) async {
              calls.add(p);
              return {
                'success': true,
                'drives': [
                  {'name': '影库', 'drive': 'd'},
                ],
                'report': {'state': 'complete', 'waiting': saved ? 1 : 2},
                'items': [
                  if (!saved) {'external': 'tv:12'},
                  {'external': 'movie:32'},
                ],
                if (p['action'] == 'metadata') 'saved': (saved = true),
              };
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理网盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫描报告'));
      await tester.pumpAndSettle();
      final retry = find.text('重试').first;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(saved, !disconnect);
      expect(calls.toString(), isNot(contains('local')));
      expect(calls.map((p) => p['action']), [
        'list',
        'report',
        'missing',
        if (!disconnect) ...['metadata', 'report', 'missing'],
      ]);
      if (!disconnect) expect(find.text('扫描已上传，待补资料 1 部'), findsOneWidget);
    });
  }
  testWidgets('退出扫码页后才收到二维码时清理本次申请', (tester) async {
    final reply = Completer<Map<String, dynamic>>();
    final calls = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDrivePage(
          session: ValueNotifier(true),
          valid: () => true,
          call: (p) async {
            calls.add(p);
            if (p['action'] == 'start') return reply.future;
            return {'success': true, 'drives': []};
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码绑定夸克网盘'));
    await tester.pumpWidget(const SizedBox.shrink());
    reply.complete({'success': true, 'flow': 'late'});
    await tester.pump();
    expect(calls.last, {'action': 'cancel', 'flow': 'late'});
  });
  for (final unbind in [true, false]) {
    testWidgets(unbind ? '解绑需确认且只发绑定标识' : '换绑取消不修改旧挂载', (tester) async {
      final requests = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: RoomDrivePage(
            session: ValueNotifier(true),
            valid: () => true,
            call: (body) async {
              requests.add(body);
              return {
                'success': true,
                'drives': [
                  {'name': '家庭影院', 'drive': 'binding-id'},
                ],
              };
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理网盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(unbind ? '解除绑定' : '重新扫码换绑'));
      await tester.pumpAndSettle();
      expect(requests.length, 1);
      await tester.tap(find.text(unbind ? '确认解绑' : '取消'));
      await tester.pumpAndSettle();
      if (unbind) {
        expect(requests.last, {'action': 'unbind', 'drive': 'binding-id'});
      } else {
        expect(requests.length, 1);
        expect(find.text('家庭影院'), findsOneWidget);
      }
    });
  }
  for (final revoke in [false, true]) {
    testWidgets(revoke ? '撤销权限清空扫码页' : '固定影库仅提交服务端目录标识', (tester) async {
      final scope = ValueNotifier(true);
      final requests = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: RoomDrivePage(
            session: scope,
            valid: () => scope.value,
            call: (body) async {
              requests.add(body);
              return {
                'success': true,
                'drives': [],
                'flow': 'flow',
                'image': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
                'folders': body['action'] == 'confirm'
                    ? [
                        {'id': 'opaque', 'name': '星辰影库'},
                      ]
                    : [],
              };
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫码绑定夸克网盘'));
      await tester.pumpAndSettle();
      if (revoke) {
        scope.value = false;
        await tester.pump();
        expect(find.textContaining('权限已变化'), findsOneWidget);
        expect(find.byType(Image), findsNothing);
        expect(requests.length, 2);
        return;
      }
      await tester.tap(find.text('已扫码，检查星辰影库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('绑定星辰影库'));
      await tester.pumpAndSettle();
      expect(requests.last, {
        'action': 'save',
        'folder': 'opaque',
        'flow': 'flow',
        'name': '我的夸克',
      });
    });
  }
}

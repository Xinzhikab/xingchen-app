import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/source_list.dart';
import 'package:xingchen/sources.dart';
import 'package:xingchen/room.dart';

void main() {
  testWidgets('片源加号保留网盘、网络、IPTV 并提供新直播和视频入口', (tester) async {
    final room = Room.parse({
      'id': 'R',
      'files': [
        {'id': 'local', 'title': 'IPTV 测试', 'isLive': true},
      ],
    })!;
    String? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: addSourceButton((context) async {
              choice = await showSourceMenu(
                context,
                network: true,
                live: true,
                party: true,
              );
              if (context.mounted && choice == 'live') {
                await showLive(
                  context,
                  room,
                  preview: false,
                  openPlayer: () {},
                );
              }
            }),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('添加片源'));
    await tester.pumpAndSettle();
    final titles = ['网盘', '网络片源分组', '直播', 'B站视频一起看'];
    final badges = [
      (Icons.cloud_rounded, const Color(0xff4a88ff)),
      (Icons.auto_awesome, const Color(0xff7550c5)),
      (Icons.live_tv, const Color(0xffcf4069)),
      (Icons.smart_display_rounded, const Color(0xfffb7299)),
    ];
    double? titleX, badgeX;
    for (final (index, title) in titles.indexed) {
      final text = find.text(title);
      final tile = tester.widget<ListTile>(
        find.ancestor(of: text, matching: find.byType(ListTile)),
      );
      final badge = tile.leading! as Container;
      final decoration = badge.decoration! as BoxDecoration;
      final (glyph, color) = badges[index];
      expect(tester.getSize(find.byWidget(badge)), const Size(48, 48));
      expect(decoration.borderRadius, BorderRadius.circular(16));
      expect(decoration.color, color.withValues(alpha: .11));
      expect(decoration.gradient, isNull);
      final icon = badge.child! as Icon;
      expect((icon.icon, icon.color, icon.size), (glyph, color, 26));
      titleX ??= tester.getTopLeft(text).dx;
      badgeX ??= tester.getTopLeft(find.byWidget(badge)).dx;
      expect(tester.getTopLeft(text).dx, titleX);
      expect(tester.getTopLeft(find.byWidget(badge)).dx, badgeX);
    }
    final quark = sourceIcon('夸克网盘') as Container;
    expect(quark.constraints, BoxConstraints.tight(const Size(48, 48)));
    expect(
      quark.decoration,
      (tester
                  .widget<ListTile>(
                    find.ancestor(
                      of: find.text('网盘'),
                      matching: find.byType(ListTile),
                    ),
                  )
                  .leading!
              as Container)
          .decoration,
    );
    await tester.tap(find.text('直播'));
    await tester.pumpAndSettle();
    expect(find.text('SimpleLive 直播广场'), findsOneWidget);
    expect(find.text('IPTV 测试'), findsOneWidget);
    Navigator.pop(tester.element(find.text('IPTV 测试')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加片源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B站视频一起看'));
    await tester.pumpAndSettle();
    expect(choice, 'bili');
  });

  test('发布预演不加载本机环境文件、不打印环境变量、不改版本', () async {
    final dir = await Directory.systemTemp.createTemp('xc-dry-');
    addTearDown(() => dir.delete(recursive: true));
    final marker = File('${dir.path}/loaded');
    await File('${dir.path}/.xingchen_dandan.env')
        .writeAsString(r'touch "$HOME/loaded"');
    final pubspec = File('pubspec.yaml');
    final before = await pubspec.readAsString();
    final result = await Process.run(
      'bash',
      [
        '-c',
        r'''
        function gh() { echo Xinzhikab/xingchen-app; }
        function git() { echo feature/source-picker; }
        source ../scripts/release_android.sh --dry-run
      ''',
      ],
      environment: {
        'HOME': dir.path,
        'FLUTTER_BIN': Platform.resolvedExecutable,
        'DANDANAPI_APPID': 'test-marker-a',
        'DANDANAPI_KEY': 'test-marker-b',
      },
    );
    expect(result.exitCode, 0);
    expect(result.stdout, contains('[dry-run]'));
    expect((result.stdout + result.stderr).contains('test-marker'), isFalse);
    expect(marker.existsSync(), isFalse);
    expect(await pubspec.readAsString(), before);
  });
}

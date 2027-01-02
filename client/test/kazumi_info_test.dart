import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/info/info_page.dart';
import 'package:xingchen/kazumi/bean/card/bangumi_info_card.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/room.dart';

void main() {
  testWidgets('详情单一资料卡，五页切换，开始观看只打开底表', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: InfoPage(
          room: Room.parse({'id': 'A'})!,
          item: LibraryEntry(
            [
              {'title': '旅程'},
            ],
            {
              'year': 2025,
              'runtime': 110,
              'rating': 8.6,
              'genres': ['剧情', '旅行'],
              'overview': '两位朋友搭上了穿越群山的末班列车。',
              'cast': ['演员甲'],
              'directors': ['导演乙'],
              'comments': [
                {'content': '短评丙'},
              ],
              'relations': [
                {'title': '旅程续篇'},
              ],
            },
          ),
          favorite: () async => true,
          playback: (_, entry) => const Material(child: Text('选择片源')),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(BangumiInfoCardV), findsOneWidget);
    expect(find.text('旅程'), findsOneWidget);
    expect(find.text('8.6'), findsOneWidget);
    expect(find.text('选择片源'), findsNothing);
    for (final (label, content) in [
      ('吐槽', '短评丙'),
      ('角色', '演员甲'),
      ('关联', '旅程续篇'),
      ('制作人员', '导演乙'),
      ('概览', '简介'),
    ]) {
      await t.ensureVisible(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.text(content).hitTestable(), findsOneWidget);
    }
    await t.tap(find.text('开始观看'));
    await t.pumpAndSettle();
    expect(find.text('选择片源'), findsOneWidget);
  });
  testWidgets('窄屏大字号折叠后只有一个片名且可返回', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    const title = '旅程里的长片名和第二行标题';
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: InfoPage(
          room: Room.parse({'id': 'A'})!,
          item: LibraryEntry(
            [
              {'title': title},
            ],
            {'overview': '沿山路前进。' * 150},
          ),
          favorite: () async => true,
          playback: (_, entry) => const SizedBox(),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
    await t.dragFrom(const Offset(150, 525), const Offset(0, -430));
    await t.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
    expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
    expect(find.byTooltip('收藏片目').hitTestable(), findsOneWidget);
  });
}

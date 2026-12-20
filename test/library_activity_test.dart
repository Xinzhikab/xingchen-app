import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/source_v2.dart';

import 'source_v2_test.dart' show resource, bind;

class ActivitySource extends SourceV2Controller {
  ActivitySource(SourceV2Post post) : super(post: post);
  @override
  bool get libraryActivity => true;
}

void main() {
  test('收藏分页及仅看更新，旧确认不清新提醒，切房丢弃迟到响应', () async {
    SharedPreferences.setMockInitialValues({});
    final ack = Completer<Map<String, dynamic>>();
    var notice = 'a';
    final source = ActivitySource((action, body) async {
      if (action == 'list') {
        return {
          'success': true,
          'entries': [
            {...resource(), 'work': 'w'},
          ],
        };
      }
      switch (body['op']) {
        case 'favorites':
          return {
            'success': true,
            'items': body['after'] == null
                ? []
                : [
                    {'work': 'w'},
                  ],
            'next': body['after'] == null ? 'next' : null,
          };
        case 'updates':
          return {
            'success': true,
            'items': [
              {
                'work': 'w',
                'notice': notice,
                'newEpisodes': 2,
                'restored': true,
              },
            ],
          };
        case 'ack':
          return ack.future;
        default:
          return {'success': true, 'items': []};
      }
    });
    bind(source);
    final library = LibrarySources(source)..bindIdentity('s', 'a', 'A');
    addTearDown(source.dispose);
    addTearDown(library.dispose);
    await library.refresh();
    final r = library.resources.single;
    expect(library.isFavorite(r), true);
    expect(library.updateLabel(r), '新增 2 集');
    library.onlyUpdates = true;
    final pending = library.readNotice(r);
    notice = 'b';
    await library.loadUpdates();
    ack.complete({'success': true});
    await pending;
    expect(library.updateLabel(r), '新增 2 集');
    final late = library.loadUpdates();
    library.bindIdentity('s', 'a', 'B');
    await late;
    expect(library.notices, isEmpty);
    expect(library.resources, isEmpty);
  });

  test('重新打开保留本集时长，删除后迟到的进度不会复活，换房不复用时长', () async {
    SharedPreferences.setMockInitialValues({});
    final late = Completer<LibraryRow>();
    var delay = false;
    final row = <String, dynamic>{
      'work': 'w',
      'episodeId': 's1e2',
      'updated': 120,
      'seconds': 90,
    };
    final source = ActivitySource((action, body) async {
      if (action == 'list') {
        return {
          'success': true,
          'entries': [
            {...resource(), 'work': 'w'},
          ],
        };
      }
      if (body['op'] == 'checkpoint') {
        if (delay) return late.future;
        return {'success': true, ...row};
      }
      return {
        'success': true,
        'items': [if (body['op'].toString().startsWith('history')) row],
      };
    });
    bind(source);
    addTearDown(source.dispose);
    final initial = LibrarySources(source)..bindIdentity('s', 'a', 'A');
    await initial.refresh();
    await initial.checkpoint(initial.resources.single.id, 3, false, 360);
    await Future<void>.delayed(Duration.zero);
    initial.dispose();
    final reopened = LibrarySources(source)..bindIdentity('s', 'a', 'A');
    addTearDown(reopened.dispose);
    await reopened.refresh();
    expect(reopened.historyRows.single['duration'], 360);
    row['seconds'] = 34872;
    await reopened.checkpoint(reopened.resources.single.id, 3, false, 360);
    expect(reopened.historyRows.single['seconds'], 90);
    await reopened.loadHistory();
    expect(reopened.historyRows, isEmpty);
    row['seconds'] = 90;
    await reopened.loadHistory();
    expect(reopened.historyRows.single['seconds'], 90);
    delay = true;
    final pending = reopened.checkpoint(
      reopened.resources.single.id,
      3,
      false,
      360,
    );
    reopened.forgetHistory([row]);
    late.complete({'success': true, ...row});
    await pending;
    expect(reopened.episodeHistory, isEmpty);
    expect(reopened.historyRows, isEmpty);
    row['updated'] = 121;
    delay = false;
    await reopened.checkpoint(reopened.resources.single.id, 3, false, 360);
    expect(reopened.historyRows.single['updated'], 121);
    reopened.bindIdentity('s', 'a', 'B');
    await reopened.refresh();
    expect(reopened.historyRows.single['duration'], isNull);
  });

  test('全部已读按千条分批，只清理成功的快照，保留确认期间新增的提醒', () async {
    SharedPreferences.setMockInitialValues({});
    final batches = <int>[];
    final source = ActivitySource((action, body) async {
      if (action == 'list') {
        return {
          'success': true,
          'entries': [resource()],
        };
      }
      if (body['op'] == 'ack-all') {
        batches.add((body['notices'] as List).length);
        return {'success': batches.length == 1};
      }
      return {'success': true, 'items': []};
    });
    bind(source);
    final model = LibrarySources(source)..bindIdentity('s', 'a', 'A');
    addTearDown(source.dispose);
    addTearDown(model.dispose);
    await model.refresh();
    final ids = List.generate(1001, (i) => 'id-$i');
    model.notices = {
      for (final id in ids) id: {'notice': id},
    };
    model.notices[ids.first] = {'notice': 'new'};
    expect(await model.markRead(ids), false);
    expect(batches, [1000, 1]);
    expect(model.notices.keys, unorderedEquals([ids.first, ids.last]));
  });
}

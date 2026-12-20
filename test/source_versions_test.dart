import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/source_versions.dart';

void main() {
  test('同集先回退到网盘，择优结果和延时不得混入其他集', () {
    final v = SourceVersions()
      ..bind('A', 'a', [
        for (final id in ['a', 'b', 'c', 'd'])
          <String, dynamic>{
            'id': id,
            'work': 'work',
            'episodeId': id == 'd' ? 'other' : 'ep',
            'priority': id == 'b' ? 10 : 0,
            'provider': id == 'c' ? 'openlist' : 'kazumi',
          },
      ]);
    expect(v.fallback(), true);
    expect(v.current, 'c');
    expect(v.smartWinner({'success': true, 'resourceId': 'd'}), isNull);
    expect(
      v.smartWinner({
        'success': true,
        'resourceId': 'b',
        'probes': [
          for (final id in ['b', 'd'])
            {'resourceId': id, 'available': true, 'latencyMs': 30},
          {'resourceId': 'a', 'available': false, 'latencyMs': 1},
        ],
      }),
      'b',
    );
    expect(v.latency, {'b': 30});
    expect(v.current, 'c');
  });
  test('同集换源、偏移双向换算、按优先级回退、撤权切房清空', () {
    final v = SourceVersions();
    final files = [
      for (final id in ['a', 'b', 'c', 'd'])
        <String, dynamic>{
          'id': id,
          'work': 'one',
          'episodeId': id == 'd' ? 'other' : 'ep',
          'priority': id == 'c' ? 10 : 0,
          'delayMs': id == 'c' ? 2000 : 0,
        },
    ];
    void bind(String scope) => v.bind(scope, 'a', files);
    bind('one');
    expect(v.current, 'a');
    expect(v.choose('d'), false);
    expect(v.fallback(), true);
    expect(v.current, 'c');
    expect(v.toMedia(30), 32);
    expect(v.toRoom(32), 30);
    bind('one');
    expect(v.fallback(), true);
    expect(v.current, 'b');
    expect(v.fallback(), false);
    expect(v.choose('c'), true);
    files.removeAt(2);
    bind('one');
    expect(v.current, 'a');
    v.choose('b');
    bind('two');
    expect(v.current, 'a');
    expect(v.toRoom(32), 32);
    v.bind('two', 'a', []);
    expect(v.fallback(), false);
  });
}

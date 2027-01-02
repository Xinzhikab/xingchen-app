import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/playback_codec_hints.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('杜比视界模式持久化并隔离账号房间代次文件，旧值仍为普通软解', () async {
    final hints = PlaybackCodecHints();
    const file = {'id': 'private-film', 'url': 'private-url'};
    final scope = PlaybackCodecHints.roomScope('account-A/room-A', 7)!;
    await hints.markPreferSoftware(
      scope,
      file,
      mode: MpvFallbackMode.dolbyVision,
    );
    await hints.markPreferSoftware(scope, {'id': 'hi10p'});
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(prefs.getKeys().single)!;
    expect(saved.first, matches(RegExp(r'^[a-f0-9]{64}:dolbyVision$')));
    expect(saved.last, matches(RegExp(r'^[a-f0-9]{64}$')));
    expect(saved.join(), isNot(contains('private')));

    final restored = PlaybackCodecHints();
    await restored.prepare();
    expect(restored.preferredMpvMode(scope, file), MpvFallbackMode.dolbyVision);
    expect(
      restored.preferredMpvMode(scope, {'id': 'hi10p'}),
      MpvFallbackMode.software,
    );
    for (final other in [
      PlaybackCodecHints.roomScope('account-B/room-A', 7)!,
      PlaybackCodecHints.roomScope('account-A/room-B', 7)!,
      PlaybackCodecHints.roomScope('account-A/room-A', 8)!,
    ]) {
      expect(restored.preferredMpvMode(other, file), isNull);
    }
    expect(restored.preferredMpvMode(scope, {'id': 'other'}), isNull);
    // Clearing before load completes also removes the typed hint on disk.
    final clearing = PlaybackCodecHints();
    final preparing = clearing.prepare();
    await clearing.clearHint(scope, file);
    await preparing;
    final reopened = PlaybackCodecHints();
    await reopened.prepare();
    expect(reopened.preferredMpvMode(scope, file), isNull);
    expect(
      reopened.preferredMpvMode(scope, {'id': 'hi10p'}),
      MpvFallbackMode.software,
    );
  });

  test('记忆仅匹配当前账号房间与文件 ID，磁盘只保存摘要', () async {
    final hints = PlaybackCodecHints();
    await hints.prepare();
    const vc1 = {'id': 'vc1-private', 'work': 'series', 'url': 'secret-url'};
    const avc = {'id': 'avc-private', 'work': 'series'};
    await hints.markPreferSoftware('account-A/room-A', vc1);
    expect(hints.shouldPreferSoftware('account-A/room-A', vc1), isTrue);
    expect(hints.shouldPreferSoftware('account-A/room-A', avc), isFalse);
    expect(hints.shouldPreferSoftware('account-A/room-B', vc1), isFalse);
    expect(hints.shouldPreferSoftware('account-B/room-A', vc1), isFalse);
    await hints.markPreferSoftware('account-A/room-A', {'work': 'series'});
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(prefs.getKeys().single)!;
    expect(stored, hasLength(1));
    expect(stored.single, matches(RegExp(r'^[a-f0-9]{64}$')));

    final restored = PlaybackCodecHints();
    await restored.prepare();
    expect(
      restored.shouldPreferSoftware('account-A/room-A', {
        'fileId': 'vc1-private',
      }),
      isTrue,
    );
    await restored.clearHint('account-A/room-A', vc1);
    expect(restored.shouldPreferSoftware('account-A/room-A', vc1), isFalse);
    final reopened = PlaybackCodecHints();
    await reopened.prepare();
    expect(reopened.shouldPreferSoftware('account-A/room-A', vc1), isFalse);
  });

  test('同房同文件重建房间后不继承旧代次软解记忆', () async {
    const file = {'id': 'vc1'};
    final original = PlaybackCodecHints.roomScope('account/room', 7)!;
    final next = PlaybackCodecHints.roomScope('account/room', 8)!;
    await PlaybackCodecHints().markPreferSoftware(original, file);
    final restored = PlaybackCodecHints();
    await restored.prepare();
    expect(restored.shouldPreferSoftware(original, file), isTrue);
    expect(restored.shouldPreferSoftware(next, file), isFalse);
    expect(PlaybackCodecHints.roomScope(null, 7), isNull);
    expect(PlaybackCodecHints.roomScope('account/room', null), isNull);
  });

  test('未显式预加载也可即时记忆并持久化', () async {
    final hints = PlaybackCodecHints();
    final write = hints.markPreferSoftware('scope', {'id': 'film'});
    expect(hints.shouldPreferSoftware('scope', {'id': 'film'}), isTrue);
    await write;
    final restored = PlaybackCodecHints();
    await restored.prepare();
    expect(restored.shouldPreferSoftware('scope', {'id': 'film'}), isTrue);
  });

  test('同步命中会更新 LRU，重启后仍保持最多 120 条', () async {
    final hints = PlaybackCodecHints();
    await hints.prepare();
    for (var i = 0; i < 120; i++) {
      await hints.markPreferSoftware('scope', {'id': i});
    }
    expect(hints.shouldPreferSoftware('scope', {'id': 0}), isTrue);
    await hints.markPreferSoftware('scope', {'id': 120});
    final restored = PlaybackCodecHints();
    await restored.prepare();
    expect(restored.shouldPreferSoftware('scope', {'id': 0}), isTrue);
    expect(restored.shouldPreferSoftware('scope', {'id': 1}), isFalse);
    expect(restored.shouldPreferSoftware('scope', {'id': 120}), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(prefs.getKeys().single), hasLength(120));
  });

  test('读取偏好还未结束时清除记忆，旧值不会恢复', () async {
    final original = PlaybackCodecHints();
    await original.prepare();
    await original.markPreferSoftware('scope', {'id': 'obsolete'});
    final restored = PlaybackCodecHints();
    final preparing = restored.prepare();
    await restored.clearHint('scope', {'id': 'obsolete'});
    await preparing;
    expect(restored.shouldPreferSoftware('scope', {'id': 'obsolete'}), isFalse);
  });
}

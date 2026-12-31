import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Brightness, Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_store.dart';

import 'decoration_fixtures.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + .05) / (lo + .05);
}

Color _over(Color top, Color bottom) => Color.alphaBlend(top, bottom);

void main() {
  test('颜色、样式 JSON 往返，dark 仅覆盖差异字段', () {
    final style = DecorationStyle.fromJson({
      'motif': 'cloud',
      'gradient': ['#FFFFFF', '#EEF3FB'],
      'gradientAngle': 60,
      'borderColor': '#335A7FBF',
      'radius': 18,
      'glowColor': '#22A8C4F0',
      'glowBlur': 10,
      'textColor': '#243047',
      'dark': {
        'gradient': ['#3A4256', '#323A4D'],
        'textColor': '#EEF2FA',
      },
    });
    expect(DecorationStyle.fromJson(style.toJson()), style);
    final light = style.resolve(Brightness.light);
    final dark = style.resolve(Brightness.dark);
    expect(light.textColor, const Color(0xFF243047));
    expect(dark.textColor, const Color(0xFFEEF2FA));
    expect(dark.radius, 18, reason: '未覆盖字段沿用浅色');
    expect(dark.gradient.first, const Color(0xFF3A4256));
    expect(dark.dark, isNull);
    expect(decorationColorToHex(const Color(0x66F6C85F)), '#66F6C85F');
    expect(decorationColorToHex(const Color(0xFFF6C85F)), '#F6C85F');
  });

  test('非法样式被拒绝，数值被钳制', () {
    for (final bad in [
      {
        'gradient': ['red'],
      },
      {'gradient': List.filled(6, '#FFFFFF')},
      {'borderColor': '#12345'},
      {'motif': 'Bad Motif'},
      {
        'dark': {'dark': <String, dynamic>{}},
      },
    ]) {
      expect(
        () => DecorationStyle.fromJson(bad),
        throwsFormatException,
        reason: '$bad',
      );
    }
    expect(
      DecorationStyle.fromJson({'radius': 999, 'glowBlur': -3}).radius,
      64,
    );
    expect(DecorationStyle.fromJson({'glowBlur': -3}).glowBlur, 0);
  });

  test('装扮条目校验 ID 前缀、价格与摘要', () {
    final item = DecorationItem.fromJson(
      indexRow(sha: 'A' * 64, size: 10, asset: 'x.png'),
    );
    expect(item.sha256, 'a' * 64, reason: '摘要统一小写');
    expect(item.category, DecorationCategory.avatarFrame);
    expect(item.hasAsset, isTrue);
    expect(item.isFree, isFalse);
    for (final bad in [
      indexRow(id: 'card:test_ring'),
      indexRow(id: 'frame:Bad'),
      indexRow(price: -1),
      indexRow(category: 'sticker'),
      indexRow(sha: 'zz'),
    ]) {
      expect(() => DecorationItem.fromJson(bad), throwsFormatException);
    }
    expect(
      () => DecorationItem.fromJson({...indexRow(), 'price': 1.5}),
      throwsFormatException,
    );
  });

  test('钱包状态宽容解析并提供默认签到奖励', () {
    final empty = WalletDecorationState.fromJson({});
    expect(empty.rewards, [10, 15, 20, 25, 30, 40, 60]);
    expect(empty.nextReward, 10);
    expect(empty.equipped.avatarFrame, isNull);

    final state = WalletDecorationState.fromJson({
      'stardust': 88,
      'checkInStreak': 3,
      'totalCheckIns': 12,
      'checkedInToday': true,
      'ownedItems': ['frame:sakura_petal', '', 3],
      'equipped': {'avatarFrame': 'frame:sakura_petal', 'chatBubble': null},
    });
    expect(state.nextReward, 25, reason: '缺省时按连续天数推算');
    expect(state.owns('frame:sakura_petal'), isTrue);
    expect(state.ownedItems.length, 1);
    expect(
      state.equipped[DecorationCategory.avatarFrame],
      'frame:sakura_petal',
    );
    expect(WalletDecorationState.fromJson(state.toJson()), state);
    expect(
      state.equipped
          .withItem(DecorationCategory.chatBubble, 'bubble:cloud_soft')
          .chatBubble,
      'bubble:cloud_soft',
    );
  });

  test('内置 12 套首发装扮数量、价格与分类正确', () {
    final byId = {for (final i in kBuiltInStarterDecorations) i.id: i};
    expect(byId.length, 12);
    const prices = {
      'frame:starlight_ring': 0,
      'frame:sakura_petal': 30,
      'frame:aurora_prism': 60,
      'frame:golden_film': 120,
      'card:mist_velvet': 0,
      'card:sakura_pearl': 40,
      'card:midnight_cinema': 80,
      'card:aurora_sky': 120,
      'bubble:cloud_soft': 0,
      'bubble:sakura_whisper': 30,
      'bubble:starlight_glass': 60,
      'bubble:aurora_ribbon': 100,
    };
    expect({for (final e in byId.entries) e.key: e.value.price}, prices);
    for (final item in byId.values) {
      expect(item.id.startsWith('${item.category.idPrefix}:'), isTrue);
      expect(item.style.motif, isNotNull);
    }
  });

  test('内置兜底与 decorations/index.json 完全一致', () {
    final text = File('../decorations/index.json').readAsStringSync();
    final remote = DecorationStore.parseIndex(
      text,
      Uri.parse(kDecorationIndexUrl),
    );
    expect(remote.length, 12);
    for (final builtin in kBuiltInStarterDecorations) {
      final item = remote.singleWhere((r) => r.id == builtin.id);
      expect(item.category, builtin.category, reason: builtin.id);
      expect(item.name, builtin.name, reason: builtin.id);
      expect(item.price, builtin.price, reason: builtin.id);
      expect(item.rarity, builtin.rarity, reason: builtin.id);
      expect(item.description, builtin.description, reason: builtin.id);
      expect(item.style, builtin.style, reason: builtin.id);
    }
  });

  test('线上清单素材存在、摘要正确、体积不超过 120 KB 且路径安全', () {
    final text = File('../decorations/index.json').readAsStringSync();
    final remote = DecorationStore.parseIndex(
      text,
      Uri.parse(kDecorationIndexUrl),
    );
    for (final item in remote) {
      expect(item.previewUrl, startsWith('https://raw.githubusercontent.com/'));
      expect(item.previewUrl, isNot(contains('?')));
      final relative = (json.decode(text)['items'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((e) => e['id'] == item.id);
      final preview = File('../decorations/${relative['preview']}');
      expect(preview.existsSync(), isTrue, reason: item.id);
      expect(
        preview.lengthSync(),
        lessThanOrEqualTo(120 * 1024),
        reason: item.id,
      );
      if (item.hasAsset) {
        final file = File('../decorations/${relative['asset']}');
        final bytes = file.readAsBytesSync();
        expect(hex(bytes), item.sha256, reason: item.id);
        expect(bytes.length, item.size, reason: item.id);
        expect(bytes.length, lessThanOrEqualTo(120 * 1024), reason: item.id);
        inspectDecorationPng(bytes);
      }
    }
    expect(
      remote
          .where(
            (r) => r.price > 0 && r.category == DecorationCategory.avatarFrame,
          )
          .every((r) => r.hasAsset),
      isTrue,
      reason: '付费头像框均有透明 PNG',
    );
  });

  test('卡面与气泡文字在浅深背景下对比度 ≥ 4.5:1（含半透明合成）', () {
    const lightBackdrop = Color(0xFFFFFFFF), darkBackdrop = Color(0xFF14121A);
    for (final item in kBuiltInStarterDecorations) {
      if (item.category == DecorationCategory.avatarFrame) continue;
      for (final (brightness, backdrop) in [
        (Brightness.light, lightBackdrop),
        (Brightness.dark, darkBackdrop),
      ]) {
        final style = item.style.resolve(brightness);
        for (final stop in style.gradient) {
          final bg = _over(stop, backdrop);
          final fg = _over(style.textColor!, bg);
          expect(
            _contrast(fg, bg),
            greaterThanOrEqualTo(4.5),
            reason: '${item.id} $brightness $stop',
          );
        }
      }
    }
  });
}

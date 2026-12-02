import 'package:flutter_test/flutter_test.dart';

void main() {
  int cnToInt(String s) {
    const digits = {
      '一': 1, '二': 2, '三': 3, '四': 4, '五': 5,
      '六': 6, '七': 7, '八': 8, '九': 9,
    };
    if (s == '十') return 10;
    if (s.contains('十')) {
      final parts = s.split('十');
      final tens = parts[0].isEmpty ? 1 : (digits[parts[0]] ?? 0);
      final ones = parts.length > 1 && parts[1].isNotEmpty
          ? (digits[parts[1]] ?? 0) : 0;
      return tens * 10 + ones;
    }
    return digits[s] ?? 0;
  }

  test('cnToInt', () {
    for (final s in ['一','二','三','十','十一','二十','二十三']) {
      // ignore: avoid_print
      print('[$s] -> ${cnToInt(s)}');
    }
  });

  test('full season parse', () {
    int seasonOf(String name) {
      final cn = RegExp(r'第\s*([一二三四五六七八九十百\d]{1,3})\s*季').firstMatch(name);
      if (cn == null) return 0;
      final raw = cn.group(1)!;
      final n = int.tryParse(raw) ?? cnToInt(raw);
      return n > 0 ? n : 0;
    }
    for (final n in ['第三季 台配 005 xxx.mp4','第二季 004 xxx.mp4','第十季 台配 016 xxx.mp4']) {
      // ignore: avoid_print
      print('[$n] -> 季 ${seasonOf(n)}');
    }
  });
}

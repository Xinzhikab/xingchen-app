import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/widgets.dart';

/// QR Model 2, version 8-L, byte mode, mask 0. Two equal RS(121,97)
/// blocks allow up to 192 bytes, including the official login URL.
List<List<bool>> biliQrMatrix(String url) {
  final input = utf8.encode(url);
  if (input.length > 192) throw const FormatException('扫码链接过长');
  final bits = <int>[];
  void append(int value, int n) {
    for (int i = n - 1; i >= 0; i--) {
      bits.add((value >> i) & 1);
    }
  }

  append(4, 4);
  append(input.length, 8);
  for (final byte in input) {
    append(byte, 8);
  }
  append(0, 4);
  final data = <int>[
    for (int i = 0; i < bits.length; i += 8)
      bits.sublist(i, i + 8).fold<int>(0, (n, b) => (n << 1) | b),
  ];
  for (int i = 0; data.length < 194; i++) {
    data.add(i.isEven ? 236 : 17);
  }

  int mul(int x, int y) {
    int out = 0;
    while (y != 0) {
      if (y.isOdd) out ^= x;
      x = (x << 1) ^ ((x & 128) == 0 ? 0 : 0x11d);
      y >>= 1;
    }
    return out;
  }

  var generator = [1];
  int root = 1;
  for (int i = 0; i < 24; i++) {
    generator = [...generator, 0];
    for (int j = i + 1; j > 0; j--) {
      generator[j] ^= mul(generator[j - 1], root);
    }
    root = mul(root, 2);
  }
  List<int> block(int start) {
    final raw = data.sublist(start, start + 97);
    final work = [...raw, ...List.filled(24, 0)];
    for (int i = 0; i < 97; i++) {
      final factor = work[i];
      for (int j = 0; j <= 24; j++) {
        work[i + j] ^= mul(generator[j], factor);
      }
    }
    return [...raw, ...work.skip(97)];
  }

  final a = block(0), b = block(97);
  bits.clear();
  for (int i = 0; i < 121; i++) {
    append(a[i], 8);
    append(b[i], 8);
  }

  const n = 49;
  final cells = List.generate(n, (_) => List<bool?>.filled(n, null));
  void put(int x, int y, bool value) {
    if (x >= 0 && y >= 0 && x < n && y < n) cells[y][x] = value;
  }

  for (int i = 0; i < n; i++) {
    put(6, i, i.isEven);
    put(i, 6, i.isEven);
  }
  for (final x in [6, 24, 42]) {
    for (final y in [6, 24, 42]) {
      if ((x == 6 && y != 24) || (y == 6 && x != 24)) continue;
      for (int dx = -2; dx <= 2; dx++) {
        for (int dy = -2; dy <= 2; dy++) {
          put(x + dx, y + dy, max(dx.abs(), dy.abs()) != 1);
        }
      }
    }
  }
  for (final (x, y) in [(3, 3), (45, 3), (3, 45)]) {
    for (int dx = -4; dx <= 4; dx++) {
      for (int dy = -4; dy <= 4; dy++) {
        final d = max(dx.abs(), dy.abs());
        put(x + dx, y + dy, d != 2 && d != 4);
      }
    }
  }
  // Precomputed version and masked format words for 8 and L/0.
  for (int i = 0; i < 18; i++) {
    final bit = (0x85bc >> i).isOdd;
    put(n - 11 + i % 3, i ~/ 3, bit);
    put(i ~/ 3, n - 11 + i % 3, bit);
  }
  for (int i = 0; i < 15; i++) {
    final bit = (0x77c4 >> i).isOdd;
    if (i < 8) {
      put(8, i < 6 ? i : i + 1, bit);
      put(n - 1 - i, 8, bit);
    } else {
      put(i == 8 ? 7 : 14 - i, 8, bit);
      put(8, n - 15 + i, bit);
    }
  }
  put(8, n - 8, true);
  int next = 0;
  bool up = true;
  for (int right = n - 1; right > 0; right -= 2) {
    if (right == 6) right--;
    for (int i = 0; i < n; i++) {
      final y = up ? n - 1 - i : i;
      for (int x = right; x >= right - 1; x--) {
        cells[y][x] ??= bits[next++].isOdd != (x + y).isEven;
      }
    }
    up = !up;
  }
  assert(next == bits.length);
  return [for (final row in cells) row.cast<bool>()];
}

class BiliQrPainter extends CustomPainter {
  BiliQrPainter(this.matrix);
  final List<List<bool>> matrix;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = const Color(0xffffffff));
    paint.color = const Color(0xff000000);
    final unit = size.shortestSide / (matrix.length + 8);
    for (final (y, row) in matrix.indexed) {
      for (final (x, dark) in row.indexed) {
        if (dark)
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit),
            paint,
          );
      }
    }
  }

  @override
  bool shouldRepaint(BiliQrPainter oldDelegate) => oldDelegate.matrix != matrix;
}

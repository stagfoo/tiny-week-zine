import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tiny_week_zine/dither.dart';
import 'package:tiny_week_zine/model.dart';

Uint8List flat(int w, int h, int grey, [int alpha = 255]) =>
    Uint8List.fromList([for (var i = 0; i < w * h; i++) ...[grey, grey, grey, alpha]]);

void main() {
  test('b/w is all-or-nothing around half grey, and tone moves the cut', () {
    expect(threshold(flat(4, 4, 100), 4, 4)[3], 255);
    expect(threshold(flat(4, 4, 160), 4, 4)[3], 0);
    expect(threshold(flat(4, 4, 100), 4, 4, tone: .5)[3], 0, reason: 'lighter tone turns dark grey to paper');
    expect(threshold(flat(4, 4, 0, 0), 4, 4)[3], 0, reason: 'clear stays clear');
  });

  test('sepia is brown ink that fades to clear paper', () {
    final dark = sepia(flat(1, 1, 0), 1, 1), white = sepia(flat(1, 1, 255), 1, 1), mid = sepia(flat(1, 1, 128), 1, 1);
    expect(dark[3], 255);
    expect(white[3], 0);
    expect(mid[3], inInclusiveRange(80, 200));
    expect(mid[0], greaterThan(mid[2]), reason: 'warm: more red than blue');
    expect(sepia(flat(1, 1, 0, 0), 1, 1)[3], 0);
  });

  test('ascii picks denser characters for darker cells, spaces for clear ones', () {
    expect(asciiCells(flat(1, 1, 0), 1, 1).single, '@');
    expect(asciiCells(flat(1, 1, 255), 1, 1).single, ' ');
    expect(asciiCells(flat(1, 1, 0, 0), 1, 1).single, ' ');
  });

  test('ascii stretches a dim picture across the whole ramp', () {
    // Greys 60..200 only: without stretching this would never reach ' ' or '@'.
    final g = Uint8List.fromList([for (final v in [60, 95, 130, 165, 200]) ...[v, v, v, 255]]);
    final cells = asciiCells(g, 5, 1);
    expect(cells.first, '@');
    expect(cells.last, ' ');
    expect(asciiRamp.indexOf(cells[2]), inInclusiveRange(3, 6));
  });

  test('pictures saved with the old dither switch load as the dither filter', () {
    final old = Sticker.fromJson({'id': 'a', 'src': 'u:x', 'a': 1, 'x': 0, 'y': 0, 'w': 10, 'rot': 0, 'dither': true});
    expect(old.fx, 'dither');
    expect(old.toJson()['fx'], 'dither');
    expect(old.toJson().containsKey('dither'), isFalse);
    final plain = Sticker.fromJson({'id': 'b', 'src': 'u:x', 'a': 1, 'x': 0, 'y': 0, 'w': 10, 'rot': 0});
    expect(plain.fx, isNull);
  });
}

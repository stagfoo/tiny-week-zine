import 'dart:math' as math;
import 'dart:typed_data';

/// Atkinson dithering: RGBA in, ink-or-clear RGBA out. Light areas become
/// transparent (paper), so a dithered picture prints as pure ink dots.
/// [tone] shifts brightness, -1 (darker) to 1 (lighter).
Uint8List atkinson(Uint8List rgba, int w, int h, {double tone = 0, int ink = 0xFF141413}) {
  final lum = paperLum(rgba, w, h, tone);
  final alpha = Uint8List.fromList([for (var i = 0; i < w * h; i++) rgba[i * 4 + 3]]);
  final out = Uint8List(w * h * 4);
  final r = ink >> 16 & 255, g = ink >> 8 & 255, b = ink & 255;
  void spread(int x, int y, double e) {
    if (x < 0 || x >= w || y >= h) return;
    lum[y * w + x] += e;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x, old = lum[i];
      final dark = old < .5 && alpha[i] > 8;
      final err = (old - (dark ? 0 : 1)) / 8;
      if (dark) {
        out[i * 4] = r;
        out[i * 4 + 1] = g;
        out[i * 4 + 2] = b;
        out[i * 4 + 3] = 255;
      }
      spread(x + 1, y, err);
      spread(x + 2, y, err);
      spread(x - 1, y + 1, err);
      spread(x, y + 1, err);
      spread(x + 1, y + 1, err);
      spread(x, y + 2, err);
    }
  }
  return out;
}

/// Dither resolution for a sticker [wMm] wide at [dotsPerMm], capped so huge
/// stickers stay quick.
(int, int) ditherSize(double wMm, double aspect, double dotsPerMm) {
  final w = math.max(8, math.min(900, (wMm * dotsPerMm).round()));
  return (w, math.max(8, (w / aspect).round()));
}

/// Rec. 709 luminance of each pixel composited on white paper, shifted by
/// [tone] (-1 darker … 1 lighter); fully clear pixels read as paper.
Float32List paperLum(Uint8List rgba, int w, int h, double tone) {
  final lum = Float32List(w * h);
  for (var i = 0; i < w * h; i++) {
    final a = rgba[i * 4 + 3] / 255;
    double ch(int o) => rgba[i * 4 + o] / 255 * a + (1 - a);
    lum[i] = (.2126 * ch(0) + .7152 * ch(1) + .0722 * ch(2) + tone * .5).clamp(0, 1);
  }
  return lum;
}

/// Hard black-and-white: ink below half grey, paper (clear) above.
Uint8List threshold(Uint8List rgba, int w, int h, {double tone = 0, int ink = 0xFF141413}) {
  final lum = paperLum(rgba, w, h, tone);
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    if (lum[i] < .5 && rgba[i * 4 + 3] > 8) {
      out[i * 4] = ink >> 16 & 255;
      out[i * 4 + 1] = ink >> 8 & 255;
      out[i * 4 + 2] = ink & 255;
      out[i * 4 + 3] = 255;
    }
  }
  return out;
}

/// Sepia as brown ink: dark areas deep umber, mid tones warm tan, light
/// areas fade to clear so the page's paper shows through, like an old print.
Uint8List sepia(Uint8List rgba, int w, int h, {double tone = 0}) {
  final lum = paperLum(rgba, w, h, tone);
  final out = Uint8List(w * h * 4);
  const dark = [0x2A, 0x1A, 0x0C], mid = [0xA0, 0x6E, 0x3C];
  for (var i = 0; i < w * h; i++) {
    final l = lum[i];
    for (var c = 0; c < 3; c++) {
      out[i * 4 + c] = (dark[c] + (mid[c] - dark[c]) * l).round();
    }
    out[i * 4 + 3] = (math.pow(1 - l, .85) * rgba[i * 4 + 3]).round();
  }
  return out;
}

/// Characters for ASCII art, lightest first.
const asciiRamp = ' .:-=+*#%@';

/// Which [asciiRamp] character each cell gets; clear cells get a space.
/// Contrast is stretched to the picture's own darkest and lightest cells,
/// because with only ten characters a dim plate would otherwise use three.
List<String> asciiCells(Uint8List rgba, int w, int h, {double tone = 0}) {
  final lum = paperLum(rgba, w, h, 0);
  var lo = 1.0, hi = 0.0;
  for (var i = 0; i < w * h; i++) {
    if (rgba[i * 4 + 3] < 8) continue;
    lo = math.min(lo, lum[i]);
    hi = math.max(hi, lum[i]);
  }
  // A nearly flat picture has nothing to stretch: centre a minimum window on
  // its own brightness so white stays light and black stays dark.
  if (hi - lo < .2) lo = ((lo + hi) / 2 - .1).clamp(0.0, .8);
  final span = math.max(hi - lo, .2);
  final n = asciiRamp.length - 1;
  return [
    for (var i = 0; i < w * h; i++)
      rgba[i * 4 + 3] < 8 ? ' ' : asciiRamp[((1 - ((lum[i] - lo) / span + tone * .5).clamp(0.0, 1.0)) * n).round()],
  ];
}

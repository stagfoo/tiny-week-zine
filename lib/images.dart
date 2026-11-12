import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'dither.dart';
import 'model.dart';

/// Decoded sticker images, shared by the editor and the print sheet.
class Images {
  Images(this.store);
  final ZineStore store;
  final Map<String, ui.Image> _cache = {};
  final Map<String, Future<ui.Image?>> _pending = {};

  ui.Image? get(String key) => _cache[key];

  /// Working resolution for a filter: dither and ascii follow the dot-size
  /// slider; b/w and sepia use a fine fixed grid so edges stay smooth.
  (int, int) _fxSize(Sticker k) => switch (k.fx) {
        'dither' => ditherSize(k.w, k.a, k.dots ?? 4),
        'ascii' => ditherSize(k.w, k.a, (k.dots ?? 4) / 2),
        _ => ditherSize(k.w, k.a, 12),
      };

  String _fxKey(Sticker k) {
    final (w, h) = _fxSize(k);
    return '${k.src}|${k.fx}|$w|$h|${(k.tone ?? 0).toStringAsFixed(2)}';
  }

  /// The picture a sticker shows: its filtered version when one is on and
  /// ready, otherwise the original.
  ui.Image? forSticker(Sticker k) => k.fx != null ? (_cache[_fxKey(k)] ?? _cache[k.src]) : _cache[k.src];

  /// Whether the sticker's image should be drawn with hard pixel edges
  /// (filters made of single ink dots).
  bool crisp(Sticker k) => (k.fx == 'dither' || k.fx == 'bw') && forSticker(k) != _cache[k.src];

  /// Makes the filtered version for the sticker's current size and settings.
  Future<void> filter(Sticker k) async {
    if (k.fx == null) return;
    final key = _fxKey(k);
    if (_cache[key] != null) return;
    final src = await load(k.src);
    if (src == null) return;
    final (w, h) = _fxSize(k);
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImageRect(src, ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()), ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.high);
    final small = await rec.endRecording().toImage(w, h);
    final rgba = (await small.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    small.dispose();
    final tone = k.tone ?? 0;
    if (k.fx == 'ascii') {
      _cache[key] = await _asciiImage(asciiCells(rgba, w, h, tone: tone), w, h);
      return;
    }
    final out = switch (k.fx) {
      'bw' => threshold(rgba, w, h, tone: tone),
      'sepia' => sepia(rgba, w, h, tone: tone),
      _ => atkinson(rgba, w, h, tone: tone),
    };
    final buf = await ui.ImmutableBuffer.fromUint8List(out);
    final desc = ui.ImageDescriptor.raw(buf, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
    _cache[key] = (await (await desc.instantiateCodec()).getNextFrame()).image;
  }

  /// Draws the characters on a grid of square cells, ink on clear, at a
  /// resolution where each character is crisp.
  Future<ui.Image> _asciiImage(List<String> cells, int cols, int rows) async {
    const cell = 16.0;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final glyphs = <String, TextPainter>{
      for (final ch in asciiRamp.split('').toSet())
        if (ch != ' ')
          ch: TextPainter(
              text: TextSpan(text: ch, style: const TextStyle(fontFamily: 'PlexMono', fontWeight: FontWeight.w600, fontSize: cell * 1.15, color: Color(0xFF141413), height: 1)),
              textDirection: TextDirection.ltr)
            ..layout(),
    };
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        final g = glyphs[cells[y * cols + x]];
        if (g == null) continue;
        g.paint(c, Offset(x * cell + (cell - g.width) / 2, y * cell + (cell - g.height) / 2));
      }
    }
    return rec.endRecording().toImage((cols * cell).round(), (rows * cell).round());
  }

  Future<ui.Image?> load(String key) {
    if (_cache[key] != null) return Future.value(_cache[key]);
    return _pending[key] ??= _decode(key).then((im) {
      if (im != null) _cache[key] = im;
      _pending.remove(key);
      return im;
    });
  }

  Future<ui.Image?> _decode(String key) async {
    try {
      final Uint8List? bytes = key.startsWith('b:')
          ? (await rootBundle.load('assets/stickers/${key.substring(2)}.png')).buffer.asUint8List()
          : store.imageBytes(key.substring(2));
      if (bytes == null) return null;
      final codec = await ui.instantiateImageCodec(bytes);
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }

  /// Shrinks an imported picture to at most 900px on its long side and
  /// stores it: PNG when it may have transparency, JPEG for photos.
  Future<String?> import(Uint8List bytes, String name) async {
    try {
      final probe = await (await ui.instantiateImageCodec(bytes)).getNextFrame();
      final w = probe.image.width, h = probe.image.height;
      probe.image.dispose();
      final k = 900 / (w > h ? w : h);
      final codec = k < 1
          ? await ui.instantiateImageCodec(bytes, targetWidth: (w * k).round(), targetHeight: (h * k).round())
          : await ui.instantiateImageCodec(bytes);
      final im = (await codec.getNextFrame()).image;
      final alpha = RegExp(r'\.(png|webp|gif|svg)$', caseSensitive: false).hasMatch(name);
      final Uint8List out;
      if (alpha) {
        out = (await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      } else {
        final rgba = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final pic = img.Image.fromBytes(width: im.width, height: im.height, bytes: rgba.buffer, numChannels: 4);
        out = img.encodeJpg(pic, quality: 86);
      }
      final id = uid();
      _cache['u:$id'] = im;
      await store.putImage(id, out, w / h);
      return 'u:$id';
    } catch (_) {
      return null;
    }
  }
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'theme.dart';

/// Imagen PNG de profundidades con su caja geográfica.
class DepthRaster {
  DepthRaster(this.png, this.south, this.west, this.north, this.east);
  final Uint8List png;
  final double south;
  final double west;
  final double north;
  final double east;
}

class _Job {
  _Job(this.lats, this.lngs, this.depths, this.alpha);
  final List<double> lats;
  final List<double> lngs;
  final List<double> depths;
  final int alpha;
}

class _Raw {
  _Raw(this.rgba, this.w, this.h, this.south, this.west, this.north, this.east);
  final Uint8List rgba;
  final int w;
  final int h;
  final double south;
  final double west;
  final double north;
  final double east;
}

/// Radio (m) hasta el que se confía en una sonda para pintar alrededor.
const _maxRadius = 60.0;

/// Franja de profundidad (m) que comparte color: da el aspecto de isobatas.
const _bandStep = 3.0;

_Raw _compute(_Job j) {
  final n = j.lats.length;
  final lat0 = j.lats.reduce((a, b) => a + b) / n;
  final lng0 = j.lngs.reduce((a, b) => a + b) / n;
  final mx = 111320.0 * math.cos(lat0 * math.pi / 180);
  const my = 110540.0;

  final xs = [for (final l in j.lngs) (l - lng0) * mx];
  final ys = [for (final l in j.lats) (l - lat0) * my];
  var minX = xs.reduce(math.min) - _maxRadius;
  var maxX = xs.reduce(math.max) + _maxRadius;
  var minY = ys.reduce(math.min) - _maxRadius;
  var maxY = ys.reduce(math.max) + _maxRadius;

  final span = math.max(maxX - minX, maxY - minY);
  final cell = math.max(span / 180, 3.0);
  final w = ((maxX - minX) / cell).ceil().clamp(1, 400);
  final h = ((maxY - minY) / cell).ceil().clamp(1, 400);
  maxX = minX + w * cell;
  minY = maxY - h * cell;

  // Cubetas de 180 m: cada celda solo mira las sondas de su entorno (3x3 cubetas).
  const bucket = 180.0;
  final buckets = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    final key = ((xs[i] - minX) ~/ bucket) * 100000 + ((ys[i] - minY) ~/ bucket);
    (buckets[key] ??= <int>[]).add(i);
  }

  final rgba = Uint8List(w * h * 4);
  const r2 = _maxRadius * _maxRadius;
  for (var row = 0; row < h; row++) {
    final y = maxY - (row + 0.5) * cell;
    for (var col = 0; col < w; col++) {
      final x = minX + (col + 0.5) * cell;
      var sw = 0.0, sd = 0.0, minD2 = double.infinity;
      final bx = (x - minX) ~/ bucket;
      final by = (y - minY) ~/ bucket;
      for (var ox = -1; ox <= 1; ox++) {
        for (var oy = -1; oy <= 1; oy++) {
          final list = buckets[(bx + ox) * 100000 + (by + oy)];
          if (list == null) continue;
          for (final i in list) {
            final dx = x - xs[i];
            final dy = y - ys[i];
            var d2 = dx * dx + dy * dy;
            if (d2 < minD2) minD2 = d2;
            if (d2 < 1e-4) d2 = 1e-4;
            final wgt = 1 / d2;
            sw += wgt;
            sd += wgt * j.depths[i];
          }
        }
      }
      if (minD2 > r2) continue;
      final depth = sd / sw;
      final c = depthColor((depth / _bandStep).floor() * _bandStep);
      final o = (row * w + col) * 4;
      rgba[o] = (c.r * 255).round();
      rgba[o + 1] = (c.g * 255).round();
      rgba[o + 2] = (c.b * 255).round();
      rgba[o + 3] = j.alpha;
    }
  }

  return _Raw(
    rgba,
    w,
    h,
    lat0 + minY / my,
    lng0 + minX / mx,
    lat0 + maxY / my,
    lng0 + maxX / mx,
  );
}

Future<ui.Image> _decode(Uint8List px, int w, int h) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

/// Interpola (IDW) las sondas y devuelve una imagen coloreada por profundidad.
/// Solo pinta a menos de 60 m de alguna sonda; el resto queda sin dato.
Future<DepthRaster?> buildDepthRaster({
  required List<double> lats,
  required List<double> lngs,
  required List<double> depths,
  required int alpha,
}) async {
  if (lats.isEmpty) return null;
  final raw = await compute(_compute, _Job(lats, lngs, depths, alpha));
  final img = await _decode(raw.rgba, raw.w, raw.h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  if (data == null) return null;
  return DepthRaster(
    data.buffer.asUint8List(),
    raw.south,
    raw.west,
    raw.north,
    raw.east,
  );
}

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'geo.dart';

/// Franja de profundidad: polígono con huecos. `depthM` es la profundidad
/// donde empieza la franja (se usa para el color).
class Band {
  Band(this.depthM, this.outer, this.holes);
  final double depthM;
  final List<LatLng> outer;
  final List<List<LatLng>> holes;
}

/// Curva de nivel (línea) con su profundidad.
class Contour {
  Contour(this.depthM, this.points);
  final double depthM;
  final List<LatLng> points;
}

class NearestContour {
  NearestContour(this.depthM, this.meters, this.bearing);
  final double depthM;
  final double meters;
  final double bearing;
}

class Reservoir {
  Reservoir({
    required this.id,
    required this.name,
    required this.center,
    required this.zoom,
    required this.bounds,
    required this.bands,
    required this.contours,
    this.isDemo = false,
    this.isEstimate = false,
    this.note,
  });

  final String id;
  final String name;
  final LatLng center;
  final double zoom;
  final LatLngBounds bounds;
  final List<Band> bands;
  final List<Contour> contours;
  final bool isDemo;

  /// Las isobatas del archivo son una estimación, no mediciones.
  final bool isEstimate;
  final String? note;

  bool get hasDepthData => bands.isNotEmpty || contours.isNotEmpty;

  /// Curva más cercana (por vértices). Null si no hay datos.
  NearestContour? nearestContour(LatLng me) {
    NearestContour? best;
    for (final c in contours) {
      for (final p in c.points) {
        final d = metersBetween(me, p);
        if (best == null || d < best.meters) {
          best = NearestContour(c.depthM, d, bearingTo(me, p));
        }
      }
    }
    return best;
  }
}

LatLng _ll(List<dynamic> v) => LatLng((v[0] as num).toDouble(), (v[1] as num).toDouble());

// GeoJSON usa [lng, lat].
List<LatLng> _ring(List<dynamic> coords) => [
      for (final c in coords) LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())
    ];

Future<List<Reservoir>> loadReservoirs() async {
  final index =
      jsonDecode(await rootBundle.loadString('assets/reservoirs/index.json')) as List<dynamic>;
  final out = <Reservoir>[];
  for (final raw in index) {
    final r = raw as Map<String, dynamic>;
    final geo = jsonDecode(await rootBundle.loadString(r['isobaths'] as String))
        as Map<String, dynamic>;
    final bands = <Band>[];
    final contours = <Contour>[];

    void addPolygon(double depth, List<dynamic> rings) {
      if (rings.isEmpty) return;
      final outer = _ring(rings.first as List<dynamic>);
      final holes = [for (final h in rings.skip(1)) _ring(h as List<dynamic>)];
      bands.add(Band(depth, outer, holes));
      contours.add(Contour(depth, outer));
    }

    for (final f in (geo['features'] as List<dynamic>)) {
      final props = (f['properties'] ?? {}) as Map<String, dynamic>;
      final depth = (props['depth'] as num?)?.toDouble() ?? 0;
      final g = f['geometry'] as Map<String, dynamic>;
      switch (g['type']) {
        case 'LineString':
          contours.add(Contour(depth, _ring(g['coordinates'] as List<dynamic>)));
        case 'MultiLineString':
          for (final part in g['coordinates'] as List<dynamic>) {
            contours.add(Contour(depth, _ring(part as List<dynamic>)));
          }
        case 'Polygon':
          addPolygon(depth, g['coordinates'] as List<dynamic>);
        case 'MultiPolygon':
          for (final poly in g['coordinates'] as List<dynamic>) {
            addPolygon(depth, poly as List<dynamic>);
          }
      }
    }
    bands.sort((a, b) => a.depthM.compareTo(b.depthM));

    final b = r['bounds'] as List<dynamic>;
    out.add(Reservoir(
      id: r['id'] as String,
      name: r['name'] as String,
      center: _ll(r['center'] as List<dynamic>),
      zoom: (r['zoom'] as num).toDouble(),
      bounds: LatLngBounds(_ll(b[0] as List<dynamic>), _ll(b[1] as List<dynamic>)),
      bands: bands,
      contours: contours,
      isDemo: r['demo'] == true,
      isEstimate: r['estimated'] == true,
      note: r['note'] as String?,
    ));
  }
  return out;
}

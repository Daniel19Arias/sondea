import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import 'db.dart';
import 'geo.dart';
import 'reservoir.dart';
import 'theme.dart';

class RawPoint {
  RawPoint(this.lat, this.lng, this.depth);
  final double lat;
  final double lng;
  final double depth; // en las unidades del archivo
}

const _depthTags = {'depth', 'profundidad', 'fondo', 'waterdepth', 'water_depth', 'dpt', 'prof'};

double? _num(String? s, {bool decimalComma = false}) {
  if (s == null) return null;
  var t = s.trim().replaceAll('"', '');
  if (t.isEmpty) return null;
  if (decimalComma) t = t.replaceAll(',', '.');
  // Quita unidades pegadas (p. ej. "12.3m").
  t = t.replaceAll(RegExp(r'[^0-9eE+\-.]'), '');
  return double.tryParse(t);
}

List<RawPoint> parseGpx(String content) {
  final doc = XmlDocument.parse(content);
  final out = <RawPoint>[];
  final elems = doc.descendantElements
      .where((e) => const {'trkpt', 'wpt', 'rtept'}.contains(e.name.local));
  final withDepthTag = <RawPoint>[];
  final withEle = <RawPoint>[];
  for (final e in elems) {
    final lat = _num(e.getAttribute('lat'));
    final lng = _num(e.getAttribute('lon'));
    if (lat == null || lng == null) continue;
    double? depth;
    double? ele;
    for (final c in e.descendantElements) {
      final n = c.name.local.toLowerCase();
      if (_depthTags.contains(n)) depth ??= _num(c.innerText);
      if (n == 'ele') ele ??= _num(c.innerText);
    }
    if (depth != null) withDepthTag.add(RawPoint(lat, lng, depth.abs()));
    if (ele != null) withEle.add(RawPoint(lat, lng, ele.abs()));
  }
  // Si hay etiquetas de profundidad se usan; si no, `ele` (que puede ser la
  // profundidad o la altitud del GPS: el usuario ve el rango antes de importar).
  out.addAll(withDepthTag.isNotEmpty ? withDepthTag : withEle);
  return out;
}

List<RawPoint> parseCsv(String content) {
  final lines = const LineSplitter().convert(content).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return [];
  final head = lines.first;
  final delim = [';', '\t', ','].reduce(
      (a, b) => head.split(a).length >= head.split(b).length ? a : b);
  final decimalComma = delim != ',';

  List<String> cells(String l) => l.split(delim).map((c) => c.trim()).toList();

  var latI = 0, lngI = 1, depI = 2;
  var start = 0;
  final first = cells(head);
  final hasHeader = first.any((c) => _num(c, decimalComma: decimalComma) == null);
  if (hasHeader) {
    start = 1;
    int find(RegExp re) => first.indexWhere((c) => re.hasMatch(c));
    final la = find(RegExp(r'^(lat|latitude|latitud)', caseSensitive: false));
    final lo = find(RegExp(r'^(lon|lng|long|longitude|longitud)', caseSensitive: false));
    final de = find(RegExp(r'(depth|profund|fondo|prof)', caseSensitive: false));
    if (la < 0 || lo < 0 || de < 0) return [];
    latI = la;
    lngI = lo;
    depI = de;
  }
  final need = [latI, lngI, depI].reduce(math.max);
  final out = <RawPoint>[];
  for (final l in lines.skip(start)) {
    final c = cells(l);
    if (c.length <= need) continue;
    final lat = _num(c[latI], decimalComma: decimalComma);
    final lng = _num(c[lngI], decimalComma: decimalComma);
    final dep = _num(c[depI], decimalComma: decimalComma);
    if (lat == null || lng == null || dep == null) continue;
    out.add(RawPoint(lat, lng, dep.abs()));
  }
  return out;
}

/// Convierte y filtra: unidades a metros, valores razonables y un punto por
/// cuadrícula de 5 m (los sonar graban muchos puntos casi iguales).
List<List<double>> cleanPoints(List<RawPoint> raw, double unitFactor) {
  final seen = <int>{};
  final out = <List<double>>[];
  for (final p in raw) {
    if (p.lat.abs() > 90 || p.lng.abs() > 180) continue;
    final d = p.depth * unitFactor;
    if (d <= 0.2 || d > 300) continue;
    final gx = (p.lng * 111320 * math.cos(p.lat * math.pi / 180) / 5).floor();
    final gy = (p.lat * 110540 / 5).floor();
    if (!seen.add(gx * 4000003 + gy)) continue;
    out.add([p.lat, p.lng, d]);
    if (out.length >= 10000) break;
  }
  return out;
}

/// Elige un archivo GPX o CSV, muestra un resumen y, si se acepta, lo importa.
/// Devuelve cuántas sondas se añadieron.
Future<int> importSoundings(BuildContext context, LocalDb db, Reservoir res) async {
  final picked = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
  if (picked == null || picked.files.isEmpty) return 0;
  final f = picked.files.single;
  final bytes = f.bytes;
  if (bytes == null) return 0;
  final name = f.name.toLowerCase();

  List<RawPoint> raw;
  try {
    final text = utf8.decode(bytes, allowMalformed: true);
    raw = name.endsWith('.gpx') ? parseGpx(text) : parseCsv(text);
  } catch (_) {
    raw = [];
  }
  if (!context.mounted) return 0;
  if (raw.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('No se pudo leer'),
        content: const Text(
          'No encuentro puntos con profundidad. Admito GPX (con etiqueta depth/profundidad '
          'o en <ele>) y CSV con columnas de latitud, longitud y profundidad.',
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
      ),
    );
    return 0;
  }

  final result = await showDialog<List<List<double>>>(
    context: context,
    builder: (ctx) => _ImportDialog(raw: raw, res: res, fileName: f.name),
  );
  if (result == null || result.isEmpty) return 0;
  await db.addSoundings(res.id, result);
  return result.length;
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.raw, required this.res, required this.fileName});
  final List<RawPoint> raw;
  final Reservoir res;
  final String fileName;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  bool _feet = false;

  @override
  Widget build(BuildContext context) {
    final pts = cleanPoints(widget.raw, _feet ? 0.3048 : 1.0);
    final b = widget.res.bounds;
    const m = 0.01; // ~1 km de margen
    final inside = pts
        .where((p) =>
            p[0] >= b.south - m && p[0] <= b.north + m && p[1] >= b.west - m && p[1] <= b.east + m)
        .length;
    final far = pts.isNotEmpty && inside < pts.length * 0.5;
    final ds = pts.map((p) => p[2]).toList()..sort();
    return AlertDialog(
      title: const Text('Importar sondas'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.fileName, style: TextStyle(color: Colors.grey.shade700)),
          const SizedBox(height: 8),
          if (pts.isEmpty)
            const Text('Ningún punto válido con estas unidades.')
          else ...[
            Text('${pts.length} puntos válidos'),
            Text('Profundidad: ${fmtDepth(ds.first)} – ${fmtDepth(ds.last)} m'),
          ],
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Metros')),
              ButtonSegment(value: true, label: Text('Pies')),
            ],
            selected: {_feet},
            onSelectionChanged: (s) => setState(() => _feet = s.first),
          ),
          const SizedBox(height: 8),
          Text('Se añadirán a ${widget.res.name}.'),
          if (far)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Atención: la mayoría de los puntos están lejos de este embalse.',
                style: TextStyle(color: kAccent, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: pts.isEmpty ? null : () => Navigator.pop(context, pts),
          child: const Text('Importar'),
        ),
      ],
    );
  }
}

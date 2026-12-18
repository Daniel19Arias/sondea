import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';

String _csv(String? v) {
  if (v == null) return '';
  final needs = v.contains(';') || v.contains('"') || v.contains('\n');
  return needs ? '"${v.replaceAll('"', '""')}"' : v;
}

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

Future<void> _share(String filename, String content, String mime) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/$filename');
  await f.writeAsString(content);
  await Share.shareXFiles([XFile(f.path, mimeType: mime)], subject: filename);
}

/// Diario de capturas en CSV (separador `;` y coma decimal: se abre bien en Excel en español).
Future<void> shareCatchesCsv(List<Catch> catches) {
  final b = StringBuffer('fecha;latitud;longitud;especie;peso_kg;cebo;nota\n');
  for (final c in catches.reversed) {
    b.writeln([
      c.createdAt.toLocal().toIso8601String(),
      c.lat.toStringAsFixed(6).replaceAll('.', ','),
      c.lng.toStringAsFixed(6).replaceAll('.', ','),
      _csv(c.species),
      c.weightKg == null ? '' : c.weightKg!.toString().replaceAll('.', ','),
      _csv(c.bait),
      _csv(c.note),
    ].join(';'));
  }
  return _share('sondea-diario.csv', b.toString(), 'text/csv');
}

/// Una salida en GPX: el rastro y las capturas de ese día como waypoints.
Future<void> shareTripGpx(
  String title,
  List<List<double>> track,
  List<Catch> catches,
) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="Sondea" xmlns="http://www.topografix.com/GPX/1/1">');
  for (final c in catches) {
    final name = [c.species ?? 'Pez', if (c.weightKg != null) '${c.weightKg} kg'].join(' ');
    b.writeln('  <wpt lat="${c.lat}" lon="${c.lng}">'
        '<time>${c.createdAt.toUtc().toIso8601String()}</time>'
        '<name>${_esc(name)}</name>'
        '${c.bait == null ? '' : '<desc>${_esc(c.bait!)}</desc>'}</wpt>');
  }
  b
    ..writeln('  <trk><name>${_esc(title)}</name><trkseg>')
    ..writeAll([for (final p in track) '    <trkpt lat="${p[0]}" lon="${p[1]}"/>\n'])
    ..writeln('  </trkseg></trk>')
    ..writeln('</gpx>');
  return _share('sondea-salida.gpx', b.toString(), 'application/gpx+xml');
}

import 'package:latlong2/latlong.dart';

const _dist = Distance();
const _dirs = ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'];

String cardinal(double bearing) {
  final b = ((bearing % 360) + 360) % 360;
  return _dirs[((b + 22.5) ~/ 45) % 8];
}

double metersBetween(LatLng a, LatLng b) => _dist.as(LengthUnit.Meter, a, b);

double bearingTo(LatLng a, LatLng b) => (_dist.bearing(a, b) + 360) % 360;

String fmtDist(double m) => m >= 1000
    ? '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
    : '${m.round()} m';

String fmtKg(double w) {
  var s = w.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  s = s.replaceFirst(RegExp(r'\.$'), '');
  return s.replaceAll('.', ',');
}

String fmtDepth(double d) {
  final s = d.toStringAsFixed(1);
  return (s.endsWith('.0') ? s.substring(0, s.length - 2) : s).replaceAll('.', ',');
}

String two(int n) => n.toString().padLeft(2, '0');

String hhmm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

String fmtDate(DateTime t) =>
    '${two(t.day)}/${two(t.month)}/${t.year} ${hhmm(t)}';

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

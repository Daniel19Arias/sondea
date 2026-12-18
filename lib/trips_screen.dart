import 'package:flutter/material.dart';

import 'db.dart';
import 'export.dart';
import 'geo.dart';
import 'theme.dart';

const _dias = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

String dayKey(DateTime t) => '${t.year}-${two(t.month)}-${two(t.day)}';

String _dayLabel(String day) {
  final d = DateTime.parse(day);
  return '${_dias[d.weekday - 1]} ${d.day} ${_meses[d.month - 1]} ${d.year}';
}

String _duration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  return h > 0 ? '$h h $m min' : '${d.inMinutes} min';
}

/// Historial de salidas. Al elegir "Ver en el mapa" devuelve la salida.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key, required this.db, required this.reservoirNames});
  final LocalDb db;
  final Map<String, String> reservoirNames;

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  List<Trip>? _trips;
  List<Catch> _catches = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await widget.db.trips();
    final c = await widget.db.catches();
    if (mounted) {
      setState(() {
        _trips = t;
        _catches = c;
      });
    }
  }

  List<Catch> _catchesOf(Trip t) =>
      _catches.where((c) => dayKey(c.createdAt.toLocal()) == t.day).toList();

  @override
  Widget build(BuildContext context) {
    final trips = _trips;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis salidas'),
        actions: [
          IconButton(
            tooltip: 'Exportar diario (CSV)',
            icon: const Icon(Icons.ios_share),
            onPressed: _catches.isEmpty ? null : () => shareCatchesCsv(_catches),
          ),
        ],
      ),
      body: trips == null
          ? const Center(child: CircularProgressIndicator())
          : trips.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Aún no hay salidas. Se registran solas cuando usas la app con el GPS.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: trips.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final t = trips[i];
                    final cs = _catchesOf(t);
                    final kg = cs.fold<double>(0, (s, c) => s + (c.weightKg ?? 0));
                    final best = cs.fold<double>(0, (s, c) => (c.weightKg ?? 0) > s ? c.weightKg! : s);
                    final lines = [
                      '${_duration(t.duration)} · ${fmtDist(t.distanceM)}',
                      '${cs.length} ${cs.length == 1 ? 'pez' : 'peces'}'
                          '${kg > 0 ? ' · ${fmtKg(kg)} kg' : ''}'
                          '${best > 0 ? ' · mejor ${fmtKg(best)} kg' : ''}',
                    ];
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: kBrand,
                        child: Icon(Icons.route, color: Colors.white),
                      ),
                      title: Text('${_dayLabel(t.day)} · ${widget.reservoirNames[t.reservoirId] ?? t.reservoirId}'),
                      subtitle: Text(lines.join('\n')),
                      isThreeLine: true,
                      onTap: () => Navigator.pop(context, t),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          if (v == 'gpx') {
                            final pts = await widget.db.trackPoints(t.id);
                            await shareTripGpx(_dayLabel(t.day), pts, cs);
                          } else if (v == 'del') {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (d) => AlertDialog(
                                title: const Text('¿Borrar esta salida?'),
                                content: const Text(
                                    'Se borra el rastro. Las capturas se conservan en el diario.'),
                                actions: [
                                  TextButton(
                                      onPressed: () => Navigator.pop(d, false),
                                      child: const Text('Cancelar')),
                                  FilledButton(
                                      onPressed: () => Navigator.pop(d, true),
                                      child: const Text('Borrar')),
                                ],
                              ),
                            );
                            if (ok == true) {
                              await widget.db.deleteTrip(t.id);
                              await _load();
                            }
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'gpx', child: Text('Exportar GPX')),
                          PopupMenuItem(value: 'del', child: Text('Borrar')),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}

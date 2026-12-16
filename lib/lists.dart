import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'db.dart';
import 'geo.dart';
import 'sync.dart';
import 'theme.dart';

Future<bool> _confirm(BuildContext context, String what) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('¿Borrar $what?'),
      content: const Text('No se puede deshacer.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
      ],
    ),
  );
  return ok == true;
}

/// Diario de capturas. Al tocar una, devuelve su posición para centrar el mapa.
class DiaryScreen extends StatefulWidget {
  const DiaryScreen({super.key, required this.db});
  final LocalDb db;

  @override
  State<DiaryScreen> createState() => _DiaryScreenState();
}

class _DiaryScreenState extends State<DiaryScreen> {
  List<Catch>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await widget.db.catches();
    if (mounted) setState(() => _items = c);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Mi diario')),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? const Center(child: Text('Aún no has apuntado ningún pez.'))
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final c = items[i];
                    final title = [
                      c.species ?? 'Pez',
                      if (c.weightKg != null) '${fmtKg(c.weightKg!)} kg',
                    ].join(' · ');
                    final sub = [
                      fmtDate(c.createdAt.toLocal()),
                      if (c.bait != null) c.bait!,
                      if (c.note != null) c.note!,
                    ].join(' · ');
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: kAccent,
                        child: Icon(Icons.set_meal, color: Colors.white),
                      ),
                      title: Text(title),
                      subtitle: Text(sub),
                      onTap: () => Navigator.pop(context, LatLng(c.lat, c.lng)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (!await _confirm(context, 'esta captura')) return;
                          await widget.db.deleteCatch(c.id);
                          deleteRemote('catches', c.id);
                          await _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}

/// Puntos guardados. Al tocar uno, devuelve el punto para navegar hasta él.
class PointsScreen extends StatefulWidget {
  const PointsScreen({super.key, required this.db});
  final LocalDb db;

  @override
  State<PointsScreen> createState() => _PointsScreenState();
}

class _PointsScreenState extends State<PointsScreen> {
  List<Waypoint>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final w = await widget.db.waypoints();
    if (mounted) setState(() => _items = w);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Puntos guardados')),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Mantén pulsado el mapa para guardar un punto.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final w = items[i];
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: kBrand,
                        child: Icon(Icons.drag_handle, color: Colors.white),
                      ),
                      title: Text(w.name),
                      subtitle: const Text('Toca para que te lleve hasta aquí'),
                      onTap: () => Navigator.pop(context, w),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (!await _confirm(context, '«${w.name}»')) return;
                          await widget.db.deleteWaypoint(w.id);
                          deleteRemote('waypoints', w.id);
                          await _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_screen.dart';
import 'db.dart';
import 'main.dart' show hasBackend;
import 'sync.dart';

// Ortofoto PNOA (Instituto Geográfico Nacional, CC BY 4.0).
const _pnoaUrl = 'https://www.ign.es/wmts/pnoa-ma?request=GetTile&service=WMTS'
    '&version=1.0.0&layer=OI.OrthoimageCoverage&style=default'
    '&tilematrixset=GoogleMapsCompatible&TileMatrix={z}&TileRow={y}&TileCol={x}'
    '&format=image/jpeg';

const _store = FMTCStore('base');

class Reservoir {
  Reservoir({
    required this.id,
    required this.name,
    required this.center,
    required this.zoom,
    required this.bounds,
    required this.isobaths,
  });

  final String id;
  final String name;
  final LatLng center;
  final double zoom;
  final LatLngBounds bounds;
  final List<Isobath> isobaths;
}

class Isobath {
  Isobath(this.depthM, this.points);
  final double depthM;
  final List<LatLng> points;
}

Future<Reservoir> loadReservoir() async {
  final index = jsonDecode(await rootBundle.loadString('assets/reservoirs/index.json'))
      as List<dynamic>;
  final r = index.first as Map<String, dynamic>;
  LatLng ll(List<dynamic> v) => LatLng((v[0] as num).toDouble(), (v[1] as num).toDouble());

  final geo = jsonDecode(await rootBundle.loadString(r['isobaths'] as String))
      as Map<String, dynamic>;
  final isobaths = <Isobath>[];
  for (final f in (geo['features'] as List<dynamic>)) {
    final props = (f['properties'] ?? {}) as Map<String, dynamic>;
    final depth = (props['depth'] as num?)?.toDouble() ?? 0;
    final g = f['geometry'] as Map<String, dynamic>;
    List<LatLng> line(List<dynamic> coords) => [
          for (final c in coords)
            LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()) // GeoJSON = lng,lat
        ];
    if (g['type'] == 'LineString') {
      isobaths.add(Isobath(depth, line(g['coordinates'] as List<dynamic>)));
    } else if (g['type'] == 'MultiLineString') {
      for (final part in g['coordinates'] as List<dynamic>) {
        isobaths.add(Isobath(depth, line(part as List<dynamic>)));
      }
    }
  }

  final b = r['bounds'] as List<dynamic>;
  return Reservoir(
    id: r['id'] as String,
    name: r['name'] as String,
    center: ll(r['center'] as List<dynamic>),
    zoom: (r['zoom'] as num).toDouble(),
    bounds: LatLngBounds(ll(b[0] as List<dynamic>), ll(b[1] as List<dynamic>)),
    isobaths: isobaths,
  );
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.db});
  final LocalDb db;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _map = MapController();
  final _distance = const Distance();

  Reservoir? _reservoir;
  List<Catch> _catches = [];
  List<Waypoint> _waypoints = [];
  final List<LatLng> _track = [];
  LatLng? _me;
  Waypoint? _target;
  StreamSubscription<Position>? _posSub;
  double? _downloadProgress;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final reservoir = await loadReservoir();
    await _reload();
    if (!mounted) return;
    setState(() => _reservoir = reservoir);
    await _startLocation();
  }

  Future<void> _reload() async {
    final c = await widget.db.catches();
    final w = await widget.db.waypoints();
    if (!mounted) return;
    setState(() {
      _catches = c;
      _waypoints = w;
    });
  }

  Future<void> _startLocation() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return;
    }
    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 3,
      ),
    ).listen((p) {
      final ll = LatLng(p.latitude, p.longitude);
      setState(() {
        _me = ll;
        _track.add(ll);
      });
    });
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _sync() async {
    if (hasBackend) await syncPending(widget.db);
  }

  // ---- Capturas -----------------------------------------------------------

  Future<void> _addCatch() async {
    final pos = _me ?? _map.camera.center;
    final c = await widget.db.addCatch(pos.latitude, pos.longitude);
    await _reload();
    _sync();
    if (!mounted) return;
    _snack(_me == null ? 'Captura guardada en el centro del mapa' : 'Captura guardada');
    _editCatch(c);
  }

  Future<void> _editCatch(Catch c) async {
    final weight = TextEditingController(text: c.weightKg?.toString() ?? '');
    final bait = TextEditingController(text: c.bait ?? '');
    final species = TextEditingController(text: c.species ?? '');
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            24, 24, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: species,
                decoration: const InputDecoration(labelText: 'Especie (opcional)')),
            TextField(
                controller: weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Peso en kg (opcional)')),
            TextField(
                controller: bait,
                decoration: const InputDecoration(labelText: 'Cebo (opcional)')),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await widget.db.updateCatch(Catch(
        id: c.id,
        lat: c.lat,
        lng: c.lng,
        createdAt: c.createdAt,
        species: species.text.trim().isEmpty ? null : species.text.trim(),
        weightKg: double.tryParse(weight.text.replaceAll(',', '.')),
        bait: bait.text.trim().isEmpty ? null : bait.text.trim(),
      ));
      await _reload();
      _sync();
    }
  }

  // ---- Puntos y navegación ------------------------------------------------

  Future<void> _addWaypoint(LatLng at) async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Guardar punto'),
        content: TextField(
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nombre')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      await widget.db.addWaypoint(name.text.trim(), at.latitude, at.longitude);
      await _reload();
      _sync();
    }
  }

  void _openWaypoint(Waypoint w) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListTile(
          title: Text(w.name),
          trailing: FilledButton(
            onPressed: () {
              setState(() => _target = w);
              Navigator.pop(ctx);
            },
            child: const Text('Llévame aquí'),
          ),
        ),
      ),
    );
  }

  String _navText() {
    final me = _me, t = _target;
    if (t == null) return '';
    if (me == null) return 'Esperando GPS…';
    final to = LatLng(t.lat, t.lng);
    final m = _distance.as(LengthUnit.Meter, me, to);
    final bearing = (_distance.bearing(me, to) + 360) % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'];
    final card = dirs[((bearing + 22.5) ~/ 45) % 8];
    final dist = m >= 1000 ? '${(m / 1000).toStringAsFixed(2)} km' : '${m.round()} m';
    return '${t.name}: $dist · ${bearing.round()}° $card';
  }

  // ---- Offline ------------------------------------------------------------

  Future<void> _downloadOffline() async {
    final r = _reservoir;
    if (r == null) return;
    setState(() => _downloadProgress = 0);
    try {
      final region = RectangleRegion(r.bounds).toDownloadable(
        minZoom: 12,
        maxZoom: 17,
        options: TileLayer(urlTemplate: _pnoaUrl, userAgentPackageName: 'app.sondea'),
      );
      await for (final p in _store.download.startForeground(region: region)) {
        if (!mounted) return;
        setState(() => _downloadProgress = p.percentageProgress / 100);
      }
      _snack('Mapa de ${r.name} descargado');
    } catch (_) {
      _snack('No se pudo descargar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _downloadProgress = null);
    }
  }

  // ---- Cuenta -------------------------------------------------------------

  Future<void> _account() async {
    if (!hasBackend) {
      _snack('Esta compilación no tiene servidor configurado.');
      return;
    }
    final client = Supabase.instance.client;
    if (client.auth.currentUser == null) {
      final ok = await Navigator.of(context)
          .push<bool>(MaterialPageRoute(builder: (_) => const AuthScreen()));
      if (ok == true) {
        await _sync();
        _snack('Sesión iniciada');
      }
    } else {
      await _sync();
      await client.auth.signOut();
      _snack('Sincronizado y sesión cerrada');
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = _reservoir;
    if (r == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final target = _target;
    return Scaffold(
      appBar: AppBar(
        title: Text(r.name),
        actions: [
          IconButton(
            tooltip: 'Descargar mapa offline',
            icon: const Icon(Icons.download),
            onPressed: _downloadProgress == null ? _downloadOffline : null,
          ),
          IconButton(
            tooltip: 'Cuenta',
            icon: const Icon(Icons.account_circle),
            onPressed: _account,
          ),
        ],
        bottom: _downloadProgress == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(4),
                child: LinearProgressIndicator(value: _downloadProgress),
              ),
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: r.center,
              initialZoom: r.zoom,
              onLongPress: (_, ll) => _addWaypoint(ll),
            ),
            children: [
              TileLayer(
                urlTemplate: _pnoaUrl,
                userAgentPackageName: 'app.sondea',
                tileProvider: _store.getTileProvider(),
              ),
              PolylineLayer(polylines: [
                for (final i in r.isobaths)
                  Polyline(points: i.points, strokeWidth: 1.5, color: Colors.cyanAccent),
                if (_track.length > 1)
                  Polyline(points: _track, strokeWidth: 3, color: Colors.orangeAccent),
                if (target != null && _me != null)
                  Polyline(
                    points: [_me!, LatLng(target.lat, target.lng)],
                    strokeWidth: 3,
                    color: Colors.redAccent,
                  ),
              ]),
              MarkerLayer(markers: [
                for (final w in _waypoints)
                  Marker(
                    point: LatLng(w.lat, w.lng),
                    width: 40,
                    height: 40,
                    child: GestureDetector(
                      onTap: () => _openWaypoint(w),
                      child: const Icon(Icons.place, color: Colors.redAccent, size: 36),
                    ),
                  ),
                for (final c in _catches)
                  Marker(
                    point: LatLng(c.lat, c.lng),
                    width: 32,
                    height: 32,
                    child: GestureDetector(
                      onTap: () => _editCatch(c),
                      child: const Icon(Icons.set_meal, color: Colors.yellowAccent, size: 28),
                    ),
                  ),
                if (_me != null)
                  Marker(
                    point: _me!,
                    width: 24,
                    height: 24,
                    child: const Icon(Icons.my_location, color: Colors.blueAccent),
                  ),
              ]),
              const RichAttributionWidget(attributions: [
                TextSourceAttribution('PNOA © Instituto Geográfico Nacional (CC BY 4.0)'),
              ]),
            ],
          ),
          if (target != null)
            Positioned(
              top: 8,
              left: 8,
              right: 8,
              child: Card(
                child: ListTile(
                  title: Text(_navText()),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _target = null),
                  ),
                ),
              ),
            ),
          const Positioned(
            left: 8,
            bottom: 8,
            child: Text(
              'No es una carta náutica',
              style: TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addCatch,
        icon: const Icon(Icons.add),
        label: const Text('Pez'),
      ),
    );
  }
}

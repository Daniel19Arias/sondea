import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_screen.dart';
import 'catch_sheet.dart';
import 'db.dart';
import 'depth_map.dart';
import 'depth_sheet.dart';
import 'geo.dart';
import 'lists.dart';
import 'main.dart' show hasBackend;
import 'reservoir.dart';
import 'import_sounding.dart';
import 'sync.dart';
import 'trips_screen.dart';
import 'theme.dart';
import 'updater.dart';

// Ortofoto PNOA (Instituto Geográfico Nacional, CC BY 4.0).
const _pnoaUrl = 'https://www.ign.es/wmts/pnoa-ma?request=GetTile&service=WMTS'
    '&version=1.0.0&layer=OI.OrthoimageCoverage&style=default'
    '&tilematrixset=GoogleMapsCompatible&TileMatrix={z}&TileRow={y}&TileCol={x}'
    '&format=image/jpeg';

const _store = FMTCStore('base');

enum MapMode { foto, lleno, isobatas }

extension on MapMode {
  String get label => switch (this) {
        MapMode.foto => 'Foto',
        MapMode.lleno => 'Lleno',
        MapMode.isobatas => 'Isobatas',
      };
  MapMode get next => MapMode.values[(index + 1) % MapMode.values.length];
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.db});
  final LocalDb db;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _map = MapController();
  final _polyCache = <String, List<Polygon>>{};

  List<Reservoir> _reservoirs = [];
  int _ri = 0;
  MapMode _mode = MapMode.lleno;
  bool _full = false;
  double _rotation = 0;

  List<Catch> _catches = [];
  List<Waypoint> _waypoints = [];
  List<Sounding> _soundings = [];
  DepthRaster? _raster;
  int _overlaySeq = 0;
  double _zoom = 0;
  final List<LatLng> _track = [];
  LatLng? _me;
  Position? _pos;
  double _todayMeters = 0;
  String? _tripKey;
  Future<String>? _tripFuture;
  List<LatLng>? _shownTrack;
  final _camTick = ValueNotifier<int>(0);
  Waypoint? _target;
  StreamSubscription<Position>? _posSub;
  double? _downloadProgress;

  Reservoir get _res => _reservoirs[_ri];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final reservoirs = await loadReservoirs();
    _todayMeters = await widget.db.distanceOfDay(dayKey(DateTime.now()));
    await _reload();
    if (!mounted) return;
    setState(() {
      _reservoirs = reservoirs;
      _zoom = reservoirs.first.zoom;
    });
    _rebuildOverlay();
    _startLocation();
    _warnIfEstimate();
    checkAndUpdate(context);
    if (hasBackend && Supabase.instance.client.auth.currentUser != null) {
      await pullRemote(widget.db);
      await syncPending(widget.db);
      await _reload();
    }
  }

  Future<void> _reload() async {
    final c = await widget.db.catches();
    final w = await widget.db.waypoints();
    final s = await widget.db.soundings();
    if (!mounted) return;
    setState(() {
      _catches = c;
      _waypoints = w;
      _soundings = s;
    });
    if (_reservoirs.isNotEmpty) _rebuildOverlay();
  }

  List<Sounding> get _resSoundings =>
      _soundings.where((s) => s.reservoirId == _res.id).toList();

  /// Regenera la imagen de isobatas a partir de las sondas del embalse actual.
  Future<void> _rebuildOverlay() async {
    final seq = ++_overlaySeq;
    final s = _resSoundings;
    if (s.isEmpty) {
      if (mounted && _raster != null) setState(() => _raster = null);
      return;
    }
    final raster = await buildDepthRaster(
      lats: [for (final e in s) e.lat],
      lngs: [for (final e in s) e.lng],
      depths: [for (final e in s) e.depthM],
      alpha: _mode == MapMode.isobatas ? 255 : 150,
    );
    if (!mounted || seq != _overlaySeq) return;
    setState(() => _raster = raster);
  }

  // ---- Sondas -------------------------------------------------------------

  Future<void> _addSounding({LatLng? at}) async {
    final pos = at ?? _me;
    if (pos == null) {
      _snack('Esperando GPS… o mantén pulsado el mapa para elegir el punto');
      return;
    }
    final depth = await showDepthSheet(context, title: 'Profundidad aquí');
    if (depth == null) return;
    await widget.db.addSounding(_res.id, pos.latitude, pos.longitude, depth);
    await _reload();
    _sync();
  }

  Future<void> _openSounding(Sounding s) async {
    final del = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Sonda: ${fmtDepth(s.depthM)} m'),
        content: Text(fmtDate(s.createdAt.toLocal())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cerrar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (del == true) {
      await widget.db.deleteSounding(s.id);
      deleteRemote('soundings', s.id);
      await _reload();
    }
  }

  Future<void> _longPress(LatLng at) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.place),
              title: const Text('Guardar punto'),
              onTap: () => Navigator.pop(ctx, 'point'),
            ),
            ListTile(
              leading: const Icon(Icons.straighten),
              title: const Text('Añadir sonda de profundidad aquí'),
              onTap: () => Navigator.pop(ctx, 'sound'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'point') {
      await _addWaypoint(at);
    } else if (choice == 'sound') {
      await _addSounding(at: at);
    }
  }

  Future<void> _startLocation() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return;
    }
    _posSub = Geolocator.getPositionStream(locationSettings: _locationSettings()).listen((p) {
      final ll = LatLng(p.latitude, p.longitude);
      final prev = _me;
      double? step; // metros recorridos desde el punto anterior, si es fiable
      if (p.accuracy <= 25) {
        step = prev == null ? 0 : metersBetween(prev, ll);
        if (step <= 2 && prev != null) step = null;
      }
      setState(() {
        if (step != null) _todayMeters += step;
        _pos = p;
        _me = ll;
        _track.add(ll);
      });
      if (step != null) _persistPoint(ll, step);
    });
  }

  /// Con el servicio en primer plano el GPS sigue con la pantalla apagada.
  LocationSettings _locationSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 2,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Sondea',
          notificationText: 'Registrando tu rastro de pesca',
          enableWakeLock: true,
        ),
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 2);
  }

  /// Guarda el punto en la salida de hoy (una por día y embalse).
  Future<void> _persistPoint(LatLng ll, double step) async {
    if (_reservoirs.isEmpty) return;
    final key = '${_res.id}|${dayKey(DateTime.now())}';
    if (_tripKey != key || _tripFuture == null) {
      _tripKey = key;
      _tripFuture = widget.db.ensureTrip(_res.id, dayKey(DateTime.now()));
    }
    final id = await _tripFuture!;
    await widget.db.addTrackPoint(id, ll.latitude, ll.longitude, step);
  }

  Future<void> _showTrip(Trip t) async {
    final pts = await widget.db.trackPoints(t.id);
    if (!mounted) return;
    if (pts.length < 2) {
      _snack('Esta salida no tiene rastro guardado');
      return;
    }
    final line = [for (final p in pts) LatLng(p[0], p[1])];
    setState(() => _shownTrack = line);
    _map.fitCamera(CameraFit.bounds(
      bounds: LatLngBounds.fromPoints(line),
      padding: const EdgeInsets.all(48),
    ));
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _sync() async {
    if (hasBackend) await syncPending(widget.db);
  }

  // ---- Capturas -----------------------------------------------------------

  Future<void> _addCatch() async {
    final at = _me ?? _map.camera.center;
    final fish = await widget.db.addCatch(at.latitude, at.longitude);
    await _reload();
    _sync();
    if (!mounted) return;
    if (_me == null) _snack('Sin GPS: guardado en el centro del mapa');
    await _openCatch(fish, isNew: true);
  }

  Future<void> _openCatch(Catch fish, {bool isNew = false}) async {
    final local = fish.createdAt.toLocal();
    final n = _catches.where((c) => sameDay(c.createdAt.toLocal(), local)).length;
    final hint = isNew
        ? '${n <= 1 ? 'Primer pez de hoy.' : 'Pez nº $n de hoy.'} '
            'Si quieres, apunta el peso y el cebo.'
        : null;
    final res = await showCatchSheet(
      context,
      fish: fish,
      title: '${isNew ? 'Pez guardado' : 'Pez'} · ${hhmm(local)}',
      hint: hint,
      canDelete: !isNew,
    );
    if (res == null) return;
    if (res.delete) {
      await widget.db.deleteCatch(fish.id);
      deleteRemote('catches', fish.id);
    } else if (res.updated != null) {
      await widget.db.updateCatch(res.updated!);
    }
    await _reload();
    _sync();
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
          decoration: const InputDecoration(labelText: 'Nombre'),
        ),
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

  /// Líneas informativas del panel: fondo bajo ti, destino o curva más cercana.
  List<String> _hintLines() {
    final me = _me;
    if (me == null) return [];
    final out = <String>[];

    Sounding? near;
    var best = 40.0;
    for (final s in _resSoundings) {
      final d = metersBetween(me, LatLng(s.lat, s.lng));
      if (d < best) {
        best = d;
        near = s;
      }
    }
    if (near != null) {
      out.add('≈ ${fmtDepth(near.depthM)} m de fondo (sonda a ${best.round()} m)');
    }

    final t = _target;
    if (t != null) {
      final to = LatLng(t.lat, t.lng);
      out.add('→ ${t.name}: ${fmtDist(metersBetween(me, to))} al ${cardinal(bearingTo(me, to))}');
    } else {
      final n = _res.nearestContour(me);
      if (n != null) {
        out.add(
            '→ Curva de ${n.depthM.round()} m: ${fmtDist(n.meters)} al ${cardinal(n.bearing)}');
      }
    }
    return out;
  }

  // ---- Offline ------------------------------------------------------------

  Future<void> _downloadOffline() async {
    final r = _res;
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
        await pullRemote(widget.db);
        await syncPending(widget.db);
        await _reload();
        _snack('Sesión iniciada');
      }
    } else {
      await _sync();
      await client.auth.signOut();
      _snack('Sincronizado y sesión cerrada');
    }
  }

  void _selectReservoir(int i) {
    setState(() => _ri = i);
    _map.move(_reservoirs[i].center, _reservoirs[i].zoom);
    _rebuildOverlay();
    _warned = false;
    _warnIfEstimate();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _camTick.dispose();
    _map.dispose();
    super.dispose();
  }

  // ---- UI -----------------------------------------------------------------

  List<Polygon> _polygons(Reservoir r) {
    final alpha = _mode == MapMode.isobatas ? 255 : 150;
    return _polyCache.putIfAbsent('${r.id}-$alpha', () {
      return [
        for (final b in r.bands)
          Polygon(
            points: b.outer,
            holePointsList: b.holes.isEmpty ? null : b.holes,
            color: depthColor(b.depthM).withAlpha(alpha),
          ),
      ];
    });
  }

  Widget _dot(Color color, {IconData? icon, double size = 26}) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
        ),
        child: icon == null ? null : Icon(icon, size: size * 0.55, color: Colors.white),
      );

  Widget _roundButton(IconData? icon, VoidCallback onTap, {Widget? child, String? tooltip}) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.white,
        elevation: 3,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: child ?? Icon(icon, color: kNavy),
          ),
        ),
      ),
    );
  }

  Widget _mapView(Reservoir r) {
    final heading = _headingDeg();
    final showDepth = _mode != MapMode.foto;
    final target = _target;
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: r.center,
        initialZoom: r.zoom,
        maxZoom: 19,
        backgroundColor: _mode == MapMode.isobatas ? kLand : const Color(0xFFE0E0E0),
        onLongPress: (_, ll) => _longPress(ll),
        onMapEvent: (_) {
          _camTick.value++;
          final rot = _map.camera.rotation;
          final z = _map.camera.zoom;
          if (rot != _rotation || (z - _zoom).abs() > 0.3) {
            setState(() {
              _rotation = rot;
              _zoom = z;
            });
          }
        },
      ),
      children: [
        if (_mode != MapMode.isobatas)
          TileLayer(
            urlTemplate: _pnoaUrl,
            userAgentPackageName: 'app.sondea',
            tileProvider: _store.getTileProvider(),
          ),
        if (showDepth) PolygonLayer(polygons: _polygons(r)),
        if (showDepth && _raster != null)
          OverlayImageLayer(overlayImages: [
            OverlayImage(
              bounds: LatLngBounds(
                LatLng(_raster!.south, _raster!.west),
                LatLng(_raster!.north, _raster!.east),
              ),
              imageProvider: MemoryImage(_raster!.png),
              gaplessPlayback: true,
            ),
          ]),
        PolylineLayer(polylines: [
          if (_shownTrack != null)
            Polyline(points: _shownTrack!, strokeWidth: 4, color: kBrand),
          if (_track.length > 1)
            Polyline(points: _track, strokeWidth: 3, color: Colors.orangeAccent),
          if (target != null && _me != null)
            Polyline(
              points: [_me!, LatLng(target.lat, target.lng)],
              strokeWidth: 3,
              color: kAccent,
              pattern: StrokePattern.dashed(segments: const [10, 8]),
            ),
        ]),
        MarkerLayer(markers: [
          if (_zoom >= 16 && _mode != MapMode.foto || _zoom >= 17)
            for (final s in _resSoundings)
              Marker(
                point: LatLng(s.lat, s.lng),
                width: 40,
                height: 20,
                rotate: true,
                child: GestureDetector(
                  onTap: () => _openSounding(s),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(220),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      fmtDepth(s.depthM),
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w800, color: kNavy),
                    ),
                  ),
                ),
              ),
          for (final w in _waypoints)
            Marker(
              point: LatLng(w.lat, w.lng),
              width: 34,
              height: 34,
              rotate: true,
              child: GestureDetector(
                onTap: () => _openWaypoint(w),
                child: _dot(kBrand, icon: Icons.drag_handle, size: 30),
              ),
            ),
          for (final c in _catches)
            Marker(
              point: LatLng(c.lat, c.lng),
              width: 30,
              height: 30,
              rotate: true,
              child: GestureDetector(
                onTap: () => _openCatch(c),
                child: _dot(kAccent, size: 22),
              ),
            ),
          if (_me != null)
            Marker(
              point: _me!,
              width: 40,
              height: 40,
              child: Transform.rotate(
                angle: (heading ?? 0) * math.pi / 180,
                child: const Icon(Icons.navigation, color: kBrand, size: 34),
              ),
            ),
        ]),
        const RichAttributionWidget(
          alignment: AttributionAlignment.bottomLeft,
          attributions: [
            TextSourceAttribution('PNOA © IGN'),
            TextSourceAttribution('No es una carta náutica'),
          ],
        ),
      ],
    );
  }

  double? _headingDeg() {
    final p = _pos;
    if (p == null || p.speed < 0.5 || p.heading < 0) return null;
    return p.heading;
  }

  Widget _topLeft(Reservoir r) {
    final acc = _pos?.accuracy;
    return Row(
      children: [
        _roundButton(Icons.menu, () => _scaffold.currentState?.openDrawer(), tooltip: 'Menú'),
        const SizedBox(width: 8),
        Material(
          color: Colors.white,
          elevation: 3,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.name,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: kNavy)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle,
                        size: 8, color: acc == null ? Colors.grey : Colors.green),
                    const SizedBox(width: 4),
                    Text(
                      acc == null ? 'Buscando GPS…' : 'GPS ±${acc.round()} m',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: acc == null ? Colors.grey.shade700 : Colors.green.shade700,
                      ),
                    ),
                  ],
                ),
                if (r.isEstimate || r.isDemo)
                  Text(
                    r.isDemo ? 'DATOS FICTICIOS' : 'ISOBATAS ESTIMADAS',
                    style: const TextStyle(
                        fontSize: 10, fontWeight: FontWeight.w800, color: kAccent),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _warned = false;

  /// Avisa (una vez por sesión) de que las isobatas del embalse son estimadas.
  void _warnIfEstimate() {
    final r = _res;
    if (_warned || !(r.isEstimate || r.isDemo) || !mounted) return;
    _warned = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(r.isDemo ? 'Datos ficticios' : 'Isobatas estimadas'),
        content: Text(
          r.isDemo
              ? 'Este embalse es solo una demostración del estilo del mapa.'
              : '${r.note ?? ''}\n\nPueden fallar bastante. Si hoy el nivel del agua es '
                  'distinto, las profundidades reales también lo serán. Mejóralas '
                  'midiendo con «+ Fondo». No es una carta náutica.',
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido')),
        ],
      ),
    );
  }

  Widget _controls() {
    return Column(
      children: [
        _roundButton(
          _full ? Icons.fullscreen_exit : Icons.fullscreen,
          () => setState(() => _full = !_full),
          tooltip: 'Pantalla completa',
        ),
        const SizedBox(height: 8),
        _roundButton(
          Icons.my_location,
          () {
            final me = _me;
            if (me != null) {
              _map.move(me, math.max(_map.camera.zoom, 16));
            } else {
              _snack('Esperando GPS…');
            }
          },
          tooltip: 'Mi posición',
        ),
        const SizedBox(height: 8),
        _roundButton(
          null,
          () => _map.rotate(0),
          tooltip: 'Norte arriba',
          child: Transform.rotate(
            angle: -_rotation * math.pi / 180,
            child: const Icon(Icons.navigation, color: kAccent),
          ),
        ),
      ],
    );
  }

  Widget _stat(String value, String label) => Expanded(
        child: Column(
          children: [
            Text(value,
                style: const TextStyle(
                    fontSize: 24, fontWeight: FontWeight.w800, color: kNavy)),
            Text(label, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
          ],
        ),
      );

  Widget _navPanel() {
    final speed = (_pos?.speed ?? 0) * 3.6;
    final h = _headingDeg();
    final today = _todayMeters >= 1000
        ? (_todayMeters / 1000).toStringAsFixed(1).replaceAll('.', ',')
        : _todayMeters.round().toString();
    final lines = _hintLines();
    return Card(
      elevation: 3,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _stat(speed.toStringAsFixed(1).replaceAll('.', ','), 'km/h'),
                _stat(h == null ? '–' : '${h.round()}° ${cardinal(h)}', 'rumbo'),
                _stat(today, _todayMeters >= 1000 ? 'km hoy' : 'm hoy'),
              ],
            ),
            if (lines.isNotEmpty) const Divider(height: 12),
            for (final line in lines)
              Row(
                children: [
                  Expanded(
                    child: Text(line,
                        style: const TextStyle(
                            color: kAccent, fontWeight: FontWeight.w700)),
                  ),
                  if (_target != null && line.startsWith('→'))
                    GestureDetector(
                      onTap: () => setState(() => _target = null),
                      child: const Icon(Icons.close, size: 20),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// Escala del mapa: la barra más larga "redonda" que cabe en ~110 px.
  Widget _scaleBar() {
    return ValueListenableBuilder<int>(
      valueListenable: _camTick,
      builder: (_, __, ___) {
        double mpp;
        try {
          final cam = _map.camera;
          mpp = 156543.03392 *
              math.cos(cam.center.latitude * math.pi / 180) /
              math.pow(2, cam.zoom);
        } catch (_) {
          return const SizedBox.shrink();
        }
        const nice = [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000];
        var m = nice.first.toDouble();
        for (final n in nice) {
          if (n / mpp <= 110) m = n.toDouble();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              fmtDist(m),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                shadows: [Shadow(blurRadius: 4)],
              ),
            ),
            Container(
              width: m / mpp,
              height: 7,
              decoration: const BoxDecoration(
                border: Border(
                  left: BorderSide(color: Colors.white, width: 2),
                  right: BorderSide(color: Colors.white, width: 2),
                  bottom: BorderSide(color: Colors.white, width: 2),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _layerChip() {
    return Material(
      color: Colors.white,
      elevation: 3,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () {
          setState(() => _mode = _mode.next);
          if (!_res.hasDepthData && _resSoundings.isEmpty && _mode != MapMode.foto) {
            _snack('Aún no hay profundidades: usa «+ Fondo» para añadir sondas');
          }
          _rebuildOverlay();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.layers, color: kBrand),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('MAPA',
                      style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 1,
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w700)),
                  Text(_mode.label,
                      style: const TextStyle(fontWeight: FontWeight.w800, color: kNavy)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Drawer _drawer() {
    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              color: kNavy,
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
              child: const Text('Sondea',
                  style: TextStyle(
                      color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('EMBALSES', style: TextStyle(fontSize: 11, letterSpacing: 1)),
            ),
            for (var i = 0; i < _reservoirs.length; i++)
              ListTile(
                selected: i == _ri,
                leading: const Icon(Icons.water),
                title: Text(_reservoirs[i].name),
                subtitle: _reservoirs[i].hasDepthData ||
                        _soundings.any((s) => s.reservoirId == _reservoirs[i].id)
                    ? null
                    : const Text('Sin datos de profundidad'),
                onTap: () {
                  Navigator.pop(context);
                  _selectReservoir(i);
                },
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.menu_book),
              title: const Text('Mi diario'),
              onTap: () async {
                Navigator.pop(context);
                final at = await Navigator.of(context).push<LatLng>(
                    MaterialPageRoute(builder: (_) => DiaryScreen(db: widget.db)));
                await _reload();
                if (at != null) _map.move(at, 17);
              },
            ),
            ListTile(
              leading: const Icon(Icons.route),
              title: const Text('Mis salidas'),
              onTap: () async {
                Navigator.pop(context);
                final names = {for (final r in _reservoirs) r.id: r.name};
                final t = await Navigator.of(context).push<Trip>(MaterialPageRoute(
                    builder: (_) => TripsScreen(db: widget.db, reservoirNames: names)));
                if (t != null) await _showTrip(t);
              },
            ),
            if (_shownTrack != null)
              ListTile(
                leading: const Icon(Icons.visibility_off),
                title: const Text('Ocultar rastro de la salida'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _shownTrack = null);
                },
              ),
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('Importar sondas (GPX/CSV)'),
              onTap: () async {
                Navigator.pop(context);
                final n = await importSoundings(context, widget.db, _res);
                if (n > 0) {
                  await _reload();
                  _sync();
                  _snack('$n sondas importadas');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.place),
              title: const Text('Puntos guardados'),
              onTap: () async {
                Navigator.pop(context);
                final w = await Navigator.of(context).push<Waypoint>(
                    MaterialPageRoute(builder: (_) => PointsScreen(db: widget.db)));
                await _reload();
                if (w != null) setState(() => _target = w);
              },
            ),
            ListTile(
              leading: const Icon(Icons.download),
              title: Text('Descargar mapa de ${_res.name}'),
              enabled: _downloadProgress == null,
              onTap: () {
                Navigator.pop(context);
                _downloadOffline();
              },
            ),
            ListTile(
              leading: const Icon(Icons.account_circle),
              title: Text(hasBackend && Supabase.instance.client.auth.currentUser != null
                  ? 'Cerrar sesión'
                  : 'Cuenta y sincronización'),
              onTap: () {
                Navigator.pop(context);
                _account();
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.system_update),
              title: const Text('Buscar actualizaciones'),
              onTap: () {
                Navigator.pop(context);
                checkAndUpdate(context, manual: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Aviso y créditos'),
              onTap: () {
                Navigator.pop(context);
                showAboutDialog(
                  context: context,
                  applicationName: 'Sondea',
                  children: const [
                    Text('No es una carta náutica. No la uses para tu seguridad en el agua.\n\n'
                        'Ortofoto: PNOA © Instituto Geográfico Nacional (CC BY 4.0).'),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_reservoirs.isEmpty) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final r = _res;
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      key: _scaffold,
      drawer: _drawer(),
      body: Stack(
        children: [
          _mapView(r),
          if (!_full) Positioned(top: pad.top + 8, left: 8, child: _topLeft(r)),
          Positioned(top: pad.top + 8, right: 8, child: _controls()),
          if (!_full && _me != null)
            Positioned(top: pad.top + 64, left: 8, right: 64, child: _navPanel()),
          if (!_full) Positioned(left: 8, bottom: pad.bottom + 40, child: _layerChip()),
          Positioned(left: 14, bottom: pad.bottom + 100, child: _scaleBar()),
          Positioned(
            right: 16,
            bottom: pad.bottom + 84,
            child: FilledButton.tonal(
              onPressed: _addSounding,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: kNavy,
                minimumSize: const Size(110, 48),
                shape: const StadiumBorder(),
                elevation: 3,
                textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              child: const Text('+ Fondo'),
            ),
          ),
          Positioned(
            right: 16,
            bottom: pad.bottom + 16,
            child: FilledButton(
              onPressed: _addCatch,
              style: FilledButton.styleFrom(
                backgroundColor: kAccent,
                foregroundColor: Colors.white,
                minimumSize: const Size(110, 56),
                shape: const StadiumBorder(),
                elevation: 4,
                textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              child: const Text('+ Pez'),
            ),
          ),
          if (_downloadProgress != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(value: _downloadProgress),
            ),
        ],
      ),
    );
  }
}

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

class Catch {
  Catch({
    required this.id,
    required this.lat,
    required this.lng,
    required this.createdAt,
    this.species,
    this.weightKg,
    this.bait,
    this.synced = false,
  });

  final String id;
  final double lat;
  final double lng;
  final DateTime createdAt;
  final String? species;
  final double? weightKg;
  final String? bait;
  final bool synced;

  factory Catch.fromRow(Map<String, Object?> r) => Catch(
        id: r['id']! as String,
        lat: r['lat']! as double,
        lng: r['lng']! as double,
        createdAt: DateTime.parse(r['created_at']! as String),
        species: r['species'] as String?,
        weightKg: r['weight_kg'] as double?,
        bait: r['bait'] as String?,
        synced: (r['synced'] as int? ?? 0) == 1,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'lat': lat,
        'lng': lng,
        'created_at': createdAt.toUtc().toIso8601String(),
        'species': species,
        'weight_kg': weightKg,
        'bait': bait,
        'synced': synced ? 1 : 0,
      };
}

class Waypoint {
  Waypoint({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.synced = false,
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final bool synced;

  factory Waypoint.fromRow(Map<String, Object?> r) => Waypoint(
        id: r['id']! as String,
        name: r['name']! as String,
        lat: r['lat']! as double,
        lng: r['lng']! as double,
        synced: (r['synced'] as int? ?? 0) == 1,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'synced': synced ? 1 : 0,
      };
}

/// Base de datos local (SQLite). Es la fuente de verdad: la app funciona sin red.
class LocalDb {
  LocalDb._(this._db);
  final Database _db;

  static Future<LocalDb> open() async {
    final path = p.join(await getDatabasesPath(), 'sondea.db');
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE catches(
            id TEXT PRIMARY KEY,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            created_at TEXT NOT NULL,
            species TEXT,
            weight_kg REAL,
            bait TEXT,
            synced INTEGER NOT NULL DEFAULT 0
          )''');
        await db.execute('''
          CREATE TABLE waypoints(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            synced INTEGER NOT NULL DEFAULT 0
          )''');
      },
    );
    return LocalDb._(db);
  }

  Future<Catch> addCatch(double lat, double lng) async {
    final c = Catch(id: _uuid.v4(), lat: lat, lng: lng, createdAt: DateTime.now());
    await _db.insert('catches', c.toRow());
    return c;
  }

  Future<void> updateCatch(Catch c) async => _db.update(
        'catches',
        c.toRow()..['synced'] = 0,
        where: 'id = ?',
        whereArgs: [c.id],
      );

  Future<List<Catch>> catches() async {
    final rows = await _db.query('catches', orderBy: 'created_at DESC');
    return rows.map(Catch.fromRow).toList();
  }

  Future<Waypoint> addWaypoint(String name, double lat, double lng) async {
    final w = Waypoint(id: _uuid.v4(), name: name, lat: lat, lng: lng);
    await _db.insert('waypoints', w.toRow());
    return w;
  }

  Future<List<Waypoint>> waypoints() async {
    final rows = await _db.query('waypoints', orderBy: 'name');
    return rows.map(Waypoint.fromRow).toList();
  }

  Future<List<Map<String, Object?>>> unsynced(String table) =>
      _db.query(table, where: 'synced = 0');

  Future<void> markSynced(String table, List<String> ids) async {
    if (ids.isEmpty) return;
    final marks = List.filled(ids.length, '?').join(',');
    await _db.rawUpdate('UPDATE $table SET synced = 1 WHERE id IN ($marks)', ids);
  }
}

import 'package:supabase_flutter/supabase_flutter.dart';

import 'db.dart';
import 'main.dart' show hasBackend;

SupabaseClient? get _client => hasBackend ? Supabase.instance.client : null;

/// Envía a Supabase lo que está pendiente. Si no hay sesión o red, no hace nada.
Future<void> syncPending(LocalDb db) async {
  final client = _client;
  final user = client?.auth.currentUser;
  if (client == null || user == null) return;

  try {
    final catches = await db.unsynced('catches');
    if (catches.isNotEmpty) {
      await client.from('catches').upsert([
        for (final r in catches)
          {
            'id': r['id'],
            'user_id': user.id,
            'lat': r['lat'],
            'lng': r['lng'],
            'created_at': r['created_at'],
            'species': r['species'],
            'weight_kg': r['weight_kg'],
            'bait': r['bait'],
            'note': r['note'],
          }
      ]);
      await db.markSynced('catches', [for (final r in catches) r['id']! as String]);
    }

    final sounds = await db.unsynced('soundings');
    if (sounds.isNotEmpty) {
      await client.from('soundings').upsert([
        for (final r in sounds)
          {
            'id': r['id'],
            'user_id': user.id,
            'reservoir_id': r['reservoir_id'],
            'lat': r['lat'],
            'lng': r['lng'],
            'depth_m': r['depth_m'],
            'created_at': r['created_at'],
          }
      ]);
      await db.markSynced('soundings', [for (final r in sounds) r['id']! as String]);
    }

    final wps = await db.unsynced('waypoints');
    if (wps.isNotEmpty) {
      await client.from('waypoints').upsert([
        for (final r in wps)
          {
            'id': r['id'],
            'user_id': user.id,
            'name': r['name'],
            'lat': r['lat'],
            'lng': r['lng'],
          }
      ]);
      await db.markSynced('waypoints', [for (final r in wps) r['id']! as String]);
    }
  } catch (_) {
    // Sin red o error temporal: se reintentará en la siguiente sincronización.
  }
}

/// Baja los datos de la cuenta (útil al entrar desde otro teléfono).
Future<void> pullRemote(LocalDb db) async {
  final client = _client;
  if (client == null || client.auth.currentUser == null) return;
  try {
    final catches = await client.from('catches').select();
    await db.insertSynced('catches', [
      for (final r in catches)
        {
          'id': r['id'],
          'lat': (r['lat'] as num).toDouble(),
          'lng': (r['lng'] as num).toDouble(),
          'created_at': r['created_at'],
          'species': r['species'],
          'weight_kg': (r['weight_kg'] as num?)?.toDouble(),
          'bait': r['bait'],
          'note': r['note'],
        }
    ]);
    final sounds = await client.from('soundings').select();
    await db.insertSynced('soundings', [
      for (final r in sounds)
        {
          'id': r['id'],
          'reservoir_id': r['reservoir_id'],
          'lat': (r['lat'] as num).toDouble(),
          'lng': (r['lng'] as num).toDouble(),
          'depth_m': (r['depth_m'] as num).toDouble(),
          'created_at': r['created_at'],
        }
    ]);
    final wps = await client.from('waypoints').select();
    await db.insertSynced('waypoints', [
      for (final r in wps)
        {
          'id': r['id'],
          'name': r['name'],
          'lat': (r['lat'] as num).toDouble(),
          'lng': (r['lng'] as num).toDouble(),
        }
    ]);
  } catch (_) {
    // Sin red: se intentará la próxima vez.
  }
}

/// Borra en el servidor (si hay sesión). Mejor esfuerzo.
Future<void> deleteRemote(String table, String id) async {
  final client = _client;
  if (client == null || client.auth.currentUser == null) return;
  try {
    await client.from(table).delete().eq('id', id);
  } catch (_) {}
}

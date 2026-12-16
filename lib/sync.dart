import 'package:supabase_flutter/supabase_flutter.dart';

import 'db.dart';

/// Envía a Supabase lo que está pendiente. Si no hay sesión o red, no hace nada.
Future<void> syncPending(LocalDb db) async {
  final client = Supabase.instance.client;
  final user = client.auth.currentUser;
  if (user == null) return;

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
          }
      ]);
      await db.markSynced('catches', [for (final r in catches) r['id']! as String]);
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

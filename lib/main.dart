import 'package:flutter/material.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'db.dart';
import 'map_screen.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

/// True si se compiló con las claves de Supabase (--dart-define).
bool get hasBackend => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await FMTCObjectBoxBackend().initialise();
  await const FMTCStore('base').manage.create();

  if (hasBackend) {
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  }

  final db = await LocalDb.open();
  runApp(SondeaApp(db: db));
}

class SondeaApp extends StatelessWidget {
  const SondeaApp({super.key, required this.db});
  final LocalDb db;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sondea',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF0B6E8A),
        useMaterial3: true,
      ),
      home: MapScreen(db: db),
    );
  }
}

import 'package:flutter/material.dart';

const kBrand = Color(0xFF0B66C3);
const kNavy = Color(0xFF0E2A47);
const kAccent = Color(0xFFE8472B);
const kLand = Color(0xFFF4EFE1);

ThemeData buildTheme() => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: kBrand, primary: kBrand),
      useMaterial3: true,
    );

const _stops = <(double, Color)>[
  (0, Color(0xFFE8472B)),
  (3, Color(0xFFF59E0B)),
  (6, Color(0xFFFACC15)),
  (10, Color(0xFF4ADE80)),
  (15, Color(0xFF2DD4BF)),
  (20, Color(0xFF38BDF8)),
  (30, Color(0xFF2563EB)),
  (50, Color(0xFF1E3A8A)),
];

/// Rampa de color por profundidad: rojo/naranja en la orilla, azul oscuro en lo hondo.
Color depthColor(double d) {
  if (d <= _stops.first.$1) return _stops.first.$2;
  for (var i = 1; i < _stops.length; i++) {
    if (d <= _stops[i].$1) {
      final a = _stops[i - 1];
      final b = _stops[i];
      return Color.lerp(a.$2, b.$2, (d - a.$1) / (b.$1 - a.$1))!;
    }
  }
  return _stops.last.$2;
}

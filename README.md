# Sondea

App Android para pescadores: mapa de embalses, registro de capturas con un toque, navegación hasta puntos guardados y datos locales que se sincronizan con la cuenta cuando hay red.

Proyecto independiente. Primer embalse: **La Jarosa** (Guadarrama, Madrid).

## Estado

- Mapa con ortofoto PNOA, descarga offline del área del embalse, GPS y rastro del día.
- "+ Pez": guarda la posición; especie, peso y cebo son opcionales.
- Mantén pulsado el mapa para guardar un punto; tócalo y pulsa "Llévame aquí" para ver distancia y rumbo (funciona sin cobertura).
- Cuenta y sincronización con Supabase (opcional).
- **Pendiente:** isobatas. `assets/reservoirs/jarosa.geojson` está vacío. Ver "Datos de profundidad".

## Arrancar

```bash
bash tool/setup_android.sh      # genera android/ y añade permisos
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://TU-PROYECTO.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=TU_CLAVE_ANON
```

Sin las claves la app funciona igual, solo sin cuenta.

## Backend

1. Crea un proyecto en Supabase.
2. Ejecuta `supabase/schema.sql` en el SQL Editor (activa RLS: cada usuario solo ve lo suyo).
3. En GitHub, añade los secretos `SUPABASE_URL` y `SUPABASE_ANON_KEY`. Cada push a `main` compila el APK y lo sube como artefacto.

La clave `anon` es pública por diseño; la seguridad la da RLS. Nunca pongas la `service_role` en la app.

## Datos de profundidad

Se necesita un GeoJSON de `LineString` con `properties.depth` (metros). Opciones:

- Pedir batimetría al titular del embalse o a la Confederación Hidrográfica del Tajo, y comprobar la licencia antes de publicarla.
- Medirla tú con una ecosonda que exporte GPX/CSV y generar las curvas con QGIS.
- Aceptar aportaciones de la comunidad por pull request, indicando fuente y licencia en cada archivo.

No copies mapas de otras apps: son obra de sus autores.

## Añadir un embalse

Añade una entrada en `assets/reservoirs/index.json` y su GeoJSON. (Hoy la app abre el primero; un selector es el siguiente paso natural.)

## Licencias y atribución

- Ortofoto: PNOA © Instituto Geográfico Nacional, CC BY 4.0.
- Código: elige una licencia antes de publicar (MIT o GPL-3.0 son habituales).

**Aviso:** no es una carta náutica. No te fíes de ella para la seguridad en el agua.

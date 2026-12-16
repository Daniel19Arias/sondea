#!/usr/bin/env bash
# Genera la carpeta android/ y añade los permisos necesarios. Idempotente.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d android ]; then
  flutter create --platforms=android --org app.sondea --project-name sondea .
  rm -rf test  # test de plantilla que no corresponde a esta app
fi

MANIFEST=android/app/src/main/AndroidManifest.xml
for perm in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION INTERNET; do
  if ! grep -q "android.permission.$perm" "$MANIFEST"; then
    sed -i "s|<application|<uses-permission android:name=\"android.permission.$perm\"/>\n    <application|" "$MANIFEST"
  fi
done
echo "Android listo."

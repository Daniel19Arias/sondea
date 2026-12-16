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
# objectbox_flutter_libs compila contra un SDK antiguo: forzamos uno reciente en las librerías.
if ! grep -q "sondea-compilesdk" android/build.gradle* 2>/dev/null; then
  if [ -f android/build.gradle.kts ]; then
    {
      cat <<'EOF'
// sondea-compilesdk
subprojects {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            extensions.configure<com.android.build.gradle.LibraryExtension> { compileSdk = 36 }
        }
    }
}

EOF
      cat android/build.gradle.kts
    } > android/build.gradle.kts.new
    mv android/build.gradle.kts.new android/build.gradle.kts
  else
    {
      cat <<'EOF'
// sondea-compilesdk
subprojects {
    afterEvaluate { p ->
        if (p.plugins.hasPlugin("com.android.library")) {
            p.android { compileSdk 36 }
        }
    }
}

EOF
      cat android/build.gradle
    } > android/build.gradle.new
    mv android/build.gradle.new android/build.gradle
  fi
fi
echo "Android listo."

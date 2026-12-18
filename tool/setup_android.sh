#!/usr/bin/env bash
# Genera la carpeta android/ y añade los permisos necesarios. Idempotente.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d android ]; then
  flutter create --platforms=android --org app.sondea --project-name sondea .
  rm -rf test  # test de plantilla que no corresponde a esta app
fi

MANIFEST=android/app/src/main/AndroidManifest.xml
for perm in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION INTERNET REQUEST_INSTALL_PACKAGES WRITE_EXTERNAL_STORAGE FOREGROUND_SERVICE FOREGROUND_SERVICE_LOCATION POST_NOTIFICATIONS; do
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
# ota_update exige declarar su FileProvider, su receiver y filepaths.xml; sin ellos
# la app se cierra al intentar instalar la actualización.
mkdir -p android/app/src/main/res/xml
cat > android/app/src/main/res/xml/filepaths.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<paths>
    <files-path name="internal_apk_storage" path="ota_update/" />
</paths>
XML
python3 - <<'PY'
import pathlib
p = pathlib.Path("android/app/src/main/AndroidManifest.xml")
s = p.read_text()
if "OtaUpdateFileProvider" in s:
    raise SystemExit(0)
block = '''        <provider
            android:name="sk.fourq.otaupdate.OtaUpdateFileProvider"
            android:authorities="${applicationId}.ota_update_provider"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/filepaths" />
        </provider>
        <receiver
            android:name="sk.fourq.otaupdate.InstallResultReceiver"
            android:exported="false">
            <intent-filter>
                <action android:name="${applicationId}.ACTION_INSTALL_COMPLETE" />
            </intent-filter>
        </receiver>
    '''
if "</application>" not in s:
    raise SystemExit("ERROR: no encuentro </application> en el manifiesto")
s = s.replace("</application>", block + "</application>", 1)
p.write_text(s)
print("Provider y receiver de ota_update añadidos")
PY

# ota_update exige "core library desugaring".
python3 - <<'PY'
import pathlib
p = pathlib.Path("android/app/build.gradle.kts")
if not p.exists():
    raise SystemExit(0)
s = p.read_text()
if "isCoreLibraryDesugaringEnabled" in s:
    raise SystemExit(0)
if "compileOptions {" not in s:
    print("AVISO: no encuentro compileOptions; activa el desugaring a mano")
    raise SystemExit(0)
s = s.replace("compileOptions {", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", 1)
s += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
p.write_text(s)
print("Desugaring activado")
PY

# Firma release con la clave fija si KEYSTORE_PATH/KEYSTORE_PASSWORD están definidos
# (CI). Sin ellas se usa la clave debug (suficiente para probar en local).
python3 - <<'PY'
import re, pathlib
p = pathlib.Path("android/app/build.gradle.kts")
if not p.exists():
    print("AVISO: no hay android/app/build.gradle.kts; firma sin configurar")
    raise SystemExit(0)
s = p.read_text()
if "create(\"sondea\")" in s:
    raise SystemExit(0)
block = '''    signingConfigs {
        create("sondea") {
            val ks = System.getenv("KEYSTORE_PATH")
            if (ks != null) {
                storeFile = file(ks)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = "sondea"
                keyPassword = System.getenv("KEYSTORE_PASSWORD")
            }
        }
    }

'''
old = 'signingConfig = signingConfigs.getByName("debug")'
if old not in s or "buildTypes {" not in s:
    print("AVISO: plantilla de Gradle distinta; revisa la firma a mano")
    raise SystemExit(0)
s = s.replace("buildTypes {", block + "    buildTypes {", 1)
s = s.replace(old, 'signingConfig = if (System.getenv("KEYSTORE_PATH") != null) signingConfigs.getByName("sondea") else signingConfigs.getByName("debug")', 1)
p.write_text(s)
print("Firma configurada")
PY
echo "Android listo."

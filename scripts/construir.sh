#!/bin/bash
# Arma "App PDF.app" en build/. Con --instalar la copia a /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

modo=release
if [[ "${1:-}" == "--captura" ]]; then modo=debug; fi
app="build/App PDF.app"

if [[ "$modo" == release ]]; then bash scripts/textos.sh; fi
swift build -c "$modo" --product AppPDF
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$modo" --show-bin-path)/AppPDF" "$app/Contents/MacOS/AppPDF"
cp -R Recursos/es.lproj Recursos/en.lproj "$app/Contents/Resources/"
if [[ -d Recursos/Motor ]]; then cp -R Recursos/Motor "$app/Contents/Resources/Motor"; fi
cp Recursos/Info.plist "$app/Contents/Info.plist"

# Firma local, con las mismas restricciones que exige Apple para distribuir. No necesita cuenta de desarrollador.
codesign --force --sign - --options runtime --entitlements Recursos/permisos.plist "$app"
codesign --verify --strict "$app"

if [[ "${1:-}" == "--instalar" ]]; then
    rm -rf "/Applications/App PDF.app"
    cp -R "$app" /Applications/
    echo "Quedó en /Applications/App PDF.app"
else
    echo "Quedó en $app"
fi

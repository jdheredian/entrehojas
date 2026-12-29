#!/bin/bash
# Arma "Entrehojas.app" en build/. Con --instalar la copia a /Applications y con --zip la deja lista para descargar.
set -euo pipefail
cd "$(dirname "$0")/.."

modo=release
if [[ "${1:-}" == "--captura" ]]; then modo=debug; fi
app="build/Entrehojas.app"

# Lo que se va a repartir no puede tener textos sin traducir.
if [[ "${1:-}" == "--zip" ]]; then bash scripts/textos.sh; fi
swift build -c "$modo" --product Entrehojas
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$modo" --show-bin-path)/Entrehojas" "$app/Contents/MacOS/Entrehojas"
cp -R Recursos/es.lproj Recursos/en.lproj "$app/Contents/Resources/"
if [[ -d Recursos/Motor ]]; then cp -R Recursos/Motor "$app/Contents/Resources/Motor"; fi
cp Recursos/Info.plist "$app/Contents/Info.plist"
cp Recursos/Licencias.txt "$app/Contents/Resources/"

# El ícono sale de Recursos/Icono.svg en los tamaños que pide macOS.
iconos="$PWD/.build/Icono.iconset"
mkdir -p "$iconos"
for t in 16 32 128 256 512; do
    sips -s format png -z "$t" "$t" Recursos/Icono.svg --out "$iconos/icon_${t}x$t.png" > /dev/null
    sips -s format png -z $((t * 2)) $((t * 2)) Recursos/Icono.svg --out "$iconos/icon_${t}x$t@2x.png" > /dev/null
done
iconutil -c icns "$iconos" -o "$app/Contents/Resources/Icono.icns"

# Quita los datos de depuración, que guardan la ruta de cada archivo en este computador.
if [[ "$modo" == release ]]; then strip -S "$app/Contents/MacOS/Entrehojas"; fi

# Firma local, con las mismas restricciones que exige Apple para distribuir. No necesita cuenta de desarrollador.
codesign --force --sign - --options runtime --entitlements Recursos/permisos.plist "$app"
codesign --verify --strict "$app"

if [[ "${1:-}" == "--instalar" ]]; then
    rm -rf "/Applications/Entrehojas.app"
    cp -R "$app" /Applications/
    echo "Quedó en /Applications/Entrehojas.app"
elif [[ "${1:-}" == "--zip" ]]; then
    # Lo que se reparte no puede llevar rutas de este computador, que muestran el nombre del usuario.
    if grep -rqaF "$HOME/" "$app"; then echo "El programa trae rutas de $HOME"; exit 1; fi
    zip="build/Entrehojas-$(plutil -extract CFBundleShortVersionString raw Recursos/Info.plist).zip"
    rm -f "$zip"
    ditto -c -k --keepParent "$app" "$zip"
    echo "Quedó en $zip"
else
    echo "Quedó en $app"
fi

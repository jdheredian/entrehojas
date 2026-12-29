#!/bin/bash
# Corre las pruebas sin Xcode. Recibe las mismas opciones que "swift test", por ejemplo --filter Paginas.
# Con CONSERVAR=/ruta deja ahí los PDF de cada prueba, y con CORPUS=lista.txt prueba también los PDF de esa lista.
set -euo pipefail
cd "$(dirname "$0")/.."

base=/Library/Developer/CommandLineTools/Library/Developer
swift test -Xswiftc -F"$base/Frameworks" -Xlinker -F"$base/Frameworks" \
    -Xlinker -rpath -Xlinker "$base/Frameworks" -Xlinker -rpath -Xlinker "$base/usr/lib" "$@"

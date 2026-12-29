#!/bin/bash
# Revisa que todos los textos de la app tengan su traducción en Recursos/en.lproj/Localizable.strings.
# El compilador saca los textos del código, así que no se escapa ninguno.
set -euo pipefail
cd "$(dirname "$0")/.."

d="$PWD/.build/textos"
rm -rf "$d"; mkdir -p "$d/Nucleo" "$d/Entrehojas"
swift build --product Entrehojas > "$d/salida.txt" || { cat "$d/salida.txt"; exit 1; }
modulos="$(swift build --show-bin-path)/Modules"

sacar() {
    local modulo=$1; shift
    local fuentes=()
    while IFS= read -r f; do fuentes+=("$f"); done < <(find "$PWD/Sources/$modulo" -name '*.swift')
    (cd "$d/$modulo" && xcrun swiftc -c -Onone -wmo -num-threads 6 -swift-version 5 -target arm64-apple-macos26.0 \
        -I "$modulos" -module-name "$modulo" "$@" "${fuentes[@]}" -emit-localized-strings -emit-localized-strings-path .)
}
sacar Nucleo &
nucleo=$!
sacar Entrehojas -parse-as-library
wait "$nucleo"

# Los que son solo un número, una sigla o un nombre propio se escriben igual en los dos idiomas.
iguales='^(%lld|%@|[A-Z0-9/ -]*|1-3, 5, 8-10|Apple Intelligence|Ollama|%@: %@|%lld\. %@|PDF/A-[123]b)$'
claves() { sed -E 's/\\"/"/g; s/\\\//\//g' | grep -vE "$iguales" | sort -u; }

for archivo in "$d"/*/*.stringsdata; do
    plutil -extract tables.Localizable json -o - "$archivo" 2>/dev/null | grep -oE '"key":"([^"\\]|\\.)*"' || true
done | sed -E 's/^"key":"//; s/"$//' | claves > "$d/codigo.txt"
plutil -convert json -o - Recursos/en.lproj/Localizable.strings | grep -oE '"([^"\\]|\\.)*":"' \
    | sed -E 's/^"//; s/":"$//' | claves > "$d/traducidos.txt"

faltan=$(comm -23 "$d/codigo.txt" "$d/traducidos.txt")
sobran=$(comm -13 "$d/codigo.txt" "$d/traducidos.txt")
if [[ -n "$sobran" ]]; then printf 'Traducciones que ya no se usan:\n%s\n' "$sobran"; fi
if [[ -n "$faltan" ]]; then printf 'Textos sin traducir:\n%s\n' "$faltan"; exit 1; fi
echo "Los $(wc -l < "$d/codigo.txt" | tr -d ' ') textos de la app están traducidos."

#!/bin/bash
# Compara la versión de cada programa que instala la app con la última publicada. No baja ni cambia nada.
# Para subir una versión se cambian juntos la dirección, el tamaño y la suma SHA-256 en Sources/Nucleo/Instalador.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

receta=Sources/Nucleo/Instalador.swift
pedir() { curl -fsSL --max-time 20 "$1"; }
campo() { plutil -extract "$1" raw -o - -; }
usada() { grep -oE "$1" "$receta" | head -1 | grep -oE '[0-9]+(\.[0-9]+)+(-[0-9]+)?'; }
comparar() {
    if [[ "$2" == "$3" ]]; then echo "$1 $2, al día"; else echo "$1 $2, hay una más nueva: $3"; fi
}

libreoffice=$(pedir https://download.documentfoundation.org/libreoffice/stable/ | grep -oE 'href="[0-9]+(\.[0-9]+)+/' | grep -oE '[0-9.]+' | sort -V | tail -1)
comparar LibreOffice "$(usada 'stable/[0-9.]+')" "$libreoffice"
comparar Ghostscript "$(usada 'ghostscript-[0-9.]+')" "$(pedir https://api.anaconda.org/package/conda-forge/ghostscript | campo latest_version)"
comparar Micromamba "$(usada 'download/[0-9.]+-[0-9]+/micromamba')" "$(pedir https://api.github.com/repos/mamba-org/micromamba-releases/releases/latest | campo tag_name)"
comparar Ollama "$(usada 'ollama/releases/download/v[0-9.]+')" "$(pedir https://api.github.com/repos/ollama/ollama/releases/latest | campo tag_name | tr -d v)"
comparar uv "$(usada 'uv/releases/download/[0-9.]+')" "$(pedir https://api.github.com/repos/astral-sh/uv/releases/latest | campo tag_name)"
comparar Docling "$(usada 'docling==[0-9.]+')" "$(pedir https://pypi.org/pypi/docling/json | campo info.version)"

#!/bin/bash
# Compila los archivos .po (carpeta po/) a .mo en la estructura que Lomiri
# espera: share/locale/<lang>/LC_MESSAGES/<dominio>.mo
#
# Este script lo ejecuta Clickable como hook 'prebuild', dentro de su
# contenedor Docker (que incluye gettext/msgfmt). Como el builder "pure" copia
# todo el árbol del proyecto al .click, los .mo generados aquí acaban en la
# ruta correcta dentro del paquete.

set -e

DOMAIN="io.github.gpantaleon.mastodon"
PO_DIR="po"
OUT_BASE="share/locale"

# Verificar que msgfmt esté disponible
if ! command -v msgfmt >/dev/null 2>&1; then
    echo "ADVERTENCIA: msgfmt no encontrado; se omite la compilación de traducciones."
    exit 0
fi

echo "Compilando traducciones..."

for po in "$PO_DIR"/*.po; do
    [ -e "$po" ] || continue
    lang=$(basename "$po" .po)
    outdir="$OUT_BASE/$lang/LC_MESSAGES"
    mkdir -p "$outdir"
    msgfmt "$po" -o "$outdir/$DOMAIN.mo"
    echo "  $lang -> $outdir/$DOMAIN.mo"
done

echo "Traducciones compiladas."

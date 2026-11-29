#!/bin/bash
# Compiles the .po files (po/ folder) to .mo in the layout Lomiri expects:
# share/locale/<lang>/LC_MESSAGES/<domain>.mo
#
# Clickable runs this script as a 'prebuild' hook inside its Docker
# container (which includes gettext/msgfmt). Since the "pure" builder copies
# the whole project tree into the .click, the .mo files generated here end up
# at the right path inside the package.

set -e

DOMAIN="io.github.gpantaleon.mastodon"
PO_DIR="po"
OUT_BASE="share/locale"

# Check that msgfmt is available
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

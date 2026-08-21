#!/bin/bash
# Compila los .po de po/ a .mo en share/locale/<lang>/LC_MESSAGES/<domain>.mo
# Ejecutado por el hook prebuild de Clickable. No requiere pip ni extensiones C;
# solo msgfmt (parte de gettext), que ya está en el SDK/host.
#
# Clickable ejecuta el prebuild dentro del contenedor docker con cwd en
# build/all/app, NO en la raíz del proyecto. Por eso usamos ${ROOT} (variable
# que Clickable exporta apuntando a la raíz del proyecto) en lugar de rutas
# relativas. Para ejecución manual fuera de Clickable, caemos a $(pwd).
set -e

DOMAIN="io.github.gpantaleon.mastodon"
ROOT="${ROOT:-$(pwd)}"

for po in "$ROOT"/po/*.po; do
  [ -e "$po" ] || continue
  lang=$(basename "$po" .po)
  out="$ROOT/share/locale/$lang/LC_MESSAGES/$DOMAIN.mo"
  mkdir -p "$(dirname "$out")"
  msgfmt "$po" -o "$out"
  echo "  compilado $lang -> $out"
done
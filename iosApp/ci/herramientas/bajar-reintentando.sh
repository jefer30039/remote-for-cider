#!/bin/bash
# Como bajar.sh, pero repite (con enlace firmado nuevo cada vez) hasta 8 veces si la red se corta.
# bajar-reintentando.sh RUN SALTAR SOLO   (ARTEFACTO=… como en bajar.sh)
HERE=$(cd "$(dirname "$0")" && pwd)
for i in 1 2 3 4 5 6 7 8; do
  if out=$("$HERE/bajar.sh" "$@" 2>&1) && echo "$out" | grep -q listo; then echo "$out" | tail -1; exit 0; fi
  echo "intento $i falló: $(echo "$out" | grep -E 'Error|error' | tail -1)" >&2
  sleep 20
done
exit 1

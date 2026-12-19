#!/bin/bash
# Capturas y vídeos de la app en el simulador contra el Cider de demostración (fake_cider.py).
#   DEMO_FIXTURES_KEY=… iosApp/ci/demo.sh <RemoteForCider.app> <carpeta de salida> [<.xctestrun>]
# Con el .xctestrun (xcodebuild build-for-testing) graba además los recorridos de UITests/DemoFlows.swift.
# En el simulador, 127.0.0.1 es el propio Mac: ahí escucha el Cider de mentira.
set -euo pipefail
APP=$1
OUT=$2
XCTESTRUN=${3:-}
# DEMO_FLOW=testX: de los recorridos, solo ese.
# DEMO_PART=capturas (solo las capturas y vídeos de arranque), recorridos (solo DemoFlows) o todo.
PART=${DEMO_PART:-todo}
HERE=$(cd "$(dirname "$0")" && pwd)
DEMO=$HERE/../Demo
WORK=$(mktemp -d)
BID=io.github.jefer30039.remoteforcider
mkdir -p "$OUT" "$OUT/bienvenida"

echo "::group::Cider de demostración"
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in "$DEMO/fixtures.tar.gz.enc" -pass env:DEMO_FIXTURES_KEY \
  | tar -xz -C "$WORK"
python3 -m venv "$WORK/venv"
# Con reintentos: un corte de red del runner (DNS) tumbaba la ejecución entera.
for i in 1 2 3 4 5; do
  "$WORK/venv/bin/pip" install -q aiohttp && break
  echo "pip falló (intento $i), reintento en 15 s"; sleep 15
done
"$WORK/venv/bin/python" -I "$DEMO/fake_cider.py" --fixtures "$WORK/fixtures" --strict-host >> "$OUT/fake-cider.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -sf -H "apptoken: demo" http://127.0.0.1:10767/api/v2/client/info >/dev/null && break; sleep 0.5; done
curl -sf -H "apptoken: demo" http://127.0.0.1:10767/api/v2/client/info
echo "::endgroup::"

echo "::group::Simulador"
# Simulador del runner: el flujo de CI ya lo arrancó al principio (SIM_UDID, en paralelo con la
# compilación); si no, se elige aquí. `bootstatus -b` espera a que acabe de arrancar.
SIM_DEVICE=${SIM_DEVICE:-iPhone 18 Pro Max}
SIM_RUNTIME=${SIM_RUNTIME:-iOS-27}
UDID=${SIM_UDID:-$("$HERE/sim.sh")}
echo "$SIM_DEVICE ($SIM_RUNTIME): $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl install "$UDID" "$APP"
echo "::endgroup::"

CONNECTED=(-ciderHost 127.0.0.1 -ciderPort 10768 -ciderToken demo)  # por el «puente» (FORBIDDEN_HOST como Cider 4.1)
SPANISH=(-AppleLanguages "(es)" -AppleLocale es_ES)

reset_demo() {
  curl -sf -X POST http://127.0.0.1:10767/demo/reset >/dev/null || echo "No se pudo reiniciar el Cider de demostración"
}

launch() {
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  reset_demo
  xcrun simctl launch "$UDID" "$BID" "$@" >/dev/null
}

# captura <nombre> <espera> <argumentos de lanzamiento…>
shot() {
  local name=$1 wait=$2
  shift 2
  launch "$@"
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png" >/dev/null
  echo "captura: $name.png"
}

# Parar una grabación sin esperarla para siempre: si `recordVideo` no termina de escribir en 30 s
# tras SIGINT (pasó en la ejecución 46445168870: el trabajo se cortó a los 90 min), se mata.
stop_rec() {
  kill -INT "$1" 2>/dev/null || true
  for _ in $(seq 150); do kill -0 "$1" 2>/dev/null || break; sleep 0.2; done
  if kill -0 "$1" 2>/dev/null; then echo "grabación colgada: se mata"; kill -KILL "$1" 2>/dev/null || true; fi
  wait "$1" 2>/dev/null || true
}

# video <nombre> <segundos> <argumentos de lanzamiento…>
video() {
  local name=$1 seconds=$2
  shift 2
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/$name.mp4" 2>/dev/null &
  local rec=$!
  sleep 1.5
  launch "$@"
  sleep "$seconds"
  stop_rec $rec
  echo "vídeo: $name.mp4"
}

if [ "$PART" != recorridos ]; then
xcrun simctl ui "$UDID" appearance light
shot 01-conectar-es 5 "${SPANISH[@]}"
shot 02-inicio-miniplayer-es 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab home
shot 03-biblioteca-albumes-es 10 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab library
shot 04-reproduccion-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES
# Radio en directo (forzada con la canción de demostración): "EN VIVO" y solo detener.
shot 04b-reproduccion-en-vivo-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoLive YES
shot 02b-miniplayer-en-vivo-es 10 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab home -demoLive YES
shot 07-letra-es 16 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoLyrics YES
shot 08-cola-es 12 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoQueue YES
# Modo AirPlay: el aviso de una sola vez, la tarjeta que lo explica y la cápsula computadora | AirPlay.
shot 04c-modo-airplay-aviso-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoAirPlayHint YES
shot 04d-modo-airplay-tarjeta-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoAirPlayIntro YES
shot 04e-modo-airplay-capsula-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -airplayMode YES
shot 04f-modo-airplay-reiniciar-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -airplayMode YES -demoAirPlayRestart YES
shot 04g-hoja-equipo-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoComputerSheet YES
shot 09-buscar-es 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search
shot 05-conectar-en 5
xcrun simctl ui "$UDID" appearance dark
shot 06-biblioteca-albumes-oscuro-es 10 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab library
xcrun simctl ui "$UDID" appearance light
# Página de artista con vídeo y logo (Zara Larsson), abierta desde Buscar como en la captura de Android.
shot 12-artista-zara-larsson 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search -demoArtist 570372593

# iPad: las mismas pantallas en horizontal. `simctl` no gira el simulador: lo hace una prueba de
# interfaz (UITests/DeviceRotation.swift) y la orientación se queda puesta hasta la siguiente.
rotate() {
  xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "id=$UDID" \
    -only-testing:"RemoteForCiderUITests/DeviceRotation/$1" >> "$OUT/giro.xcodebuild.log" 2>&1 \
    || echo "No se pudo girar el simulador ($1; ver giro.xcodebuild.log)"
}
if [[ "$SIM_DEVICE" == iPad* ]] && [ -n "$XCTESTRUN" ]; then
  mkdir -p "$OUT/horizontal"
  rotate testLandscape
  shot horizontal/01-conectar-es 5 "${SPANISH[@]}"
  shot horizontal/02-inicio-miniplayer-es 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab home
  shot horizontal/03-biblioteca-albumes-es 10 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab library
  shot horizontal/04-reproduccion-es 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES
  shot horizontal/07-letra-es 16 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoLyrics YES
  shot horizontal/08-cola-es 12 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES -demoQueue YES
  shot horizontal/09-buscar-es 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search
  shot horizontal/12-artista-zara-larsson 14 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search -demoArtist 570372593
  shot horizontal/bienvenida-found-es 4 "${SPANISH[@]}" -demoWelcome found
  shot horizontal/hoja-notFound-es 5 "${SPANISH[@]}" -demoWelcome notFound -demoTrouble YES
  shot horizontal/acerca-de-es 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab library -demoAbout YES
  rotate testPortrait
fi
# Y en vídeo, sin tocar nada: el vídeo del artista animándose detrás del logo (20 s).
video 12-artista-zara-larsson-cabecera 20 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search -demoArtist 570372593
# Bienvenida y "Acerca de" en cada estado, claro y oscuro, español e inglés (la app de Android las copia).
ENGLISH=(-AppleLanguages "(en)" -AppleLocale en_US)
for scheme in light dark; do
  xcrun simctl ui "$UDID" appearance $scheme
  for lang in es en; do
    if [ $lang = es ]; then L=("${SPANISH[@]}"); else L=("${ENGLISH[@]}"); fi
    for state in searching found waiting denied notFound manual; do
      shot "bienvenida/$state-$lang-$scheme" 4 "${L[@]}" -demoWelcome $state
    done
    # Qué falla (diagnóstico de conexión): la fila de cada causa en la bienvenida (solo en claro: en
    # oscuro ya está la de notFound) y su hoja.
    if [ $scheme = light ]; then
      for state in noNetwork noPermission stopped silent ciderClosed; do
        shot "bienvenida/$state-$lang-$scheme" 4 "${L[@]}" -demoWelcome $state
      done
    fi
    for state in noNetwork noPermission notFound stopped silent ciderClosed; do
      shot "bienvenida/hoja-$state-$lang-$scheme" 5 "${L[@]}" -demoWelcome $state -demoTrouble YES -demoVpn YES
    done
    # El mismo diagnóstico con la app emparejada: resultados fijos y uno de verdad contra el Cider de
    # demostración (debe salir "Todo funciona").
    for state in checking notHere rejected moved; do
      shot "bienvenida/hoja-$state-$lang-$scheme" 6 "${CONNECTED[@]}" "${L[@]}" -demoTab home -demoDoctor $state
    done
    shot "bienvenida/hoja-working-$lang-$scheme" 9 "${CONNECTED[@]}" "${L[@]}" -demoTab home -demoDoctor real
    # Aviso de cierre (informe de ejemplo), dentro de la app y en la bienvenida.
    shot "bienvenida/cierre-$lang-$scheme" 8 "${CONNECTED[@]}" "${L[@]}" -demoTab home -demoCrash YES
    shot "bienvenida/cierre-bienvenida-$lang-$scheme" 6 "${L[@]}" -demoWelcome found -demoCrash YES
    shot "bienvenida/acerca-de-$lang-$scheme" 8 "${CONNECTED[@]}" "${L[@]}" -demoTab library -demoAbout YES
    # Novedades tras actualizar (como si viniera de la alfa 1).
    shot "bienvenida/novedades-$lang-$scheme" 6 "${CONNECTED[@]}" "${L[@]}" -demoTab home -demoWhatsNew YES
  done
done
# Sin conexión de verdad (un puerto donde no escucha nadie): el miniplayer invita a ver qué falla y el
# diagnóstico debe decir que el puente no está funcionando.
xcrun simctl ui "$UDID" appearance light
shot "bienvenida/miniplayer-sin-conexion-es" 9 -ciderHost 127.0.0.1 -ciderPort 10799 -ciderToken demo "${SPANISH[@]}" -demoTab library
shot "bienvenida/hoja-sin-conexion-de-verdad-es" 9 -ciderHost 127.0.0.1 -ciderPort 10799 -ciderToken demo "${SPANISH[@]}" -demoTab library -demoDoctor real
# Pantallas que no cargan: sin conexión (la Biblioteca de arriba) también en inglés y en una lista, y
# Cider respondiendo con error (un artista que el Cider de demostración no tiene: 404).
shot "bienvenida/error-sin-conexion-en" 9 -ciderHost 127.0.0.1 -ciderPort 10799 -ciderToken demo "${ENGLISH[@]}" -demoTab home
shot "bienvenida/error-de-cider-es" 9 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab search -demoArtist 1
shot "bienvenida/error-de-cider-en" 9 "${CONNECTED[@]}" "${ENGLISH[@]}" -demoTab search -demoArtist 1
# Informe de cierres de verdad: se provoca un cierre de cada tipo (Swift, Objective-C y Kotlin), se guarda
# el informe que dejó la app y, al volver a abrirla, el aviso y el informe tal como se enviaría.
mkdir -p "$OUT/cierre"
SUPPORT="$(xcrun simctl get_app_container "$UDID" "$BID" data)/Library/Application Support"
xcrun simctl ui "$UDID" appearance light
for kind in swift objc kotlin; do
  rm -f "$SUPPORT"/ultimo-cierre*.txt
  launch "${CONNECTED[@]}" -demoTab home -demoCrashNow $kind
  sleep 7
  cp "$SUPPORT/ultimo-cierre.txt" "$OUT/cierre/informe-$kind-crudo.txt" 2>/dev/null || echo "SIN INFORME DE CIERRE ($kind)"
  shot "cierre/aviso-$kind" 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab home
  cp "$SUPPORT/ultimo-cierre-revisado.txt" "$OUT/cierre/informe-$kind.txt" 2>/dev/null || echo "sin informe revisado ($kind)"
done
rm -f "$SUPPORT"/ultimo-cierre*.txt
# Icono en la pantalla de inicio (claro y oscuro): la app cerrada deja ver el escritorio.
mkdir -p "$OUT/icono"
for scheme in light dark; do
  xcrun simctl ui "$UDID" appearance $scheme
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  sleep 4
  xcrun simctl io "$UDID" screenshot "$OUT/icono/inicio-$scheme.png" >/dev/null && echo "captura: icono/inicio-$scheme.png"
done
xcrun simctl ui "$UDID" appearance light
video 10-arranque-hasta-reproduccion 10 "${CONNECTED[@]}" "${SPANISH[@]}" -demoOpenPlayer YES
video 11-arranque-biblioteca 8 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab library
# Pantalla de arranque hasta la bienvenida (la nota vuela al icono), en claro y en oscuro.
video 13-arranque-bienvenida 5 "${SPANISH[@]}" -demoWelcome notFound
xcrun simctl ui "$UDID" appearance dark
video 13-arranque-bienvenida-oscuro 5 "${SPANISH[@]}" -demoWelcome notFound
video 13-arranque-emparejada-oscuro 5 "${CONNECTED[@]}" "${SPANISH[@]}" -demoTab home
xcrun simctl ui "$UDID" appearance light
fi

# Recorridos de DemoFlows, todos en una sola tanda de xcodebuild (cada lanzamiento gastaba ~2 min en
# preparar las pruebas). Cada prueba pide su vídeo con archivos en $OUT/.flow (ver DemoFlows.record):
# `start` con el nombre → se reinicia el Cider de demostración, se empieza a grabar y se crea
# `recording`; `stop` → se para la grabación y se borra `recording`. Van en orden alfabético:
# testTintedGlass, que deja Liquid Glass teñido, es la última.
if [ -n "$XCTESTRUN" ] && [ "$PART" != capturas ]; then
  FLOW="$OUT/.flow"
  rm -rf "$FLOW"; mkdir -p "$FLOW"
  (
    rec=""
    while [ ! -f "$FLOW/done" ]; do
      if [ -f "$FLOW/start" ]; then
        name=$(cat "$FLOW/start"); rm -f "$FLOW/start"
        reset_demo
        xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/$name.mp4" 2>/dev/null &
        rec=$!
        sleep 1.5
        touch "$FLOW/recording"
        echo "vídeo: $name.mp4"
      fi
      if [ -f "$FLOW/stop" ]; then
        rm -f "$FLOW/stop"
        if [ -n "$rec" ]; then stop_rec "$rec"; rec=""; fi
        rm -f "$FLOW/recording"
      fi
      sleep 0.2
    done
    if [ -n "$rec" ]; then stop_rec "$rec"; fi
  ) &
  RECORDER=$!
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  TEST_RUNNER_DEMO_OUT="$(cd "$OUT" && pwd)" xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "id=$UDID" \
    -only-testing:"RemoteForCiderUITests/DemoFlows${DEMO_FLOW:+/$DEMO_FLOW}" > "$OUT/recorridos.xcodebuild.log" 2>&1 \
    || echo "Algún recorrido falló (ver recorridos.xcodebuild.log)"
  grep -E "Test Case .*(passed|failed)" "$OUT/recorridos.xcodebuild.log" || true
  touch "$FLOW/done"
  wait $RECORDER || true
  rm -rf "$FLOW"
fi

# Registro de la app (println de shared incluido) para depurar lo que no se ve.
xcrun simctl spawn "$UDID" log show --last 20m --style compact \
  --predicate "process == \"RemoteForCider\"" > "$OUT/app$([ "$PART" = todo ] || echo "-$PART").log" 2>&1 || true
# Sonda de los menús de vidrio (banco, categoría `menu`): geometría por fotograma y toques.
if [ "$PART" != capturas ]; then
  xcrun simctl spawn "$UDID" log show --last 90m --style compact \
    --predicate "process == \"RemoteForCider\" AND category == \"menu\"" > "$OUT/menus-sonda.log" 2>&1 || true
  echo "Líneas de la sonda de menús: $(grep -c ' F t=\| T t=' "$OUT/menus-sonda.log" || true)"
fi
# Informes de cierre de la app (el simulador los deja en los del Mac).
mkdir -p "$OUT/cierres"
cp ~/Library/Logs/DiagnosticReports/RemoteForCider* "$OUT/cierres/" 2>/dev/null || true
echo "Cierres de la app: $(ls "$OUT/cierres" | wc -l) (tres son los provocados para probar el informe de cierres)"
grep FALTA "$OUT/fake-cider.log" | sort -u > "$OUT/rutas-sin-grabar.txt" || true
echo "Rutas sin grabar: $(wc -l < "$OUT/rutas-sin-grabar.txt")"
grep FORBIDDEN_HOST "$OUT/fake-cider.log" > "$OUT/forbidden-host.txt" || true
echo "Peticiones rechazadas por FORBIDDEN_HOST (Cider 4.1): $(wc -l < "$OUT/forbidden-host.txt")"

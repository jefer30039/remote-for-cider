#!/usr/bin/env bash
# Remote for Cider — network bridge for Linux (systemd user service).
#
# Cider's API only listens on 127.0.0.1:10767. This forwards port 10768 from the
# network to it, so the Android app can reach Cider on your LAN or hotspot.
# Port 10767 can't be reused: Cider checks it on every interface at startup and
# moves to a random port if anything holds it.
#
# It also installs a small helper on port 10769 (python3) for what Cider doesn't
# expose: the computer's volume (wpctl or pactl) and the EasyEffects presets
# "Bocina" (bass on) / "Normal". It only answers with a token Cider accepts.
#
# Usage: ./install.sh [--interface IFACE] [--with-airplay]
#   --interface IFACE    only listen on that network interface (e.g. wlp3s0)
#                        instead of all of them. Recommended on laptops that join
#                        public Wi-Fi.
#   --with-easyeffects   accepted for compatibility (the helper is always installed).
#   --with-airplay       experimental, iPhone only (x86_64): also install an AirPlay
#                        receiver named "Cider". With the iPhone's output on it, the
#                        iPhone volume buttons change Cider's volume. Needs avahi-daemon
#                        and the remote-for-cider-airplay file next to this script.
set -euo pipefail

IFACE=""
WITH_AIRPLAY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --interface) IFACE="${2:?missing interface name}"; shift 2 ;;
    --with-easyeffects) shift ;;
    --with-airplay) WITH_AIRPLAY=1; shift ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

command -v socat >/dev/null || { echo "socat is required (e.g. sudo apt install socat)." >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required (e.g. sudo apt install python3)." >&2; exit 1; }
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$UNIT_DIR"

LISTEN="TCP-LISTEN:10768,reuseaddr,fork,keepalive"
[ -n "$IFACE" ] && LISTEN="$LISTEN,so-bindtodevice=$IFACE"

cat > "$UNIT_DIR/remote-for-cider-bridge.service" <<UNIT
[Unit]
Description=Remote for Cider: network bridge to Cider's API (port 10768)
After=network-online.target

[Service]
ExecStart=$(command -v socat) $LISTEN TCP:127.0.0.1:10767,keepalive
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT

SERVICES="remote-for-cider-bridge.service"

DATA="${XDG_DATA_HOME:-$HOME/.local/share}/remote-for-cider"
mkdir -p "$DATA"
cp "$(dirname "$0")/companion.py" "$DATA/companion.py"
cat > "$UNIT_DIR/remote-for-cider-companion.service" <<UNIT
[Unit]
Description=Remote for Cider: helper for the computer's volume and EasyEffects presets (port 10769)
After=network-online.target

[Service]
ExecStart=$(command -v python3) $DATA/companion.py 0.0.0.0 10769 $IFACE
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
SERVICES="$SERVICES remote-for-cider-companion.service"

AIRPLAY_RESTART=0
if [ "$WITH_AIRPLAY" = 1 ]; then
  BIN="$(dirname "$0")/remote-for-cider-airplay"
  [ -f "$BIN" ] || { echo "remote-for-cider-airplay is missing next to install.sh (it comes in the Linux bridge ZIP of the iPhone release)." >&2; exit 1; }
  [ "$(uname -m)" = x86_64 ] || { echo "The AirPlay receiver is only built for x86_64 for now." >&2; exit 1; }
  systemctl is-active --quiet avahi-daemon 2>/dev/null \
    || echo "Warning: avahi-daemon is not running, so the iPhone won't find the receiver (e.g. sudo systemctl enable --now avahi-daemon)." >&2
  DATA="${XDG_DATA_HOME:-$HOME/.local/share}/remote-for-cider"
  mkdir -p "$DATA"
  if systemctl --user is-active --quiet remote-for-cider-airplay.service; then
    # Restarting the receiver while an iPhone is connected leaves the iPhone volume buttons
    # dead until the iPhone restarts: never do it.
    if [ -x "$DATA/remote-for-cider-airplay" ] && "$DATA/remote-for-cider-airplay" --busy; then
      echo "An iPhone is connected to the AirPlay receiver right now. Switch the iPhone's audio" >&2
      echo "output back to the iPhone (or close the app and wait a few seconds), then run this again." >&2
      exit 1
    fi
    AIRPLAY_RESTART=1
  fi
  install -m 755 "$BIN" "$DATA/remote-for-cider-airplay"
  cat > "$UNIT_DIR/remote-for-cider-airplay.service" <<UNIT
[Unit]
Description=Remote for Cider: AirPlay receiver for the iPhone volume buttons (ports 7010 and 7012)
After=network-online.target avahi-daemon.service

[Service]
ExecStart=$DATA/remote-for-cider-airplay
Environment=RUST_LOG=info
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT
  SERVICES="$SERVICES remote-for-cider-airplay.service"
fi

systemctl --user daemon-reload
# shellcheck disable=SC2086
systemctl --user enable --now $SERVICES
# A new helper version only takes effect after a restart.
systemctl --user restart remote-for-cider-companion.service
if [ "$AIRPLAY_RESTART" = 1 ]; then systemctl --user restart remote-for-cider-airplay.service; fi
echo "Done. Listening on port 10768${IFACE:+ (interface $IFACE)}."
echo "If you use a firewall (e.g. ufw), allow TCP 10768 and 10769 from your local network."

if [ "$WITH_AIRPLAY" = 1 ]; then
  echo
  echo "AirPlay receiver \"Cider\" installed. If you use a firewall, also allow your local network"
  echo "to reach TCP 7010 and 7012 and the random ports AirPlay opens for audio."
  echo "It needs Cider's permission once: approve \"Remote for Cider (AirPlay)\" in Cider."
  STATUS=""
  for i in $(seq 1 75); do
    sleep 2
    STATUS="$("$DATA/remote-for-cider-airplay" --status 2>/dev/null || true)"
    case "$STATUS" in
      *'"paired":true'*) echo "Cider has approved it. Done."; exit 0 ;;
      *'"cider":false'*) [ "$i" -ge 3 ] && break ;;
    esac
  done
  case "$STATUS" in
    *'"cider":false'*) echo "Cider isn't open: it will ask for permission the next time you open it." ;;
    *) echo "Still waiting for Cider's approval; it will keep asking from time to time." ;;
  esac
fi

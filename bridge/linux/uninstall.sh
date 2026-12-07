#!/usr/bin/env bash
# Removes the Remote for Cider bridge (and the optional helper) user services.
set -euo pipefail
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
AIRPLAY="${XDG_DATA_HOME:-$HOME/.local/share}/remote-for-cider/remote-for-cider-airplay"
if [ -x "$AIRPLAY" ] && "$AIRPLAY" --busy; then
  # Stopping the AirPlay receiver while an iPhone is connected leaves its volume buttons dead until it restarts.
  echo "An iPhone is connected to the AirPlay receiver. Switch the iPhone's audio output back to" >&2
  echo "the iPhone (or close the app and wait a few seconds), then run this again." >&2
  exit 1
fi
for s in remote-for-cider-bridge remote-for-cider-companion remote-for-cider-airplay; do
  systemctl --user disable --now "$s.service" 2>/dev/null || true
  rm -f "$UNIT_DIR/$s.service"
done
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/remote-for-cider"
rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/remote-for-cider/airplay"
systemctl --user daemon-reload
echo "Removed."

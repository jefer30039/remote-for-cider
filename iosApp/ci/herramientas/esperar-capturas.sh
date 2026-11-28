#!/bin/bash
# Espera a que una ejecución suba el artefacto de capturas (o acabe) y las baja. esperar-capturas.sh RUN
cd "$(dirname "$0")"
until gh api "repos/jefer30039/remote-for-cider/actions/runs/$1/artifacts" --jq '.artifacts[].name' 2>/dev/null | grep -q simulator-screenshots \
  || [ "$(gh run view "$1" --json status --jq .status 2>/dev/null)" = completed ]; do sleep 30; done
ARTEFACTO=simulator-screenshots ./bajar.sh "$1" | tail -1

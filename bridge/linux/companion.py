#!/usr/bin/env python3
"""
Servicio auxiliar de Cider Remote en el PC: lo que Cider no expone.

Volumen de la computadora (salida por defecto, con wpctl de PipeWire o pactl):
  GET  /system-volume                          -> {"volume": 0-100, "muted": bool, "output": str}
  POST /system-volume {"volume": n, "muted": b} -> cambia lo que venga (subir el volumen quita el
                                                   silencio) y devuelve el estado
Modo bocina de EasyEffects (cargar el preset "Bocina" o "Normal"):
  GET  /easyeffects            -> {"bass": bool, "preset": str, "available": bool}
  POST /easyeffects {"bass":b} -> carga el preset y devuelve el estado

Seguridad: solo atiende peticiones con la cabecera `apptoken` de un token que
Cider acepte (se valida contra 127.0.0.1:10767 y se recuerda 5 minutos).
Uso: companion.py <ip-en-la-que-escuchar> [puerto] [interfaz]
Con [interfaz] (p. ej. wlp3s0) solo atiende por esa interfaz, sea cual sea su IP.
"""
import json
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 10769
IFACE = sys.argv[3] if len(sys.argv) > 3 else None
CIDER = "http://127.0.0.1:10767"
PRESET_ON, PRESET_OFF = "Bocina", "Normal"
EE = ["flatpak", "run", "--command=easyeffects", "com.github.wwmm.easyeffects"]

_valid_tokens: dict[str, float] = {}
_ee_lock = threading.Lock()  # una orden de EasyEffects a la vez


def authorized(token: str | None) -> bool:
    if not token:
        return False
    if _valid_tokens.get(token, 0) > time.time():
        return True
    try:
        req = urllib.request.Request(f"{CIDER}/api/v2/client/info", headers={"apptoken": token})
        with urllib.request.urlopen(req, timeout=5) as r:
            ok = r.status == 200
    except Exception:
        ok = False
    if ok:
        _valid_tokens[token] = time.time() + 300
    return ok


class EasyEffectsNotRunning(Exception):
    pass


def ee_running() -> bool:
    # Si el servicio no corre, la CLI arrancaría una instancia nueva (y colgada): no hacerlo.
    out = subprocess.run(["pgrep", "-f", "easyeffects --service-mode"], capture_output=True)
    return out.returncode == 0


def ee(*args: str) -> str:
    if not ee_running():
        raise EasyEffectsNotRunning()
    with _ee_lock:
        out = subprocess.run(EE + list(args), capture_output=True, text=True, timeout=20)
    return out.stdout


def state() -> dict:
    current = re.search(r"^output:\s*(.*)$", ee("-s"), re.MULTILINE)
    preset = current.group(1).strip() if current else ""
    presets = ee("-p")
    return {
        "bass": preset == PRESET_ON,
        "preset": preset,
        "available": PRESET_ON in presets and PRESET_OFF in presets,
    }


class NoAudioTool(Exception):
    pass


_vol_lock = threading.Lock()  # las teclas mandan órdenes seguidas: una a la vez y en orden


def run(*args: str) -> str:
    return subprocess.run(list(args), capture_output=True, text=True, timeout=5, check=True).stdout


def has(tool: str) -> bool:
    return shutil.which(tool) is not None


def volume_state() -> dict:
    if has("wpctl"):
        out = run("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@")  # "Volume: 0.69 [MUTED]"
        m = re.search(r"Volume:\s*([\d.]+)", out)
        name = re.search(r'node\.(?:description|nick)\s*=\s*"([^"]*)"', run("wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"))
        return {
            "volume": round(float(m.group(1)) * 100) if m else 0,
            "muted": "MUTED" in out,
            "output": name.group(1) if name else "",
        }
    if has("pactl"):
        out = run("pactl", "get-sink-volume", "@DEFAULT_SINK@")  # "front-left: 45079 /  69% / -9,75 dB, …"
        levels = [int(x) for x in re.findall(r"(\d+)%", out)]
        muted = "yes" in run("pactl", "get-sink-mute", "@DEFAULT_SINK@")
        return {"volume": round(sum(levels) / len(levels)) if levels else 0, "muted": muted, "output": ""}
    raise NoAudioTool()


def set_volume(volume: int | None, muted: bool | None) -> dict:
    with _vol_lock:
        if volume is not None:
            volume = max(0, min(100, volume))
            # Como las teclas del sistema: mover el volumen quita el silencio.
            if muted is None and volume > 0:
                muted = False
        if has("wpctl"):
            if volume is not None:
                run("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{volume / 100:.2f}")
            if muted is not None:
                run("wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1" if muted else "0")
        elif has("pactl"):
            if volume is not None:
                run("pactl", "set-sink-volume", "@DEFAULT_SINK@", f"{volume}%")
            if muted is not None:
                run("pactl", "set-sink-mute", "@DEFAULT_SINK@", "1" if muted else "0")
        else:
            raise NoAudioTool()
        return volume_state()


class Handler(BaseHTTPRequestHandler):
    server_version = "CiderRemoteCompanion/2"

    def _send(self, code: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _guard(self) -> str | None:
        route = self.path.split("?")[0]
        if route not in ("/easyeffects", "/system-volume"):
            self._send(404, {"error": "NOT_FOUND"})
            return None
        if not authorized(self.headers.get("apptoken")):
            self._send(403, {"error": "UNAUTHORIZED_APP_TOKEN"})
            return None
        return route

    def _volume(self, body: dict | None) -> None:
        try:
            if body is None:
                self._send(200, volume_state())
                return
            volume = body.get("volume")
            muted = body.get("muted")
            self._send(200, set_volume(None if volume is None else int(volume), None if muted is None else bool(muted)))
        except NoAudioTool:
            self._send(503, {"error": "NO_AUDIO_TOOL", "message": "wpctl or pactl is required"})
        except (subprocess.SubprocessError, OSError) as e:
            self._send(503, {"error": "AUDIO_COMMAND_FAILED", "message": str(e)})

    def do_GET(self) -> None:
        route = self._guard()
        if route == "/system-volume":
            self._volume(None)
        elif route:
            try:
                self._send(200, state())
            except EasyEffectsNotRunning:
                self._send(503, {"error": "EASYEFFECTS_NOT_RUNNING"})

    def do_POST(self) -> None:
        route = self._guard()
        if not route:
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length) or b"{}")
            if route == "/system-volume":
                if not isinstance(body, dict) or ("volume" not in body and "muted" not in body):
                    raise ValueError()
                self._volume(body)
                return
            bass = bool(body["bass"])
        except Exception:
            message = '{"volume": 0-100, "muted": true|false}' if route == "/system-volume" else '{"bass": true|false}'
            self._send(400, {"error": "INVALID_REQUEST", "message": "body: " + message})
            return
        try:
            ee("-l", PRESET_ON if bass else PRESET_OFF)
            self._send(200, state())
        except EasyEffectsNotRunning:
            self._send(503, {"error": "EASYEFFECTS_NOT_RUNNING"})

    def log_message(self, fmt: str, *args) -> None:  # registro breve en el journal
        sys.stderr.write("%s %s\n" % (self.command, self.path))


class Server(ThreadingHTTPServer):
    def server_bind(self) -> None:
        if IFACE:
            # Solo esta interfaz (SO_BINDTODEVICE): funciona con cualquier IP de esa red.
            import socket
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, IFACE.encode())
        super().server_bind()


if __name__ == "__main__":
    Server((HOST, PORT), Handler).serve_forever()

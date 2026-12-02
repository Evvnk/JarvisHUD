#!/usr/bin/env python3
"""Serveur de voix local de Jarvis (127.0.0.1:8766). Rien ne sort du Mac.

POST /tts   corps : {"text": "..."}  ->  audio/wav
GET  /health                         ->  {"engine": ..., "voice": ...}

Le choix de la voix se fait dans ~/.openjarvis/voix/voix.json :
  {"engine": "voxtral", "voice": "fr_male"}                       # expressive (Mistral)
  {"engine": "piper", "model": "fr_FR-tom-medium", "speaker": 0}  # légère et rapide
Relancer le service après modification :
  launchctl kickstart -k gui/$(id -u)/ai.openjarvis.voix
"""
from __future__ import annotations

import io
import json
import re
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HOME = Path.home()
VOIX = HOME / ".openjarvis" / "voix"
PIPER_BIN = HOME / ".openjarvis" / ".venv" / "bin" / "piper"
CONFIG = VOIX / "voix.json"
DEFAULT = {"engine": "voxtral", "voice": "fr_male",
           "voxtral_model": "mlx-community/Voxtral-4B-TTS-2603-mlx-4bit",
           "model": "fr_FR-tom-medium", "speaker": 0,
           "length_scale": 1.05, "noise_scale": 0.75, "noise_w": 1.0}

# Prononciation : on réécrit les mots que les voix lisent mal.
LEXIQUE = [
    (r"\bOpenJarvis\b", "Open Jarvisse"),
    (r"\bJ\.?A\.?R\.?V\.?I\.?S\.?\b", "Jarvisse"),
    (r"\bJarvis\b", "Jarvisse"),
    (r"\bMLX\b", "M L X"),
    (r"\bQwen\b", "Kwen"),
    (r"\bmacOS\b", "mac O S"),
    (r"\bMac\b", "Mac"),
    (r"\bIA\b", "I A"),
    (r"\bAPI\b", "A P I"),
    (r"\bGo\b", "gigaoctets"),
    (r"(\d+)\s?%", r"\1 pour cent"),
    (r"\bOK\b", "okay"),
]


def prononcer(text: str) -> str:
    for motif, remplacement in LEXIQUE:
        text = re.sub(motif, remplacement, text)
    return text


def load_config() -> dict:
    cfg = dict(DEFAULT)
    if CONFIG.exists():
        cfg.update(json.loads(CONFIG.read_text(encoding="utf-8")))
    return cfg


class Engine:
    def __init__(self, cfg: dict):
        self.cfg = cfg
        self.lock = threading.Lock()  # une synthèse à la fois
        self.model = None
        if cfg["engine"] == "voxtral":
            from mlx_audio.tts.utils import load
            self.model = load(cfg["voxtral_model"])
            self.synth("Prêt.")  # préchauffe le modèle
        elif cfg["engine"] == "voxcpm":
            from mlx_audio.tts.utils import load_model
            self.model = load_model(cfg.get("voxcpm_model", "mlx-community/VoxCPM2-8bit"))
            self.reference = str(VOIX / cfg.get("reference", "reference-jarvis.wav"))
            self.synth("Prêt.")

    def synth(self, text: str) -> bytes:
        text = prononcer(text)
        with self.lock:
            if self.cfg["engine"] == "voxtral":
                return self._voxtral(text)
            if self.cfg["engine"] == "voxcpm":
                return self._voxcpm(text)
            return self._piper(text)

    def _voxcpm(self, text: str) -> bytes:
        """Voix VoxCPM2 clonée sur l'échantillon choisi : toujours la même voix."""
        import numpy as np
        import soundfile as sf
        chunks, rate = [], 48000
        for r in self.model.generate(text=text, ref_audio=self.reference,
                                      inference_timesteps=int(self.cfg.get("steps", 6))):
            chunks.append(np.array(r.audio))
            rate = r.sample_rate
        buf = io.BytesIO()
        sf.write(buf, np.concatenate(chunks), rate, format="WAV")
        return buf.getvalue()

    def _voxtral(self, text: str) -> bytes:
        import numpy as np
        import soundfile as sf
        chunks, rate = [], 24000
        for r in self.model.generate(text=text, voice=self.cfg["voice"]):
            chunks.append(np.array(r.audio))
            rate = r.sample_rate
        buf = io.BytesIO()
        sf.write(buf, np.concatenate(chunks), rate, format="WAV")
        return buf.getvalue()

    def _piper(self, text: str) -> bytes:
        import tempfile
        c = self.cfg
        with tempfile.NamedTemporaryFile(suffix=".wav") as tmp:
            subprocess.run(
                [str(PIPER_BIN), "-m", str(VOIX / "piper" / f"{c['model']}.onnx"),
                 "-s", str(c["speaker"]), "-f", tmp.name,
                 "--length-scale", str(c["length_scale"]), "--noise-scale", str(c["noise_scale"]),
                 "--noise-w-scale", str(c["noise_w"]), "--sentence-silence", "0.2"],
                input=text.encode(), capture_output=True, check=True)
            return Path(tmp.name).read_bytes()


ENGINE: Engine | None = None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):  # silencieux
        pass

    def _send(self, code: int, body: bytes, ctype: str):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            c = ENGINE.cfg
            voice = {"voxtral": c["voice"], "voxcpm": "VoxCPM2"}.get(c["engine"], c["model"])
            info = {"engine": c["engine"], "voice": voice}
            self._send(200, json.dumps(info).encode(), "application/json")
        else:
            self._send(404, b"", "text/plain")

    def do_POST(self):
        if self.path != "/tts":
            return self._send(404, b"", "text/plain")
        try:
            length = int(self.headers.get("Content-Length", 0))
            text = json.loads(self.rfile.read(length)).get("text", "").strip()
            if not text:
                return self._send(400, b"texte vide", "text/plain")
            self._send(200, ENGINE.synth(text), "audio/wav")
        except Exception as exc:  # noqa: BLE001
            self._send(500, str(exc).encode(), "text/plain")


if __name__ == "__main__":
    ENGINE = Engine(load_config())
    print(f"Voix prête : {ENGINE.cfg['engine']} sur 127.0.0.1:8766", flush=True)
    ThreadingHTTPServer(("127.0.0.1", 8766), Handler).serve_forever()

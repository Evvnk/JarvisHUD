#!/usr/bin/env python3
"""Détecteur « Hey Jarvis » (openWakeWord), 100 % local, sur 127.0.0.1:8767.

L'app Jarvis (qui a l'accès au micro) envoie le son en continu : PCM 16 bits,
16 kHz, mono. Le service répond « WAKE <score> » quand il entend « Hey Jarvis ».
Rien n'est enregistré : chaque bloc de 80 ms est analysé puis oublié.

Seuil réglable dans ~/.openjarvis/reveil/seuil.txt (défaut 0.25 ; plus haut = plus strict).
"""
from __future__ import annotations

import socket
from pathlib import Path

import numpy as np
from openwakeword.model import Model

HOST, PORT = "127.0.0.1", 8767
FRAME = 1280 * 2          # 80 ms à 16 kHz, en octets (int16)
import os
DUMP = bytearray() if os.environ.get("JARVIS_DUMP") else None
SEUIL_FICHIER = Path.home() / ".openjarvis" / "reveil" / "seuil.txt"


def seuil() -> float:
    try:
        return float(SEUIL_FICHIER.read_text().strip())
    except (OSError, ValueError):
        return 0.25


def main() -> None:
    model = Model(wakeword_models=["hey_jarvis"], inference_framework="onnx")
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((HOST, PORT))
    srv.listen(1)
    print(f"Détecteur « Hey Jarvis » prêt sur {HOST}:{PORT} (seuil {seuil()})", flush=True)

    while True:
        conn, _ = srv.accept()
        model.reset()
        buf, pause, limite = b"", 0, seuil()
        print("App Jarvis connectée", flush=True)
        try:
            while data := conn.recv(8192):
                buf += data
                if DUMP is not None and len(DUMP) < 16000 * 2 * 15:
                    DUMP.extend(data)
                    if len(DUMP) >= 16000 * 2 * 15:
                        import wave
                        with wave.open("/tmp/reveil-recu.wav", "wb") as w:
                            w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(bytes(DUMP))
                        print("Copie de contrôle écrite : /tmp/reveil-recu.wav", flush=True)
                while len(buf) >= FRAME:
                    frame = np.frombuffer(buf[:FRAME], dtype=np.int16)
                    buf = buf[FRAME:]
                    score = model.predict(frame)["hey_jarvis"]
                    if score > 0.1:
                        print(f"  score {score:.2f}", flush=True)
                    if pause > 0:
                        pause -= 1
                    elif score >= limite:
                        conn.sendall(f"WAKE {score:.2f}\n".encode())
                        print(f"Hey Jarvis détecté (score {score:.2f})", flush=True)
                        pause = 25          # ~2 s sans redéclencher
                        model.reset()
        except OSError:
            pass
        finally:
            conn.close()
            print("App Jarvis déconnectée", flush=True)


if __name__ == "__main__":
    main()

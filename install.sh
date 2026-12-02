#!/usr/bin/env bash
# Installe Jarvis HUD et ses services locaux sur un Mac Apple Silicon.
#
#   ./install.sh               tout installer (environnements Python, modèles, services, app)
#   ./install.sh --services    réinstaller seulement les scripts et les services launchd
#
# Idempotent : ce qui existe déjà (environnements, voix, config) est gardé.
# Tout va dans ~/.openjarvis et ~/Library/LaunchAgents ; rien n'est envoyé ailleurs.
set -euo pipefail
cd "$(dirname "$0")"

OJ="$HOME/.openjarvis"
AGENTS="$HOME/Library/LaunchAgents"
SERVICES=(mlx serve voix reveil hud)
ONLY_SERVICES=false
[[ "${1:-}" == "--services" ]] && ONLY_SERVICES=true

etape() { printf '\n\033[1;34m▸ %s\033[0m\n' "$*"; }
fini() { printf '  \033[32m✓\033[0m %s\n' "$*"; }

# --- Vérifications ------------------------------------------------------------
[[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]] \
    || { echo "Jarvis a besoin d'un Mac Apple Silicon (MLX)."; exit 1; }
command -v swift >/dev/null || { echo "Installe Xcode ou : xcode-select --install"; exit 1; }
PY="$(command -v python3 || true)"
[[ -n "$PY" ]] || { echo "Python 3 introuvable (brew install python)."; exit 1; }

mkdir -p "$OJ/bin" "$OJ/voix/piper" "$OJ/reveil" "$OJ/logs" "$OJ/memoire" "$AGENTS"

venv() {   # venv <dossier> <paquets…>
    local dir="$1"; shift
    if [[ -x "$dir/bin/python" ]]; then fini "environnement déjà présent : ${dir/#$HOME/~}"; return; fi
    "$PY" -m venv "$dir"
    "$dir/bin/python" -m pip install -q --upgrade pip
    "$dir/bin/python" -m pip install -q "$@"
    fini "environnement créé : ${dir/#$HOME/~}"
}

if ! $ONLY_SERVICES; then
    # --- OpenJarvis : API de discussion, Whisper, recherche web, Piper, MLX -----
    etape "OpenJarvis, MLX, Whisper et Piper"
    if [[ ! -d "$OJ/src/.git" ]]; then
        git clone --depth 1 https://github.com/open-jarvis/OpenJarvis.git "$OJ/src"
    fi
    venv "$OJ/.venv" -e "$OJ/src" mlx-lm faster-whisper piper-tts soundfile
    [[ -f "$OJ/config.toml" ]] || { cp services/config.example.toml "$OJ/config.toml"; fini "config.toml créée"; }

    # --- Voix française « Tom » pour Piper (légère, sert aussi de secours) ------
    etape "Voix Piper"
    base="https://huggingface.co/rhasspy/piper-voices/resolve/main/fr/fr_FR/tom/medium"
    for f in fr_FR-tom-medium.onnx fr_FR-tom-medium.onnx.json; do
        [[ -f "$OJ/voix/piper/$f" ]] || curl -fL --progress-bar -o "$OJ/voix/piper/$f" "$base/$f"
    done
    fini "fr_FR-tom-medium"

    # --- Serveur de voix (Voxtral via MLX, ou Piper) ---------------------------
    etape "Serveur de voix"
    venv "$OJ/tts-venv" mlx-audio soundfile numpy

    # --- Détecteur « Hey Jarvis » ------------------------------------------------
    etape "Détecteur « Hey Jarvis »"
    venv "$OJ/reveil/venv" openwakeword onnxruntime numpy soundfile
    "$OJ/reveil/venv/bin/python" -c "import openwakeword.utils as u; u.download_models(['hey_jarvis'])" >/dev/null 2>&1 \
        && fini "modèle hey_jarvis téléchargé" || echo "  (modèle hey_jarvis : téléchargement à réessayer)"
fi

# --- Scripts ------------------------------------------------------------------
etape "Scripts"
install -m 755 services/jarvis services/jarvis-chatgpt "$OJ/bin/"
install -m 644 services/jarvis_tts_server.py "$OJ/voix/"
install -m 644 services/jarvis_reveil.py "$OJ/reveil/"
fini "copiés dans ~/.openjarvis"

# --- L'app --------------------------------------------------------------------
if ! $ONLY_SERVICES; then
    etape "Application Jarvis"
    ./build.sh
fi

# --- Services launchd (modèles : __HOME__ → ton dossier personnel) ------------
etape "Services au démarrage de session"
for s in "${SERVICES[@]}"; do
    plist="$AGENTS/ai.openjarvis.$s.plist"
    sed "s#__HOME__#$HOME#g" "services/ai.openjarvis.$s.plist" > "$plist"
    launchctl bootout "gui/$(id -u)/ai.openjarvis.$s" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$plist"
    fini "ai.openjarvis.$s"
done

cat <<FIN

Jarvis est installé. Au premier lancement, autorise le micro et la reconnaissance vocale.
Le premier démarrage télécharge le modèle Qwen3.5 9B (environ 5 Go) : patiente quelques minutes.
Journaux : ~/.openjarvis/logs/   ·   Parler : « Hey Jarvis » ou ⌥⌘J
FIN

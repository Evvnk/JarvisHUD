# Jarvis HUD

Assistant vocal personnel pour macOS, **100 % local par défaut** : on lui parle (« Hey Jarvis » ou un double claquement de doigts), il comprend, réfléchit avec un modèle de langage qui tourne sur le Mac, et répond à voix haute. Rien ne part sur internet, sauf si on active explicitement le mode ChatGPT ou la recherche web.

L'interface est une fenêtre flottante en **Liquid Glass** (macOS 26+), accompagnée d'un petit robot qui vit sur le bureau et réagit à ce que fait Jarvis.

| Mode sombre | Mode clair |
|---|---|
| ![HUD en mode sombre](docs/hud-sombre.png) | ![HUD en mode clair](docs/hud-clair.png) |

<img src="docs/robot.png" alt="Les expressions du robot compagnon : veille, écoute, réflexion, réponse, content, erreur" width="120" align="right">

## Ce que fait Jarvis

- **Réveil mains libres** : « Hey Jarvis » (détecteur openWakeWord local) ou double claquement de doigts (classificateur de sons d'Apple). Raccourci clavier global **⌥⌘J**.
- **Conversation à la voix** : enregistrement jusqu'au silence, transcription Whisper locale, réponse en streaming, voix synthétisée phrase par phrase pour répondre vite. On peut l'interrompre (« stop », « attends »).
- **Mémoire** : « retiens que… », « oublie tout ». Les faits retenus et les derniers échanges restent dans un fichier sur le Mac.
- **Ouvrir des applications** : « ouvre Safari », « lance le Terminal »… (il ouvre seulement, il ne ferme et ne modifie rien).
- **Recherche web automatique** quand la question l'exige (météo, actualité, prix) : seule la requête part sur internet, la réponse est rédigée par le modèle local. Désactivable.
- **Mode ChatGPT optionnel** : « passe en mode ChatGPT » fait répondre ChatGPT via [Codex](https://github.com/openai/codex), avec l'abonnement de l'utilisateur. Il est coupé par défaut et s'affiche clairement dans l'interface quand il est actif.
- **Interface** :
  - HUD en verre réglable (curseur *Transparent → Teinté*) et apparence *Auto / Clair / Sombre* ;
  - télémétrie du Mac et état des services ;
  - journal de la conversation ;
  - robot compagnon déplaçable à la souris ;
  - icône dans la barre de menu.

## Comment ça marche

```
 micro ──► WakeListener ──► AudioRecorder ──► Whisper (jarvis serve :8765)
            « Hey Jarvis »     jusqu'au silence        │ texte
            double claquement                          ▼
                                     Assistant ── commandes locales (apps, mémoire, mode)
                                         │
                                         ├─► recherche web (si besoin)
                                         ├─► modèle local  : jarvis serve :8765 ─► MLX :8080 (Qwen3.5 9B)
                                         └─► mode cloud    : CodexBridge ─► ChatGPT
                                         │ réponse en streaming
                                         ▼
                                     Speaker ──► serveur de voix :8766 (Voxtral / Piper) ──► haut-parleurs
```

L'app native (Swift) gère le micro, l'interface et l'enchaînement. Les modèles tournent dans des **services locaux** lancés par `launchd`, qui n'écoutent que sur `127.0.0.1` :

| Service | Port | Rôle | Fichier |
|---|---|---|---|
| MLX (`mlx_lm.server`) | 8080 | Modèle de langage Qwen3.5 9B (4 bits) sur le GPU Apple | `services/ai.openjarvis.mlx.plist` |
| OpenJarvis (`jarvis serve`) | 8765 | API de discussion + transcription Whisper | `services/ai.openjarvis.serve.plist`, `services/jarvis` |
| Voix | 8766 | Synthèse vocale Voxtral (expressive) ou Piper (légère) | `services/jarvis_tts_server.py` |
| Réveil | 8767 | Détection « Hey Jarvis » (openWakeWord) | `services/jarvis_reveil.py` |
| HUD | — | L'app elle-même, lancée à l'ouverture de session | `services/ai.openjarvis.hud.plist` |

### Le code

| Fichier | Rôle |
|---|---|
| `App.swift` | Point d'entrée, fenêtre Liquid Glass, barre de menu, raccourci, modes de test en ligne de commande |
| `Assistant.swift` | Le cerveau : écoute → transcription → réponse → voix, commandes traitées sans modèle |
| `WakeListener.swift` | Écoute de fond : « Hey Jarvis », claquements de doigts, interruption |
| `AudioRecorder.swift` | Enregistrement avec détection de silence, export WAV |
| `JarvisAPI.swift` | Client du serveur OpenJarvis (transcription, discussion en streaming) |
| `CodexBridge.swift` | Mode cloud ChatGPT via Codex, en dossier vide et lecture seule |
| `Speaker.swift` | File de synthèse vocale, nettoyage du texte (markdown, liens, émojis) |
| `Memory.swift` | Mémoire durable (`~/.openjarvis/memoire/jarvis.json`) |
| `WebSearch.swift` | Décide si une question a besoin d'internet et lance la recherche |
| `AppLauncher.swift` | Trouve et ouvre une application installée (noms français, fautes de transcription) |
| `HUDView.swift`, `CoreView.swift` | L'interface et le noyau animé (la Terre à anneaux) |
| `Appearance.swift` | Réglages du verre et du mode clair/sombre |
| `NotchCompanion.swift` | Le robot compagnon flottant |
| `System.swift` | Télémétrie, notifications, raccourci clavier global (Carbon) |
| `Config.swift` | Adresses des services, personnalité de Jarvis, palette de couleurs |

## Technologies

- **Swift 5.10, SwiftUI + AppKit**, Swift Package Manager. macOS 14 minimum, Liquid Glass sur macOS 26+ (`NSGlassEffectView`, `glassEffect`).
- **AVFoundation** (micro, lecture), **Speech** (reconnaissance sur l'appareil, en secours), **SoundAnalysis** (claquements), **Network** (flux vers le détecteur de réveil), **Carbon** (raccourci global sans accès Accessibilité), **UserNotifications**.
- **[MLX](https://github.com/ml-explore/mlx) / mlx-lm** avec **Qwen3.5 9B** quantifié en 4 bits.
- **OpenJarvis** (`jarvis serve`) pour l'API de discussion, Whisper et la recherche web.
- **Voxtral** (Mistral, via MLX) ou **[Piper](https://github.com/rhasspy/piper)** (voix française « Tom ») pour la voix.
- **[openWakeWord](https://github.com/dscripka/openWakeWord)** pour « Hey Jarvis ».
- **Codex CLI** (facultatif) pour le mode ChatGPT.

## Installation

Prérequis : un Mac Apple Silicon (16 Go de RAM conseillés pour le modèle 9B), Xcode ou les Command Line Tools, Python 3.

1. **Les services** : installer OpenJarvis dans `~/.openjarvis/.venv` (avec `mlx-lm` et `piper-tts`), puis le serveur de voix et le détecteur de réveil dans leurs environnements virtuels. Les fichiers `.plist` de `services/` contiennent des chemins absolus vers le dossier personnel : **remplace le nom d'utilisateur par le tien**, copie-les dans `~/Library/LaunchAgents/`, puis :
   ```bash
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/ai.openjarvis.mlx.plist
   ```
   (même commande pour `serve`, `voix`, `reveil` et `hud`).
2. **L'app** :
   ```bash
   ./build.sh
   ```
   Elle est compilée en mode release, empaquetée avec son icône Liquid Glass, signée (certificat « Apple Development » s'il existe, sinon signature locale) et installée dans `~/Applications/Jarvis.app`.
3. Au premier lancement, autoriser le **micro** et la **reconnaissance vocale**.

### Vérifier sans micro

```bash
swift build
.build/debug/JarvisHUD --ask "Quelle est la capitale de l'Italie ?"   # chaîne complète, en texte
.build/debug/JarvisHUD --snapshot hud.png speaking sombre 0.35          # capture du HUD
.build/debug/JarvisHUD --faces robot.png                                # expressions du robot
.build/debug/JarvisHUD --test-reveil "hey jarvis" "jarvis est cool"     # mots de réveil
.build/debug/JarvisHUD --test-apps "ouvre safari" "lance le terminal"   # ouverture d'apps
```

## Vie privée

- Le micro est analysé au fil de l'eau : rien n'est enregistré tant que Jarvis n'est pas réveillé. La question parlée est écrite dans un seul fichier temporaire (`jarvis-voix.wav`), écrasé à chaque nouvelle question, puis transcrite en local.
- Le script `services/jarvis` retire toutes les clés d'API cloud de son environnement : sans le mode ChatGPT, aucun basculement vers le cloud n'est possible.
- Le mode ChatGPT n'utilise aucune clé stockée dans ce dépôt : c'est Codex qui gère sa propre connexion.
- La mémoire reste dans `~/.openjarvis/` et ne quitte jamais le Mac (sauf la question envoyée à ChatGPT en mode cloud).

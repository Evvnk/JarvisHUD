#!/usr/bin/env bash
# Construit Jarvis.app et l'installe dans ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Jarvis.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/JarvisHUD "$APP/Contents/MacOS/Jarvis"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Signature locale (ad hoc) : suffisante pour le micro et les notifications sur ce Mac.
codesign --force --deep --sign - "$APP"

mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Jarvis.app"
cp -R "$APP" "$HOME/Applications/Jarvis.app"
rm -rf "$APP"   # une seule copie, sinon Spotlight affiche deux « Jarvis »
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Jarvis.app"
echo "Installé : $HOME/Applications/Jarvis.app"
echo "Relancer : launchctl kickstart -k gui/\$(id -u)/ai.openjarvis.hud"

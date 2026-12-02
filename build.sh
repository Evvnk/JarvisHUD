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
# Icône Liquid Glass (Icon Composer) : compilée par actool en Assets.car + Jarvis.icns.
xcrun actool "$PWD/Resources/Jarvis.icon" --compile "$PWD/$APP/Contents/Resources" --app-icon Jarvis \
    --platform macosx --minimum-deployment-target 14.0 --target-device mac \
    --output-partial-info-plist /tmp/jarvis-icon-partial.plist \
    --enable-on-demand-resources NO --development-region fr >/dev/null

# Signature stable avec le certificat « Apple Development » du Mac : macOS garde
# les autorisations (micro, reconnaissance vocale) d'une version à l'autre.
# Sans certificat, on retombe sur une signature locale (ad hoc).
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')"
if [ -n "$IDENTITY" ]; then
    codesign --force --deep \
        --sign "$IDENTITY" "$APP"
else
    codesign --force --deep --sign - "$APP"
fi

mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Jarvis.app"
cp -R "$APP" "$HOME/Applications/Jarvis.app"
rm -rf "$APP"   # une seule copie, sinon Spotlight affiche deux « Jarvis »
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Jarvis.app"
echo "Installé : $HOME/Applications/Jarvis.app"
echo "Relancer : launchctl kickstart -k gui/\$(id -u)/ai.openjarvis.hud"

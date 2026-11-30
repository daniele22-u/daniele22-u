#!/usr/bin/env bash
# Crea un'immagine disco installabile: build/InterviewCopilot.dmg
# (esegue prima build_app.sh se l'app non esiste).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Interview Copilot.app"
DMG="build/InterviewCopilot.dmg"

[[ -d "$APP" ]] || ./scripts/build_app.sh

STAGING="$(mktemp -d)"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
hdiutil create -volname "Interview Copilot" -srcfolder "$STAGING" -ov -format UDZO "$DMG"
rm -rf "$STAGING"

echo "Creato: $DMG"
echo "Per la distribuzione ad altri utenti: firma con Developer ID e notarizza (vedi README)."

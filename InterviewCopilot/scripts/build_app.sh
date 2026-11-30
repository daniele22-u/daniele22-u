#!/usr/bin/env bash
# Crea "build/Interview Copilot.app" a partire dal pacchetto Swift.
#
# Uso:
#   ./scripts/build_app.sh                 # build release per l'architettura corrente, firma ad-hoc
#   UNIVERSAL=1 ./scripts/build_app.sh     # binario universale (Apple Silicon + Intel)
#   SIGN_IDENTITY="Developer ID Application: Nome (TEAMID)" ./scripts/build_app.sh
#
# Con la firma ad-hoc (predefinita) macOS puo' richiedere di nuovo i permessi
# dopo ogni ricompilazione. Con un certificato stabile (Apple Development o
# Developer ID) i permessi restano associati all'app.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Interview Copilot"
EXECUTABLE="InterviewCopilot"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

echo "==> Compilazione (release)"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "==> Creazione bundle $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi
# Copia eventuali bundle di risorse generati da SwiftPM.
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;

echo "==> Firma ($SIGN_IDENTITY)"
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/InterviewCopilot.entitlements \
  --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --verbose "$APP"

echo ""
echo "Fatto: $APP"
echo "Avvio:  open \"$APP\""

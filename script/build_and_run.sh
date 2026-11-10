#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-run}"
case "$MODE" in
  run|--build-only|--verify|--debug|--logs|--telemetry) ;;
  *) echo "Usage: $0 [run|--build-only|--verify|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
APP_BUILD_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/Liddle-build.XXXXXX")"
NEXT_PARENT=""
cleanup() {
  /bin/rm -rf "$APP_BUILD_DIR"
  if [ -n "$NEXT_PARENT" ]; then /bin/rm -rf "$NEXT_PARENT"; fi
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="$APP_BUILD_DIR/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$APP_BUILD_DIR/ModuleCache"
STAGED_APP="$APP_BUILD_DIR/Liddle.app"
APP_DIR="${LIDDLE_APP_DIR:-$HOME/Applications}"
case "$APP_DIR" in /*) ;; *) echo "LIDDLE_APP_DIR must be an absolute path." >&2; exit 2;; esac
APP_BUNDLE="$APP_DIR/Liddle.app"
is_running() {
  local processes
  if ! processes="$(/bin/ps -axo comm=)"; then
    echo "Cannot inspect the existing app. Refusing to replace it." >&2
    exit 1
  fi
  printf '%s\n' "$processes" | /usr/bin/grep -Fx "$APP_BUNDLE/Contents/MacOS/LidSession" >/dev/null
}

# Packaging must never interrupt an installed app or an active session.
# Only stop this exact installation when it is going to be replaced.
if [ "$MODE" != --build-only ] && is_running; then
  /usr/bin/osascript -e 'tell application id "com.longarc.Lids" to quit' >/dev/null 2>&1 || true
  for attempt in {1..20}; do
    is_running || break
    /bin/sleep 1
  done
  if is_running; then
    echo "Liddle is still restoring. End its session before rebuilding." >&2
    exit 1
  fi
fi

swift build --disable-sandbox --scratch-path "$APP_BUILD_DIR" -c release
BUILD_BINARY="$(swift build --disable-sandbox --scratch-path "$APP_BUILD_DIR" -c release --show-bin-path)/LidSession"
mkdir -p "$STAGED_APP/Contents/MacOS"
cp "$BUILD_BINARY" "$STAGED_APP/Contents/MacOS/LidSession"
cat > "$STAGED_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LidSession</string>
<key>CFBundleIdentifier</key><string>com.longarc.Lids</string>
<key>CFBundleName</key><string>Liddle</string>
<key>CFBundleDisplayName</key><string>Liddle</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Stage outside synced Documents to keep File Provider metadata out of signatures.
# This local ad-hoc signature is not Developer ID signing or notarization.
/usr/bin/codesign --force --sign - "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"
if [ "$MODE" = --build-only ]; then
  mkdir -p "$ROOT_DIR/dist"
  /usr/bin/ditto -c -k --norsrc --keepParent "$STAGED_APP" "$ROOT_DIR/dist/Liddle.zip"
  echo "$ROOT_DIR/dist/Liddle.zip"
  exit 0
fi
if [ -L "$APP_BUNDLE" ]; then
  echo "Refusing to replace a symlinked app." >&2
  exit 1
fi
if [ -e "$APP_BUNDLE" ]; then
  EXISTING_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$APP_BUNDLE/Contents/Info.plist")"
  [ "$EXISTING_ID" = com.longarc.Lids ] || { echo "Refusing to replace an unrelated app." >&2; exit 1; }
fi
mkdir -p "$APP_DIR"
NEXT_PARENT="$(mktemp -d "$APP_DIR/.Liddle-stage.XXXXXX")"
NEXT_APP="$NEXT_PARENT/Liddle.app"
/usr/bin/ditto --norsrc "$STAGED_APP" "$NEXT_APP"
/usr/bin/codesign --verify --deep --strict "$NEXT_APP"
if [ -e "$APP_BUNDLE" ]; then
  mv "$APP_BUNDLE" "$APP_BUILD_DIR/Previous Liddle.app"
fi
if ! mv "$NEXT_APP" "$APP_BUNDLE"; then
  if [ -e "$APP_BUILD_DIR/Previous Liddle.app" ]; then
    mv "$APP_BUILD_DIR/Previous Liddle.app" "$APP_BUNDLE"
  fi
  exit 1
fi
/bin/rmdir "$NEXT_PARENT"
NEXT_PARENT=""
case "$MODE" in
  run) /usr/bin/open "$APP_BUNDLE" ;;
  --verify)
    /usr/bin/open "$APP_BUNDLE"
    /bin/sleep 2
    is_running
    echo "Build and launch verified: $APP_BUNDLE"
    ;;
  --debug) /usr/bin/lldb -- "$APP_BUNDLE/Contents/MacOS/LidSession" ;;
  --logs|--telemetry)
    /usr/bin/open "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate 'process == "LidSession"'
    ;;
esac

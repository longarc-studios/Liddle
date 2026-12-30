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
  if [ -n "$NEXT_PARENT" ]; then
    if [ -d "$NEXT_PARENT/Previous.saved" ]; then
      echo "Previous app retained at $NEXT_PARENT/Previous.saved" >&2
    else
      /bin/rm -rf "$NEXT_PARENT"
    fi
  fi
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="$APP_BUILD_DIR/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$APP_BUILD_DIR/ModuleCache"
STAGED_APP="$APP_BUILD_DIR/Liddle.app"
APP_DIR="${LIDDLE_APP_DIR:-$HOME/Applications}"
case "$APP_DIR" in /*) ;; *) echo "LIDDLE_APP_DIR must be an absolute path." >&2; exit 2;; esac
APP_BUNDLE="$APP_DIR/Liddle.app"
inspect_processes() {
  if ! processes="$(/bin/ps -axo comm=)"; then
    echo "Cannot inspect running apps. Installation stopped." >&2
    exit 1
  fi
}

require_idle() {
  inspect_processes
  if [[ "$processes" =~ /LidSession($|[[:space:]]) ]] || [ -e /private/var/db/com.longarc.Lids.guard ]; then
    echo "End the session and quit all copies of Liddle before installing." >&2
    exit 1
  fi
}

if [ "$MODE" != --build-only ]; then require_idle; fi

RELEASE_FLAGS=(-c release)
if [ "$MODE" != --debug ]; then RELEASE_FLAGS+=(-debug-info-format none); fi
swift build --disable-sandbox --scratch-path "$APP_BUILD_DIR" "${RELEASE_FLAGS[@]}"
BUILD_BINARY="$(swift build --disable-sandbox --scratch-path "$APP_BUILD_DIR" -c release --show-bin-path)/LidSession"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources" "$APP_BUILD_DIR/Liddle.iconset"
swift script/icon.swift Resources/Liddle.svg "$APP_BUILD_DIR/Liddle.iconset"
/usr/bin/iconutil -c icns -o "$STAGED_APP/Contents/Resources/Liddle.icns" "$APP_BUILD_DIR/Liddle.iconset"
cp "$BUILD_BINARY" "$STAGED_APP/Contents/MacOS/LidSession"
cat > "$STAGED_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LidSession</string>
<key>CFBundleIdentifier</key><string>com.longarc.Lids</string>
<key>CFBundleName</key><string>Liddle</string>
<key>CFBundleIconFile</key><string>Liddle.icns</string>
<key>CFBundleDisplayName</key><string>Liddle</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.2</string>
<key>CFBundleVersion</key><string>10</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Sign in temporary storage to avoid synced-folder metadata.
/usr/bin/codesign --force --sign - "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"
if [ "$MODE" = --build-only ]; then
  mkdir -p "$ROOT_DIR/dist"
  /usr/bin/ditto -c -k --norsrc --keepParent "$STAGED_APP" "$APP_BUILD_DIR/Liddle.zip"
  /bin/mv "$APP_BUILD_DIR/Liddle.zip" "$ROOT_DIR/dist/Liddle.zip"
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
require_idle
PREVIOUS="$NEXT_PARENT/Previous.saved"
if [ -e "$APP_BUNDLE" ]; then
  /bin/mv "$APP_BUNDLE" "$PREVIOUS"
fi
if ! /bin/mv "$NEXT_APP" "$APP_BUNDLE"; then
  if [ -d "$PREVIOUS" ]; then /bin/mv "$PREVIOUS" "$APP_BUNDLE"; fi
  exit 1
fi

if [ "$MODE" = --debug ]; then
  /usr/bin/lldb -- "$APP_BUNDLE/Contents/MacOS/LidSession"
else
  /usr/bin/open "$APP_BUNDLE" || echo "macOS did not open the app. Checking its process." >&2
  /bin/sleep 2
  inspect_processes
  if ! /usr/bin/grep -Fxq "$APP_BUNDLE/Contents/MacOS/LidSession" <<< "$processes"; then
    echo "Launch verification failed." >&2
    if [ -d "$PREVIOUS" ]; then
      require_idle
      /bin/mv "$APP_BUNDLE" "$NEXT_APP"
      /bin/mv "$PREVIOUS" "$APP_BUNDLE"
      echo "The previous version was restored." >&2
    fi
    exit 1
  fi
  echo "Build and launch verified: $APP_BUNDLE"
fi

if [ -d "$PREVIOUS" ]; then /bin/mv "$PREVIOUS" "$APP_BUILD_DIR/Previous.saved"; fi
if [ "$MODE" = --logs ] || [ "$MODE" = --telemetry ]; then
  /usr/bin/log stream --info --style compact --predicate 'process == "LidSession"'
fi

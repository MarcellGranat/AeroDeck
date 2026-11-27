#!/usr/bin/env bash
# Build AeroDeck.app with the Swift toolchain from Xcode or the Command Line Tools.
#   ./build.sh            -> build/AeroDeck.app
#   ./build.sh --install  -> also copy to /Applications and launch it
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null; then
  echo "swiftc not found. Install the Command Line Tools:  xcode-select --install" >&2
  exit 1
fi

APP="build/AeroDeck.app"
ARCH="$(uname -m)"
SDK="$(xcrun --show-sdk-path --sdk macosx)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ compiling ($ARCH)…"
swiftc -O -swift-version 5 -parse-as-library \
  -target "$ARCH-apple-macos13.0" -sdk "$SDK" \
  Sources/*.swift -o "$APP/Contents/MacOS/AeroDeck"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R skills "$APP/Contents/Resources/skills"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null
echo "✓ built $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x AeroDeck 2>/dev/null && sleep 0.5 || true
  rm -rf /Applications/AeroDeck.app
  cp -R "$APP" /Applications/
  echo "✓ installed to /Applications/AeroDeck.app"
  # `open` hands this shell's environment to the app: leave out the terminal session's.
  for v in $(compgen -e); do
    case "$v" in HERDR_*|CLAUDE*|AI_AGENT|GHOSTTY_*) unset "$v" ;; esac
  done
  open /Applications/AeroDeck.app
fi

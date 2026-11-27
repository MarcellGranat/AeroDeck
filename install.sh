#!/usr/bin/env bash
# Download AeroDeck, build it on this Mac and install it to /Applications.
#   curl -fsSL https://raw.githubusercontent.com/MarcellGranat/AeroDeck/main/install.sh | bash
set -euo pipefail

# Everything is inside main so that a cut-off download runs nothing.
main() {
  local url="${AERODECK_TARBALL:-https://github.com/MarcellGranat/AeroDeck/archive/refs/heads/main.tar.gz}"

  [ "$(uname -s)" = Darwin ] || die "AeroDeck only runs on macOS."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || die "AeroDeck needs macOS 13 or newer."
  command -v swiftc >/dev/null && xcrun --show-sdk-path --sdk macosx >/dev/null 2>&1 ||
    die "Swift is missing. Run  xcode-select --install  and try again."

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  echo "→ downloading AeroDeck…"
  curl -fsSL "$url" -o "$work/aerodeck.tar.gz" || die "download failed: $url"
  mkdir "$work/src"
  tar -xzf "$work/aerodeck.tar.gz" -C "$work/src" --strip-components 1

  # AERODECK_NO_INSTALL=1 only checks that it builds.
  if [ -n "${AERODECK_NO_INSTALL:-}" ]; then
    bash "$work/src/build.sh"
  else
    bash "$work/src/build.sh" --install
  fi

  command -v aerospace >/dev/null ||
    echo "! AeroSpace not found. Install it:  brew install --cask nikitabobko/tap/aerospace"
}

die() { echo "aerodeck install: $*" >&2; exit 1; }

main "$@"

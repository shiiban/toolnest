#!/bin/zsh
# Pulls the latest Toolnest from GitHub, builds it, installs it to Applications and reopens it.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$HOME/Library/Caches/ToolnestBuild"
LOG="$BUILD_DIR/build.log"
cd "$REPO"

echo "→ Getting the latest version from GitHub…"
git pull --ff-only origin main

echo "→ Building Toolnest (Release)…"
mkdir -p "$BUILD_DIR"
if ! xcodebuild -project Toolnest.xcodeproj -scheme Toolnest -configuration Release \
        -destination 'platform=macOS' -derivedDataPath "$BUILD_DIR" build > "$LOG" 2>&1; then
    echo "✗ Build failed. Errors:"
    grep -E "error:" "$LOG" | sort -u | head -30 || tail -30 "$LOG"
    echo "Full log: $LOG"
    exit 1
fi
BUILT="$BUILD_DIR/Build/Products/Release/Toolnest.app"

# Quit a running Toolnest gracefully (up to 10 s).
if pgrep -x Toolnest > /dev/null; then
    echo "→ Quitting the running Toolnest…"
    osascript -e 'quit app "Toolnest"' > /dev/null 2>&1 || true
    for _ in {1..20}; do pgrep -x Toolnest > /dev/null || break; sleep 0.5; done
    if pgrep -x Toolnest > /dev/null && [[ -n "${TOOLNEST_FROM_APP:-}" ]]; then
        # Started from Toolnest's own menu: the app may not answer its own quit request, so stop it directly.
        pkill -TERM -x Toolnest || true
        for _ in {1..10}; do pgrep -x Toolnest > /dev/null || break; sleep 0.5; done
    fi
    pgrep -x Toolnest > /dev/null && { echo "✗ Toolnest is still running (a job may be in progress). Quit it and run this again."; exit 1; }
fi

DEST_DIR="/Applications"
[[ -w "$DEST_DIR" ]] || { DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; }
DEST="$DEST_DIR/Toolnest.app"

echo "→ Installing to $DEST…"
rm -rf "$DEST"
ditto "$BUILT" "$DEST"

open "$DEST"
VERSION=$(defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")
BUILDNUM=$(defaults read "$DEST/Contents/Info" CFBundleVersion 2>/dev/null || echo "?")
COMMIT=$(git rev-parse --short HEAD)
echo "✓ Toolnest $VERSION ($BUILDNUM) installed from commit $COMMIT and opened."
osascript -e "display notification \"Version $VERSION, commit $COMMIT\" with title \"Toolnest updated\"" > /dev/null 2>&1 || true

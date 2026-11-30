#!/usr/bin/env bash
# Build Minpod.app and package it into a (non-notarized) drag-to-install .dmg,
# then check the image: it mounts, holds a signed Minpod.app of the right
# version, and has the Applications shortcut.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
"$ROOT/scripts/bundle.sh" release

APP="$ROOT/build/Minpod.app"
STAGING="$ROOT/build/dmg-staging"
DMG="$ROOT/build/Minpod.dmg"

rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/Minpod.app"
ln -s /Applications "$STAGING/Applications"

hdiutil create -volname "Minpod $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"

# Verify what we just built.
hdiutil verify "$DMG" >/dev/null
MOUNT="$(mktemp -d)"
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
trap 'hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true; rmdir "$MOUNT" 2>/dev/null || true' EXIT
test -x "$MOUNT/Minpod.app/Contents/MacOS/Minpod" || { echo "DMG is missing the app"; exit 1; }
test -L "$MOUNT/Applications" || { echo "DMG is missing the Applications shortcut"; exit 1; }
GOT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MOUNT/Minpod.app/Contents/Info.plist")"
[ "$GOT" = "$VERSION" ] || { echo "DMG app version is $GOT, expected $VERSION"; exit 1; }
codesign --verify --deep "$MOUNT/Minpod.app" || { echo "App signature is invalid"; exit 1; }

echo "Created $DMG ($(du -h "$DMG" | cut -f1)), Minpod $VERSION, verified"

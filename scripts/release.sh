#!/usr/bin/env bash
# Publish a GitHub release for the version in VERSION: run the tests, build and
# verify the DMG, tag the current commit, push it, and upload Minpod.dmg.
# Run from a clean main branch. Usage: ./scripts/release.sh [notes-file]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
NOTES="${1:-}"

[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "Release from main."; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "Tag $TAG already exists. Bump VERSION first."; exit 1
fi

swift test
./scripts/make-dmg.sh

git tag -a "$TAG" -m "Minpod $VERSION"
git push origin main "$TAG"

if [ -n "$NOTES" ]; then
    gh release create "$TAG" build/Minpod.dmg --title "Minpod $VERSION" --notes-file "$NOTES"
else
    gh release create "$TAG" build/Minpod.dmg --title "Minpod $VERSION" --generate-notes
fi
echo "Released $TAG"

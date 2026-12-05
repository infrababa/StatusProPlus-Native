#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)

./scripts/build_app.sh

ZIP="build/StatusPro-${VERSION}-macOS-arm64.zip"
rm -f "$ZIP" "$ZIP.sha256"

ditto -c -k --keepParent "build/StatusPro+.app" "$ZIP"
shasum -a 256 "$ZIP" > "$ZIP.sha256"

echo "Created $ZIP"
echo "Created $ZIP.sha256"

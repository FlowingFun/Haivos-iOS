#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/ensure-metal.sh
mkdir -p build
out=$(mktemp -d "$PWD/build/archive.XXXXXX")
trap 'rm -rf "$out"' EXIT
xcodebuild -project Haivos.xcodeproj -scheme Haivos -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/App.xcarchive" \
  MARKETING_VERSION="${1:-1.2.10}" CURRENT_PROJECT_VERSION="${2:-1}" \
  HAIVOS_API_BASE_URL="${HAIVOS_API_BASE_URL:-}" CODE_SIGNING_ALLOWED=NO archive
mkdir "$out/Payload"
cp -R "$out/App.xcarchive/Products/Applications/Haivos.app" "$out/Payload/"
(cd "$out" && zip -qry Haivos.ipa Payload)
mv "$out/Haivos.ipa" build/
cp Haivos/Assets.xcassets/AppIcon.appiconset/AppIcon.png build/icon.png
unzip -tq build/Haivos.ipa
shasum -a 256 build/Haivos.ipa

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
[[ "$config" == debug || "$config" == release ]] || exit 2
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
swift build --disable-sandbox -c "$config"
app=".build/$config/Orbit.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp tools/Info.plist "$app/Contents/"
if [[ "$config" == debug ]]; then
    plutil -replace CFBundleIdentifier -string app.orbit.diskexplorer.debug "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "Orbit Preview" "$app/Contents/Info.plist"
fi
cp ".build/$config/Orbit" "$app/Contents/MacOS/"
if [[ ! -e .build/Orbit.icns || tools/Icon.swift -nt .build/Orbit.icns ]]; then
    swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" tools/Icon.swift .build/Orbit.icns
fi
cp .build/Orbit.icns "$app/Contents/Resources/"
codesign --force --sign "${ORBIT_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"

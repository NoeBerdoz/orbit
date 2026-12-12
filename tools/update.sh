#!/bin/bash
# Replace an existing local build as a unit. Leave the old bundle in .build.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$HOME/Applications/Orbit.app"
source_app=.build/release/Orbit.app
if [[ ! -d "$app" || -L "$app" ]]; then
    echo 'No local Orbit installation found.' >&2
    exit 1
fi
for bundle in "$app" "$source_app"; do
    codesign --verify --strict "$bundle"
    [[ "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" == app.orbit.diskexplorer ]]
done
stage=$(mktemp -d .build/upgrade.XXXXXXXX)
ditto "$source_app" "$stage/Orbit.bundle"
codesign --verify --strict "$stage/Orbit.bundle"
swift -module-cache-path "$PWD/.build/cache" tools/Swap.swift "$stage/Orbit.bundle" "$app"
codesign --verify --strict "$app"
echo "Updated Orbit. Previous build saved in $stage/Orbit.bundle."

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$HOME/Applications/Orbit.app"
cli="$HOME/.local/bin/orbit"
src=.build/release/Orbit.app
codesign --verify --strict "$src"
if [[ -e "$app" || -L "$app" || -e "$cli" || -L "$cli" ]]; then
    echo 'Orbit.app or orbit already exists. Move the previous installation aside first.' >&2
    exit 1
fi
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
ditto "$src" "$app"
install -m 755 tools/orbit "$cli"
codesign --verify --strict "$app"

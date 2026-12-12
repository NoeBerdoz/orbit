#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
dev="$(xcode-select -p)/Library/Developer"
args=()
if [[ -d "$dev/Frameworks/Testing.framework" ]]; then
    args=(-Xswiftc "-F$dev/Frameworks" -Xlinker -rpath -Xlinker "$dev/Frameworks" -Xlinker -rpath -Xlinker "$dev/usr/lib")
fi
swift test --disable-sandbox "${args[@]}"

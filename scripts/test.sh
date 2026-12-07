#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFT_MODULECACHE_PATH="$PWD/.build/module-cache"
# SwiftTerm can render without Metal when the optional Xcode toolchain is absent.
if [[ -z "${(M)@:#--build-system*}" ]] && ! xcrun metal --version >/dev/null 2>&1; then
    set -- --build-system native "$@"
fi
swift test --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security "$@"

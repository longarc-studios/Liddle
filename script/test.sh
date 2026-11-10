#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_BUILD_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/LidSession-tests.XXXXXX")"
trap '/bin/rm -rf "$TEST_BUILD_DIR"' EXIT
cd "$ROOT_DIR"
export CLANG_MODULE_CACHE_PATH="$TEST_BUILD_DIR/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$TEST_BUILD_DIR/ModuleCache"
# The installed Swift 6.4 backend omits its testing macro plugin on some fresh
# builds. Load the compiler's own bundled plugin explicitly.
SWIFT_COMPILER="$(xcrun --find swiftc)"
TEST_MACROS="$(dirname "$SWIFT_COMPILER")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
TEST_FLAGS=()
if [ -f "$TEST_MACROS" ]; then
  TEST_FLAGS=(-Xswiftc -load-plugin-library -Xswiftc "$TEST_MACROS")
fi
swift test --disable-sandbox --scratch-path "$TEST_BUILD_DIR" "${TEST_FLAGS[@]}" "$@"

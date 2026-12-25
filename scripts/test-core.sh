#!/bin/sh
# Test the shared engine without the Mac sources, model packages or an existing build cache.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src/desktop" "$work/tests"
cp Package.swift "$work/"
cp -R src/desktop/bridge "$work/src/desktop/"
cp -R src/core "$work/src/"
cp -R tests/core "$work/tests/"
cd "$work"
export NOTCHSCRIBE_CORE_ONLY=1
# Check actual imports, including scoped imports, even on a host that has Apple SDKs.
imports() {
    find "$1" -type f -name '*.swift' -exec swiftc -frontend -emit-imported-modules {} +
}
imports src/core/engine > core-imports
if grep -Ev '^(Foundation|FoundationNetworking|Swift)$' core-imports; then
    echo "Unexpected dependency in EngineCore" >&2
    exit 1
fi
imports src/core/application > app-imports
if grep -Ev '^(EngineCore|Foundation|FoundationNetworking|Swift)$' app-imports; then
    echo "Unexpected dependency in ApplicationCore" >&2
    exit 1
fi
imports tests/core > test-imports
if grep -Ev '^(ApplicationCore|EngineCore|Foundation|FoundationNetworking|Swift|Testing)$' test-imports; then
    echo "Put platform-specific tests in tests/macos" >&2
    exit 1
fi
swift run engine-tests "$@"

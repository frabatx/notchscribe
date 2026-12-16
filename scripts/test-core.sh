#!/bin/sh
# Test the shared engine without the Mac sources, model packages or an existing build cache.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources" "$work/Tests/EngineTests/Mac"
cp Package.swift "$work/"
cp -R Sources/EngineCore Sources/ApplicationCore "$work/Sources/"
cp Tests/EngineTests/*.swift "$work/Tests/EngineTests/"
cd "$work"
export NOTCHSCRIBE_CORE_ONLY=1
# Check actual imports, including scoped imports, even on a host that has Apple SDKs.
swiftc -frontend -emit-imported-modules Sources/EngineCore/*.swift > core-imports
if grep -Ev '^(Foundation|FoundationNetworking|Swift)$' core-imports; then
    echo "Unexpected dependency in EngineCore" >&2
    exit 1
fi
swiftc -frontend -emit-imported-modules Sources/ApplicationCore/*.swift > app-imports
if grep -Ev '^(EngineCore|Foundation|FoundationNetworking|Swift)$' app-imports; then
    echo "Unexpected dependency in ApplicationCore" >&2
    exit 1
fi
swiftc -frontend -emit-imported-modules Tests/EngineTests/*.swift > test-imports
if grep -Ev '^(ApplicationCore|EngineCore|Foundation|FoundationNetworking|Swift|Testing)$' test-imports; then
    echo "Put platform-specific tests in Tests/EngineTests/Mac" >&2
    exit 1
fi
swift run engine-tests "$@"

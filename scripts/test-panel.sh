#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -package-name paneltest src/macos/engine/system/OutsideClickMonitor.swift tests/desktop/OutsideClickTests.swift -o .build/test-panel
.build/test-panel

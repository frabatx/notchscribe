#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc src/macos/app/panel/OutsideClickMonitor.swift tests/desktop/OutsideClickTests.swift -o .build/test-panel
.build/test-panel

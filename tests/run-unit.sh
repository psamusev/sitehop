#!/bin/bash
# Runs the unit tests in tests/unit with Swift Testing. With only the Command Line Tools, plain `swift test` fails
# with "plugin for module 'TestingMacros' not found" unless the plugin folder is named; full Xcode needs no flag.
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd)
cd "$project"
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
flags=()
if [[ -d "$plugins" ]]; then flags=(-Xswiftc -plugin-path -Xswiftc "$plugins"); fi
swift test ${flags[@]+"${flags[@]}"} "$@"

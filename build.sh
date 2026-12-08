#!/bin/bash
set -euo pipefail

project=$(cd "$(dirname "$0")" && pwd)
app="$project/bin/SiteHop.app"
temporary=$(mktemp -d "${TMPDIR:-/tmp}/sitehop-build.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
build_app="$temporary/SiteHop.app"
mkdir -p "$build_app/Contents/MacOS" "$build_app/Contents/Resources/gluetun" "$project/bin"

# Apple silicon, runnable from macOS 13 (Swift Regex needs it).
# UNIVERSAL=1 adds an Intel slice for Intel Macs on macOS 13–26. On Apple silicon it only runs through Rosetta,
# which macOS 28 drops, so it is off by default.
# DEBUG=1 builds without optimization and with debug symbols (bin/SiteHop.app.dSYM), for the debugger.
minimum_macos=13.0
architectures=(arm64)
if [[ "${UNIVERSAL:-0}" == 1 ]]; then architectures+=(x86_64); fi
optimization=(-O)
if [[ "${DEBUG:-0}" == 1 ]]; then optimization=(-Onone -g); fi
for arch in "${architectures[@]}"; do
    swiftc -swift-version 5 -enable-bare-slash-regex "${optimization[@]}" -target "$arch-apple-macos$minimum_macos" \
        -module-cache-path "$temporary/SwiftCache-$arch" \
        -o "$temporary/SiteHop-$arch" "$project"/src/SiteHop/*.swift
done
lipo -create -output "$build_app/Contents/MacOS/SiteHop" "${architectures[@]/#/$temporary/SiteHop-}"
cp "$project/src/Info.plist" "$build_app/Contents/Info.plist"
cp "$project/src/AppIcon.icns" "$build_app/Contents/Resources/AppIcon.icns"
cp "$project/gluetun/compose.yaml" "$build_app/Contents/Resources/gluetun/compose.yaml"
if [[ "${DEBUG:-0}" == 1 ]]; then
    # With -g, swiftc writes the debug symbols next to its output before removing its object files.
    if [[ ${#architectures[@]} == 1 ]]; then
        cp -R "$temporary/SiteHop-${architectures[0]}.dSYM" "$temporary/SiteHop.app.dSYM"
    else
        echo "DEBUG=1 keeps debug symbols only for a single-architecture build." >&2
    fi
fi
codesign --force --sign - "$build_app"
codesign --verify --strict "$build_app"
rm -rf "$app" "$app.dSYM"
ditto "$build_app" "$app"
# The debugger finds SiteHop.app.dSYM next to SiteHop.app.
if [[ -d "$temporary/SiteHop.app.dSYM" ]]; then ditto "$temporary/SiteHop.app.dSYM" "$app.dSYM"; fi

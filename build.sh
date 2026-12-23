#!/bin/bash
set -euo pipefail

project=$(cd "$(dirname "$0")" && pwd)
app="$project/bin/SiteHop.app"
temporary=$(mktemp -d "${TMPDIR:-/tmp}/sitehop-build.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
build_app="$temporary/SiteHop.app"
mkdir -p "$build_app/Contents/MacOS" "$build_app/Contents/Resources/gluetun" "$project/bin"

# Runnable from macOS 15, the oldest macOS that still gets security updates (Swift Regex alone needs 13). For Apple silicon by default; ARCH=x86_64 builds the Intel app.
# Releases publish one of each.
# DEBUG=1 builds without optimization and with debug symbols (bin/SiteHop.app.dSYM), for the debugger.
minimum_macos=15.0
case "${ARCH:-arm64}" in
    arm64|x86_64) architectures=("${ARCH:-arm64}") ;;
    *) echo "ARCH must be arm64 or x86_64." >&2; exit 1 ;;
esac
optimization=(-O)
if [[ "${DEBUG:-0}" == 1 ]]; then optimization=(-Onone -g); fi
for arch in "${architectures[@]}"; do
    swiftc -swift-version 6 "${optimization[@]}" -target "$arch-apple-macos$minimum_macos" \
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

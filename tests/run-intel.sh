#!/bin/bash
# Runs the end-to-end tests against an Intel bin/SiteHop.app (ARCH=x86_64 ./build.sh), through Rosetta.
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd)
app_exe="$project/bin/SiteHop.app/Contents/MacOS/SiteHop"
if ! lipo -archs "$app_exe" | grep -qw x86_64; then
    echo "bin/SiteHop.app isn't an Intel build; build it with ARCH=x86_64 ./build.sh." >&2; exit 1
fi
if ! arch -x86_64 /usr/bin/true 2>/dev/null; then
    echo "Rosetta isn't installed, so the Intel slice can't run here." >&2; exit 1
fi
wrapper=$(mktemp -d "${TMPDIR:-/tmp}/sitehop-intel.XXXXXX")
trap 'rm -rf "$wrapper"' EXIT
printf '#!/bin/sh\nexec arch -x86_64 "%s" "$@"\n' "$app_exe" > "$wrapper/SiteHop"
chmod +x "$wrapper/SiteHop"
SITEHOP_BIN="$wrapper/SiteHop" SITEHOP_APP="$project/bin/SiteHop.app" node --test "$project"/tests/e2e/*.test.js

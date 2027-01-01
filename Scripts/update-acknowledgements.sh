#!/bin/bash
# Collects the licenses of everything the app links into Resources/Acknowledgements.txt.
# Run it after Scripts/build.sh whenever a package was added or updated.
set -euo pipefail
cd "$(dirname "$0")/.."

packages=build/SourcePackages/checkouts
out=Resources/Acknowledgements.txt
[[ -d $packages ]] || { echo "Run Scripts/build.sh first." >&2; exit 1; }

{
  echo "SiliconSpeech is built with the following open source software."
  # zstd offers two licenses. This app uses it under the BSD license in LICENSE, not COPYING.
  find "$packages" -mindepth 2 -type f \( -name 'LICENSE*' -o -name 'NOTICE*' \) \
    -not -ipath '*/tests/*' -not -ipath '*/examples/*' | LC_ALL=C sort | while read -r file; do
    name=$(basename "$(dirname "$file")")
    printf '\n\n%s\n%s (%s)\n%s\n\n' "$(printf '=%.0s' {1..72})" "$name" "$(basename "$file")" "$(printf '=%.0s' {1..72})"
    tr -d '\r' < "$file"
  done
} > "$out"
echo "Wrote $out"

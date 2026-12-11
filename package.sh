#!/usr/bin/env bash
# package.sh — build the viewer as one bundled package (experiment 0290, 0348): viewer.wisp, its
# page (page.wisp), the field library it uses (vendor/field/peer.wisp, paths.wisp) and
# package-start.wisp, built into the Wisp actor with `theater-repl bundle --manifest
# package/field-viewer.toml`, so the package imports only the interfaces that manifest grants and
# evaluates nothing sent to it. The package carries that theater-repl's own interpreter: the
# release is built with the one WISP names (flake.nix); the bytes depend only on it and the
# sources. Writes dist/field-viewer.wasm.
#   ./package.sh [OUT]    (THEATER_REPL: the theater-repl to build with; binaryen's wasm-merge on PATH)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); TR=${THEATER_REPL:-theater-repl}
out=$(mkdir -p "${1:-$here/dist}" && cd "${1:-$here/dist}" && pwd)
cd "$here"
"$TR" bundle --manifest package/field-viewer.toml "$out/field-viewer" . \
  package-start.wisp viewer.wisp page.wisp vendor/field/peer.wisp vendor/field/paths.wisp >/dev/null
rm -f "$out/field-viewer.wisp"
echo "$out/field-viewer.wasm"

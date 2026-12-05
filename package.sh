#!/usr/bin/env bash
# package.sh — build the viewer as one bundled package (experiment 0290): viewer.wisp, the field
# library it uses (vendor/field/peer.wisp, paths.wisp) and package-start.wisp, built into the Wisp
# actor with `theater-repl bundle` (wisp v0.1.58+). The package carries that theater-repl's own
# interpreter. Writes dist/field-viewer.wasm (and dist/field-viewer.wisp, the generated source);
# viewer-package.toml.in is its manifest.
#   ./package.sh          (THEATER_REPL: the theater-repl to build with)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); TR=${THEATER_REPL:-theater-repl}
mkdir -p "$here/dist"
"$TR" bundle "$here/dist/field-viewer" "$here" \
  package-start.wisp viewer.wisp vendor/field/peer.wisp vendor/field/paths.wisp
sha256sum "$here/dist/field-viewer.wasm"

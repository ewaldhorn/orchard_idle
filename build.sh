#!/usr/bin/env bash
# Compile the Odin WebAssembly binary and stage web assets into docs/.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

echo "Cleaning docs/"
rm -rf docs && mkdir -p docs

echo "Compiling Odin to WASM"
odin build src/game \
  -out:docs/odin_idle.wasm \
  -target:js_wasm32 -no-entry-point -o:speed -vet

  cp web/bridge.js docs/bridge.js
  cp web/index.css docs/index.css
  cp web/index.html docs/index.html

echo "Done: docs/ contains $(ls docs | tr '\n' ' ')"

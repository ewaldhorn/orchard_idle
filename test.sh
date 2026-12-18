#!/usr/bin/env bash
# Run the native simulation unit test suite without needing the browser.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

odin test src/sim -vet "$@"

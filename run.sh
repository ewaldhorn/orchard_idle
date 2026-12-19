#!/usr/bin/env bash
# Build docs/ and serve it locally on http://localhost:9900.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

./build.sh

echo "Serving http://localhost:9900"
if command -v http-server >/dev/null 2>&1; then
  http-server docs -p 9900 -c-1 -o
else
  python3 -m http.server 9900 --directory docs
fi

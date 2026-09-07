#!/usr/bin/env bash
#
# Serves the local prototype at http://localhost:3000/local-demo/
#
# The page fetches the sample data from /data, so it has to be served over HTTP;
# opening index.html directly with file:// is blocked by the browser.
#
# Usage: ./scripts/serve-local-demo.sh [port]

set -euo pipefail

PORT="${1:-3000}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "Serving ${ROOT} on port ${PORT}"
echo
echo "    http://localhost:${PORT}/local-demo/"
echo
echo "Press Ctrl+C to stop."

cd "${ROOT}"
python3 -m http.server "${PORT}" --bind 127.0.0.1

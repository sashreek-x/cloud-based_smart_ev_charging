#!/usr/bin/env bash
#
# Runs the Apex test suite against the default org and reports code coverage.

set -euo pipefail

sf apex run test \
    --code-coverage \
    --result-format human \
    --wait 20 \
    "$@"

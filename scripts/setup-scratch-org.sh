#!/usr/bin/env bash
#
# Spins up a complete demo org from nothing: scratch org, metadata, permissions,
# sample stations and slots. Safe to re-run; it deletes and recreates the alias.
#
# Usage: ./scripts/setup-scratch-org.sh [alias] [days]

set -euo pipefail

ALIAS="${1:-ev-charging}"
DURATION="${2:-7}"

echo "==> Deleting any existing scratch org aliased '${ALIAS}'"
sf org delete scratch --target-org "${ALIAS}" --no-prompt 2>/dev/null || true

echo "==> Creating scratch org '${ALIAS}' for ${DURATION} days"
sf org create scratch \
    --definition-file config/project-scratch-def.json \
    --alias "${ALIAS}" \
    --duration-days "${DURATION}" \
    --set-default

echo "==> Deploying metadata"
sf project deploy start --target-org "${ALIAS}"

echo "==> Assigning permission sets"
sf org assign permset --name EV_Station_Admin --target-org "${ALIAS}"
sf org assign permset --name EV_Driver --target-org "${ALIAS}"

echo "==> Loading sample stations and slots"
sf data import tree --plan data/ev-charging-plan.json --target-org "${ALIAS}"

echo "==> Running Apex tests"
sf apex run test --target-org "${ALIAS}" --code-coverage --result-format human --wait 20

echo
echo "Done. Opening the EV Charging Management app."
sf org open --target-org "${ALIAS}" --path "lightning/app/EV_Charging_Management"

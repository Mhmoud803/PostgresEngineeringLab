#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
(( $# == 0 )) || fail "Usage: scripts/reset.sh"

echo "Checking the lab before clearing synthetic fixtures..."
lab_psql < sql/reset.sql
echo "All four fixture tables are empty."

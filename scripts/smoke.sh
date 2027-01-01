#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
(( $# == 0 )) || fail "Usage: scripts/smoke.sh"

./scripts/start.sh
./scripts/seed.sh small
./tests/statements.sh

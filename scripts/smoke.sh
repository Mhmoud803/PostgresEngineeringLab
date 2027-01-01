#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
(( $# == 0 )) || fail "Usage: scripts/smoke.sh"

./scripts/start.sh
lab_psql < sql/small-fixture.sql
./tests/statements.sh

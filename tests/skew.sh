#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"

lab_psql < tests/skew.sql
# Read the production query's IDs in server order, including any extra rows.
actual=$(lab_psql -At -v account_id=1 < sql/latest-50.sql | cut -d '|' -f 1)
expected=$(lab_psql -Atc 'SELECT generate_series(1000000, 999755, -5)')
[[ $actual == "$expected" ]] || fail "Account 1 expected the largest 50 tied IDs, got $actual"
echo "PASS account 1 returned 1000000 down to 999755 in steps of five"

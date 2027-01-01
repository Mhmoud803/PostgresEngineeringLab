#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"

# A different amount seed preserves counts, dates, IDs and ownership. Only
# the full-row check should reject it. Keep the checked-in generator intact.
sed 's/seed CONSTANT INTEGER := 42;/seed CONSTANT INTEGER := 43;/' sql/generate-history.sql |
    lab_psql -v mode=full
status=0
output=$(./scripts/validate-history.sh 2>&1) || status=$?
echo "Changed amount seed exit=$status"
(( status != 0 )) || fail "Changed seed passed validation"
[[ $output == *'Statement fingerprint mismatch'* ]] || fail "Unexpected failure: $output"
echo "PASS statement fingerprint mismatch detected"

# Each validation checks both SHA-256 values against the same fixed references.
# Compare the full distribution as well, including the zero-entry account.
for run in 1 2; do
    ./scripts/seed.sh full
    summary=$(./scripts/validate-history.sh)
    [[ $summary == "$(cat results/distribution.csv)" ]] || fail "Unexpected distribution: $summary"
    if (( run == 1 )); then
        first=$summary
    else
        [[ $first == "$summary" ]] || fail "Full distributions differ"
    fi
    echo "PASS full rebuild $run"
done
echo "$summary"

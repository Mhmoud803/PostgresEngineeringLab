#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"

# Keep Compose progress off the transcript. Capture each process's own status.
for run in 1 2; do
    status=0
    output=$(./scripts/smoke.sh) || status=$?
    echo "Setup, seed and statements run $run exit=$status"
    (( status == 0 )) || fail "$output"
    ids=$(grep -E '^(account=|Layout )' <<< "$output")
    echo "$ids"
    if (( run == 1 )); then
        first=$ids
    else
        [[ $first == "$ids" ]] || fail "Ordered results differ across runs"
    fi
done

status=0
output=$(./tests/statements.sh --wrong-limit 2>&1) || status=$?
echo "Negative control LIMIT 49 exit=$status"
echo "$output"
(( status != 0 )) || fail "Wrong limit passed"
[[ $output == *"account=1 count=49 "* && $output == *"Statement mismatch for account 1."* ]] ||
    fail "Wrong failure for the negative control"

./tests/statements.sh
echo "Restored LIMIT 50 exit=0"

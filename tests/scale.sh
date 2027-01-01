#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"

check_size() {
    local actual
    ./scripts/seed.sh "$1"
    actual=$(lab_psql -Atc 'SELECT (SELECT count(*) FROM public.accounts),
                                   (SELECT count(*) FROM public.statement_entries)')
    [[ $actual == "$2|$3" ]] || fail "$1 expected $2 accounts and $3 entries, got $actual"
    echo "PASS $1 accounts=$2 entries=$3"
}

check_size dev 100 10000
check_size full 10000 1000000
./tests/skew.sh
check_size small 3 57
./tests/statements.sh

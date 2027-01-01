#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"

# Preserve the server's row order. Count even unexpected rows beyond the limit.
statement_ids() {
    local account=$1 layout=$2
    {
        if [[ $layout == reordered ]]; then
            # Hold the guarded seed's locks until the entire test rolls back.
            echo 'BEGIN;'
            cat sql/small-fixture.sql || exit 1
            cat <<'SQL'
CREATE TEMP TABLE saved AS TABLE public.statement_entries;
TRUNCATE ONLY public.statement_entries;
INSERT INTO public.statement_entries SELECT * FROM saved ORDER BY entry_id;
SQL
        fi
        cat sql/latest-50.sql || exit 1
        if [[ $layout == reordered ]]; then echo 'ROLLBACK;'; fi
    } | lab_psql -At -v "account_id=$account" | awk -F '|' -v account="$account" '
        NF != 3 { exit 1 }
        { ids = ids (NR == 1 ? "" : ",") $1 }
        END { printf "account=%s count=%d ids=%s\n", account, NR, ids }
    '
}

for layout in original reordered; do
    echo "Layout $layout"
    for account in 1 2 3 99999; do
        actual=$(statement_ids "$account" "$layout")
        echo "$actual"
        expected=$(grep "^account=$account " tests/expected-statements.txt)
        [[ "$actual" == "$expected" ]] || fail "Statement mismatch for account $account. Expected $expected"
    done
done

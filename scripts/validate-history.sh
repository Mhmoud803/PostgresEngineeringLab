#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

# Mount the tests read-only so psql resolves the relative include. Keep
# stdout exclusively for the distribution CSV, with diagnostics on stderr.
compose run --rm --no-deps -T -v "$root/tests:/lab/tests:ro" postgres sh -eu -c '
    exec env -i PATH="$PATH" PGPASSWORD="$POSTGRES_PASSWORD" psql -X -w -q \
        -v ON_ERROR_STOP=1 -h postgres -U "$POSTGRES_USER" -d postgres_lab \
        -f /lab/tests/validate-history.sql
'

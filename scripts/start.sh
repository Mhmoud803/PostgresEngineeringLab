#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

case "${1:-}" in
    ""|--adopt|--init-empty) ;;
    *) fail "Usage: scripts/start.sh [--adopt|--init-empty]" ;;
esac
(( $# <= 1 )) || fail "Pass at most one startup option."

# An empty database on an old volume may be unrelated or damaged.
# Only a new project volume qualifies for automatic initialization.
mode=${1:-validate}
volume="${project}_postgres_data"
existing=$(docker volume ls --quiet --filter "name=^$volume$")
if [[ -z "$existing" ]]; then
    [[ "$mode" != --adopt ]] || fail "No existing lab volume to adopt."
    mode=--init-empty
fi

echo "Starting PostgreSQL lab and waiting for the health check..."
compose up -d --wait --wait-timeout 60 postgres

echo "Checking database connection and schema..."
initialize=false
if [[ "$mode" != validate ]]; then
    initialize=true
fi
{
    cat <<'SQL'
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL lock_timeout = '10s';
SELECT 1 AS connected \gset
DO $$
BEGIN
    IF current_database() <> 'postgres_lab' THEN
        RAISE EXCEPTION 'Expected postgres_lab, connected to %', current_database();
    END IF;
    IF current_setting('server_version_num')::int / 10000 <> 18 THEN
        RAISE EXCEPTION 'Expected PostgreSQL 18';
    END IF;
END;
$$;
SQL
    if [[ "$mode" == --init-empty ]]; then
        cat <<'SQL'
DO $$
BEGIN
    IF EXISTS (SELECT FROM pg_namespace WHERE nspname !~ '^pg_'
               AND nspname NOT IN ('public', 'information_schema'))
       OR EXISTS (SELECT FROM pg_class WHERE relnamespace = 'public'::regnamespace)
       OR EXISTS (SELECT FROM pg_proc WHERE pronamespace = 'public'::regnamespace)
       OR EXISTS (SELECT FROM pg_type WHERE typnamespace = 'public'::regnamespace) THEN
        RAISE EXCEPTION 'Initialization requires an empty lab database';
    END IF;
END;
$$;
-- schema.sql uses unqualified CREATE TABLE statements. The empty public
-- schema is the creation target, with pg_catalog implicitly searched first.
SET LOCAL search_path = public, pg_temp;
SQL
        cat sql/schema.sql || exit 1
        echo 'SET LOCAL search_path = pg_catalog, pg_temp;'
    fi
    cat sql/lab-metadata.sql || exit 1
    echo 'COMMIT;'
} | lab_psql -v "initialize=$initialize"

echo "PostgreSQL lab is ready."

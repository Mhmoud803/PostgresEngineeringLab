#!/usr/bin/env bash
set -euo pipefail

# Never inherit the developer's Compose project. Refuse to reuse any storage.
test_project="pg02_test_${BASHPID}_${RANDOM}_${RANDOM}"
export COMPOSE_PROJECT_NAME="$test_project"
# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"
[[ "$project" == "$test_project" ]] || fail "Unexpected Compose project."
volume="${test_project}_postgres_data"
existing=$(docker volume ls -q --filter "name=^$volume$")
[[ -z "$existing" ]] || fail "Test volume already exists."
echo "Isolated test project: $test_project"

cleanup() {
    compose down
    # Remove only the volume created for this run, after verifying ownership.
    if [[ "$(docker volume inspect -f '{{index .Labels "com.docker.compose.project"}}' "$volume")" == "$test_project" ]]; then
        docker volume rm "$volume"
    fi
}
trap cleanup EXIT

pass() { echo "PASS $*"; }

expect_failure() {
    local expected=$1 output
    shift
    if output=$("$@" 2>&1); then
        fail "Unexpected success from $*"
    fi
    [[ "$output" == *"$expected"* ]] || fail "Expected '$expected' from $*, got: $output"
}

query() { lab_psql -At -c "$1"; }

seed() {
    lab_psql <<'SQL'
INSERT INTO public.accounts VALUES (1, 'Sentinel'), (2, 'Second');
INSERT INTO public.statement_entries VALUES
    (10, 1, '2026-01-01 00:00+00', 500), (11, 1, '2026-01-01 00:00+00', -300);
INSERT INTO public.balance_test VALUES (1, 200);
INSERT INTO public.debit_attempts VALUES ('sentinel', 1, 300, 'approved');
SQL
}

fixtures() {
    lab_psql -At <<'SQL'
SELECT a FROM public.accounts AS a ORDER BY account_id;
SELECT e FROM public.statement_entries AS e ORDER BY entry_id;
SELECT b FROM public.balance_test AS b ORDER BY account_id;
SELECT d FROM public.debit_attempts AS d ORDER BY request_id;
SQL
}

schema() {
    # pg_dump adds random psql restriction keys. Compare all actual DDL.
    compose exec -T postgres sh -eu -c '
        exec env -i PATH="$PATH" pg_dump -s -w -h /var/run/postgresql -U "$POSTGRES_USER" -d postgres_lab
    ' | sed '/^\\/d'
}

marker() { query 'SELECT tableoid, marker FROM public.lab_metadata'; }

constraints() {
    local log
    log=$(lab_psql < tests/constraints.sql 2>&1) || fail "$log"
    [[ "$log" == *'All 31 constraint tests passed.'* ]] || fail "Missing constraint summary."
}

# Exercise path resolution outside the checkout.
(cd / && "$root/scripts/start.sh")
pass "T01 Fresh startup"
seed
lab_psql -c "CREATE TABLE public.unrelated (note text); INSERT INTO public.unrelated VALUES ('keep me');"
before=$(fixtures)
definition=$(schema)
metadata=$(marker)
constraints
./scripts/start.sh
pass "T02 Second startup"
./scripts/start.sh
pass "T03 Third startup"
[[ -n "$before" && "$(fixtures)" == "$before" && "$(schema)" == "$definition" && "$(marker)" == "$metadata" ]] ||
    fail "Startup changed existing data, schema or metadata."
pass "T04 Repeated startup preserves data and schema"
[[ "$(query 'SELECT 1')" == 1 ]] || fail "Connectivity check failed."
pass "T05 SELECT 1"
[[ "$(query "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'
    AND tablename IN ('accounts','statement_entries','balance_test','debit_attempts')")" == 4 ]] ||
    fail "Missing fixture tables."
pass "T06 All fixture tables exist"
# The constraint suite checks each rule's behavior as well as constraint names.
[[ "$(query "SELECT count(*) FILTER (WHERE contype = 'p'),
                   count(*) FILTER (WHERE contype = 'f'),
                   count(*) FILTER (WHERE contype = 'n'),
                   count(*) FILTER (WHERE contype = 'c')
    FROM pg_constraint
    WHERE conrelid IN ('public.accounts'::regclass, 'public.statement_entries'::regclass,
                       'public.balance_test'::regclass, 'public.debit_attempts'::regclass)
      AND convalidated AND conenforced")" == '4|2|12|4' ]] || fail "Unexpected constraints."
pass "T07 Primary keys, foreign keys, NOT NULL and CHECK constraints"
[[ "$(query 'SELECT marker FROM public.lab_metadata')" == POSTGRES_ENGINEERING_LAB ]] || fail "Invalid marker."
pass "T08 Valid marker"
(cd / && "$root/scripts/reset.sh")
pass "T09 Guarded reset"
empty=$(fixtures)
[[ -z "$empty" ]] || fail "Fixtures remain."
pass "T10 Empty fixtures"
[[ "$(schema)" == "$definition" ]] || fail "Reset changed the schema."
pass "T11 Definitions, indexes and constraints preserved"
[[ "$(marker)" == "$metadata" ]] || fail "Reset changed metadata."
pass "T12 Metadata preserved"
constraints
./scripts/reset.sh
pass "T13 Repeated reset"

# Simulate a stale container targeting another database on the disposable
# server. Give it valid tables, marker and data so only the name guard fails.
seed
compose -f - up -d --wait --wait-timeout 60 postgres <<'YAML'
services:
  postgres:
    environment:
      POSTGRES_DB: postgres
YAML
[[ "$(query 'SELECT current_database()')" == postgres ]] || fail "Mismatch setup failed."
lab_psql < sql/schema.sql
lab_psql -c "CREATE TABLE public.lab_metadata (marker text);
             INSERT INTO public.lab_metadata VALUES ('POSTGRES_ENGINEERING_LAB');"
seed
expect_failure 'Expected postgres_lab, connected to postgres' ./scripts/reset.sh
[[ "$(fixtures)" == "$before" ]] || fail "Wrong database was modified."
pass "T14 Wrong database rejected with all rows intact"
./scripts/start.sh

# Simulate an existing Issue #3 schema. Only explicit adoption may mark it.
lab_psql -c 'ALTER TABLE public.lab_metadata RENAME TO saved_metadata'
expect_failure 'Missing lab marker' ./scripts/reset.sh
expect_failure 'Missing lab marker' ./scripts/start.sh
expect_failure 'requires an empty lab database' ./scripts/start.sh --init-empty
[[ "$(fixtures)" == "$before" ]] || fail "Missing marker guard changed data."
pass "T15 Missing marker rejected"
./scripts/start.sh --adopt
[[ "$(fixtures)" == "$before" ]] || fail "Adoption changed data."
lab_psql -c "ALTER TABLE public.lab_metadata RENAME TO adopted_metadata;
             CREATE TABLE public.lab_metadata (marker text);
             INSERT INTO public.lab_metadata VALUES ('wrong');"
expect_failure 'exactly one valid lab marker' ./scripts/reset.sh
expect_failure 'exactly one valid lab marker' ./scripts/start.sh
[[ "$(fixtures)" == "$before" ]] || fail "Invalid marker guard changed data."
lab_psql -c "UPDATE public.lab_metadata SET marker = 'POSTGRES_ENGINEERING_LAB';
             INSERT INTO public.lab_metadata SELECT * FROM public.lab_metadata;"
expect_failure 'exactly one valid lab marker' ./scripts/reset.sh
pass "T16 Invalid and ambiguous markers rejected"
[[ "$(fixtures)" == "$before" ]] || fail "Rejected reset changed data."
pass "T17 All sentinel rows preserved"
[[ "$(query 'SELECT note FROM public.unrelated')" == 'keep me' ]] || fail "Unrelated data changed."
pass "T18 Unrelated table preserved"

lab_psql -c 'ALTER TABLE public.lab_metadata RENAME TO invalid_metadata;
             ALTER TABLE public.saved_metadata RENAME TO lab_metadata;
             ALTER TABLE public.accounts RENAME TO missing_accounts;'
expect_failure 'Missing or incompatible public.accounts' ./scripts/start.sh
expect_failure 'public.accounts' ./scripts/reset.sh
lab_psql -c 'ALTER TABLE public.missing_accounts RENAME TO accounts'
lab_psql <<'SQL'
ALTER TABLE public.balance_test RENAME CONSTRAINT balance_test_balance_minor_nonnegative TO original_check;
ALTER TABLE public.balance_test ADD CONSTRAINT balance_test_balance_minor_nonnegative CHECK (balance_minor > 0);
SQL
expect_failure 'incompatible constraint balance_test_balance_minor_nonnegative' ./scripts/start.sh
lab_psql <<'SQL'
ALTER TABLE public.balance_test DROP CONSTRAINT balance_test_balance_minor_nonnegative;
ALTER TABLE public.balance_test RENAME CONSTRAINT original_check TO balance_test_balance_minor_nonnegative;
SQL
[[ "$(fixtures)" == "$before" ]] || fail "Incomplete schema guard changed data."
pass "T19 Incomplete schema and changed CHECK rejected"

# An AFTER trigger runs after TRUNCATE has cleared the rows. First throw an
# unexpected error, then reinsert a row to exercise the explicit postcondition.
lab_psql <<'SQL'
CREATE FUNCTION public.interrupt_reset() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'deliberate reset failure';
END;
$$;
CREATE TRIGGER interrupt_reset AFTER TRUNCATE ON public.accounts
    FOR EACH STATEMENT EXECUTE FUNCTION public.interrupt_reset();
SQL
expect_failure 'deliberate reset failure' ./scripts/reset.sh
[[ "$(fixtures)" == "$before" ]] || fail "SQL error did not roll back."
pass "T20 Unexpected SQL error returns nonzero"
lab_psql <<'SQL'
CREATE OR REPLACE FUNCTION public.interrupt_reset() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO public.accounts VALUES (3, 'Repopulated');
    RETURN NULL;
END;
$$;
SQL
expect_failure 'Fixtures remain after reset' ./scripts/reset.sh
[[ "$(fixtures)" == "$before" ]] || fail "Postcondition failure did not roll back."
pass "T21 Failed reset restores all rows"
pass "T22 All 31 constraint tests passed after startup and after reset"

-- Run with psql -X -v ON_ERROR_STOP=1 -f tests/small-fixture.sql after seeding.
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL client_min_messages = NOTICE;
SET LOCAL row_security = off;
SET LOCAL lock_timeout = '10s';

CREATE FUNCTION pg_temp.expect(test_name TEXT, passed BOOLEAN) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    IF passed IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL %', test_name;
    END IF;
    RAISE NOTICE 'PASS %', test_name;
END;
$$;

-- Check the supplied rows before rebuilding so a bad seed cannot repair itself.
DO $$
DECLARE
    counts BIGINT[];
BEGIN
    PERFORM pg_temp.expect('T01 - Exactly three accounts',
        (SELECT count(*) FROM public.accounts) = 3);
    PERFORM pg_temp.expect('T02 - Account IDs are 1, 2 and 3',
        ARRAY(SELECT account_id FROM public.accounts ORDER BY account_id) = ARRAY[1, 2, 3]::BIGINT[]);
    PERFORM pg_temp.expect('T03 - Exactly 57 entries',
        (SELECT count(*) FROM public.statement_entries) = 57);

    -- Check ownership first to distinguish a reassignment from a missing row.
    PERFORM pg_temp.expect('T14 - No orphan entries', NOT EXISTS (
        SELECT FROM public.statement_entries AS e
        LEFT JOIN public.accounts AS a USING (account_id)
        WHERE a.account_id IS NULL
    ));
    PERFORM pg_temp.expect('T15 - Every entry belongs to its expected account', NOT EXISTS (
        SELECT FROM public.statement_entries
        WHERE account_id IS DISTINCT FROM CASE
            WHEN entry_id BETWEEN 1 AND 55 THEN 1
            WHEN entry_id IN (56, 57) THEN 2
        END
    ));

    SELECT ARRAY(
        SELECT count(e.entry_id)
        FROM public.accounts AS a
        LEFT JOIN public.statement_entries AS e USING (account_id)
        GROUP BY a.account_id ORDER BY a.account_id
    ) INTO counts;
    PERFORM pg_temp.expect('T04 - Account 1 has 55 entries', counts[1] = 55);
    PERFORM pg_temp.expect('T05 - Account 2 has two entries', counts[2] = 2);
    PERFORM pg_temp.expect('T06 - Account 3 has no entries', counts[3] = 0);

    PERFORM pg_temp.expect('T07 - Account 1 has IDs 1 through 55',
        ARRAY(SELECT entry_id FROM public.statement_entries WHERE account_id = 1 ORDER BY entry_id)
        = ARRAY(SELECT generate_series(1, 55)::BIGINT));
    PERFORM pg_temp.expect('T08 - Account 1 has one posting timestamp',
        (SELECT count(DISTINCT posted_at) FROM public.statement_entries WHERE account_id = 1) = 1);
    PERFORM pg_temp.expect('T09 - Account 2 has IDs 56 and 57',
        ARRAY(SELECT entry_id FROM public.statement_entries WHERE account_id = 2 ORDER BY entry_id)
        = ARRAY[56, 57]::BIGINT[]);
    PERFORM pg_temp.expect('T10 - Entry 57 is newer than 56',
        (SELECT posted_at FROM public.statement_entries WHERE entry_id = 57) >
        (SELECT posted_at FROM public.statement_entries WHERE entry_id = 56));

    PERFORM pg_temp.expect('T11 - Both active accounts have credits',
        (SELECT count(DISTINCT account_id) FROM public.statement_entries WHERE amount_minor > 0) = 2);
    PERFORM pg_temp.expect('T12 - Both active accounts have debits',
        (SELECT count(DISTINCT account_id) FROM public.statement_entries WHERE amount_minor < 0) = 2);
    PERFORM pg_temp.expect('T13 - No zero amounts',
        NOT EXISTS (SELECT FROM public.statement_entries WHERE amount_minor = 0));
END;
$$;

-- Exercise preservation even when the concurrency tables were empty.
INSERT INTO public.balance_test (account_id, balance_minor)
SELECT -5001, 20000 WHERE NOT EXISTS (SELECT FROM public.balance_test);
INSERT INTO public.debit_attempts (request_id, account_id, amount_minor, outcome)
SELECT 'f03-sentinel', min(account_id), 80000, 'approved'
FROM public.balance_test
HAVING NOT EXISTS (SELECT FROM public.debit_attempts);

-- Ordered arrays of complete rows preserve multiplicity and catch changes in
-- either direction. Include object IDs to detect replacement with identical DDL.
CREATE TEMP VIEW fixture_state AS
SELECT
    ARRAY(SELECT a FROM public.accounts AS a ORDER BY account_id) AS accounts,
    ARRAY(SELECT e FROM public.statement_entries AS e ORDER BY entry_id) AS entries,
    ARRAY(SELECT b FROM public.balance_test AS b ORDER BY account_id) AS balances,
    ARRAY(SELECT d FROM public.debit_attempts AS d ORDER BY request_id) AS attempts,
    ARRAY(SELECT m FROM public.lab_metadata AS m ORDER BY marker) AS metadata,
    ARRAY(
        SELECT ARRAY[oid::TEXT, conname::TEXT, pg_get_constraintdef(oid)]
        FROM pg_constraint WHERE connamespace = 'public'::regnamespace ORDER BY oid
    ) AS constraints,
    ARRAY(
        SELECT ARRAY[oid::TEXT, pg_get_indexdef(oid)]
        FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('i', 'I')
        ORDER BY oid
    ) AS indexes;

CREATE TEMP TABLE before_rebuild AS TABLE pg_temp.fixture_state;
\ir ../sql/small-fixture.sql

DO $$
DECLARE
    prior pg_temp.fixture_state;
    rebuilt pg_temp.fixture_state;
BEGIN
    SELECT * INTO STRICT prior FROM pg_temp.before_rebuild;
    SELECT * INTO STRICT rebuilt FROM pg_temp.fixture_state;
    PERFORM pg_temp.expect('T16 - Identical account rows', prior.accounts = rebuilt.accounts);
    PERFORM pg_temp.expect('T17 - Identical statement rows', prior.entries = rebuilt.entries);
    PERFORM pg_temp.expect('T18 - Concurrency fixtures preserved',
        prior.balances = rebuilt.balances AND prior.attempts = rebuilt.attempts);
    PERFORM pg_temp.expect('T19 - Lab metadata preserved', prior.metadata = rebuilt.metadata);
    PERFORM pg_temp.expect('T20 - Constraints and indexes preserved',
        prior.constraints = rebuilt.constraints AND prior.indexes = rebuilt.indexes);
    RAISE NOTICE 'All 20 small fixture tests passed.';
END;
$$;

-- Undo the test rebuild, sentinels and temporary helpers.
ROLLBACK;

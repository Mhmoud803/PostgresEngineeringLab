-- Run with psql -X -v ON_ERROR_STOP=1 in a disposable database with sql/schema.sql applied.
BEGIN;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL client_min_messages = NOTICE;

-- A primary key prevents a repeated test from counting as two passes.
CREATE TEMP TABLE passed_tests (test_id TEXT PRIMARY KEY);

-- Record the leading Tnn identifier and print the full test name only after success.
CREATE FUNCTION pg_temp.pass(test_name TEXT) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO pg_temp.passed_tests VALUES (split_part(test_name, ' ', 1));
    RAISE NOTICE 'PASS %', test_name;
END;
$$;

-- Compare an expected typed row with a fresh read of the inserted row.
-- ANYELEMENT requires both arguments to have the same type. IS DISTINCT FROM
-- also catches a missing row (a scalar subquery with no result returns NULL).
CREATE FUNCTION pg_temp.expect_row(test_name TEXT, expected ANYELEMENT, actual ANYELEMENT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF actual IS DISTINCT FROM expected THEN
        RAISE EXCEPTION 'FAIL %: expected row %, got %', test_name, expected, actual;
    END IF;
    PERFORM pg_temp.pass(test_name);
END;
$$;

-- Run one invalid INSERT. The expected target is the constraint name, or
-- table.column for SQLSTATE 23502 (NOT NULL). All other errors propagate.
CREATE FUNCTION pg_temp.expect_violation(
    test_name TEXT,
    insert_sql TEXT,
    expected_state TEXT,
    expected_target TEXT
) RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    actual_state TEXT;
    actual_constraint TEXT;
    actual_table TEXT;
    actual_column TEXT;
    actual_target TEXT;
BEGIN
    -- This inner block rolls back the failed INSERT without aborting the suite.
    BEGIN
        EXECUTE insert_sql;
    EXCEPTION
        WHEN unique_violation OR not_null_violation OR foreign_key_violation OR check_violation THEN
            GET STACKED DIAGNOSTICS
                actual_state = RETURNED_SQLSTATE,
                actual_constraint = CONSTRAINT_NAME,
                actual_table = TABLE_NAME,
                actual_column = COLUMN_NAME;

            actual_target := CASE WHEN actual_state = '23502'
                THEN actual_table || '.' || actual_column
                ELSE actual_constraint
            END;

            IF actual_state IS DISTINCT FROM expected_state
               OR actual_target IS DISTINCT FROM expected_target THEN
                RAISE EXCEPTION 'FAIL %: expected SQLSTATE % on %, got SQLSTATE % on %',
                    test_name, expected_state, expected_target, actual_state, actual_target
                    USING ERRCODE = actual_state, DETAIL = SQLERRM;
            END IF;

            PERFORM pg_temp.pass(test_name);
            RETURN;
    END;

    -- Reaching this line means PostgreSQL accepted the invalid row.
    RAISE EXCEPTION 'FAIL %: expected SQLSTATE % on %, got SQLSTATE 00000 (INSERT succeeded)',
        test_name, expected_state, expected_target;
END;
$$;

-- ============================================================
-- Shared fixtures
-- ============================================================
-- Tests depend only on these parents and duplicate keys. Refuse collisions
-- before writing anything, including IDs used only by invalid INSERTs.
DO $$
BEGIN
    IF EXISTS (SELECT FROM accounts WHERE account_id IN (-3001, -3002, -3003, -3098, -3099))
       OR EXISTS (SELECT FROM statement_entries WHERE entry_id BETWEEN -3005 AND -3001)
       OR EXISTS (SELECT FROM balance_test WHERE account_id IN (-3001, -3002, -3003, -3004, -3098, -3099))
       OR EXISTS (SELECT FROM debit_attempts WHERE request_id IN (
           'issue3-fixture', 'issue3-approved', 'issue3-rejected', 'issue3-invalid'
       )) THEN
        RAISE EXCEPTION 'Fixture IDs already in use. Run in a fresh disposable lab database.';
    END IF;
END;
$$;

INSERT INTO accounts (account_id, display_name) VALUES (-3001, 'Mahmoud');
INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor) VALUES
    (-3001, -3001, '2026-01-01 09:00:00+00', 100000),
    (-3002, -3001, '2026-01-01 09:00:00+00', -80000);

-- The same account number in both models makes accidental coupling visible in T31.
INSERT INTO balance_test (account_id, balance_minor) VALUES (-3001, 100000);
INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
VALUES ('issue3-fixture', -3001, 80000, 'approved');

-- Each orphan exists in the other model. T09 and T26 would catch a foreign
-- key pointing at the wrong parent even if the constraint name were correct.
INSERT INTO balance_test (account_id, balance_minor) VALUES (-3099, 100000);
INSERT INTO accounts (account_id, display_name) VALUES (-3098, 'Statement only');

-- ============================================================
-- Accounts
-- ============================================================
DO $$
BEGIN
    INSERT INTO accounts (account_id, display_name) VALUES (-3002, 'Nour');
    PERFORM pg_temp.expect_row(
        'T01 - Valid account accepted',
        ROW(-3002, 'Nour')::accounts,
        (SELECT a FROM accounts AS a WHERE account_id = -3002)
    );

    PERFORM pg_temp.expect_violation(
        'T02 - Duplicate account ID rejected',
        $sql$INSERT INTO accounts (account_id, display_name) VALUES (-3001, 'Alice')$sql$,
        '23505', 'accounts_pkey'
    );

    PERFORM pg_temp.expect_violation(
        'T03 - NULL account ID rejected',
        $sql$INSERT INTO accounts (account_id, display_name) VALUES (NULL, 'Salma')$sql$,
        '23502', 'accounts.account_id'
    );

    PERFORM pg_temp.expect_violation(
        'T04 - NULL display name rejected',
        $sql$INSERT INTO accounts (account_id, display_name) VALUES (-3003, NULL)$sql$,
        '23502', 'accounts.display_name'
    );
END;
$$;

-- ============================================================
-- Statement entries
-- ============================================================
DO $$
BEGIN
    INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
    VALUES (-3003, -3001, '2026-01-02 09:00:00+00', 50000);
    PERFORM pg_temp.expect_row(
        'T05 - Positive credit accepted',
        ROW(-3003, -3001, '2026-01-02 09:00:00+00', 50000)::statement_entries,
        (SELECT e FROM statement_entries AS e WHERE entry_id = -3003)
    );

    INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
    VALUES (-3004, -3001, '2026-01-02 10:00:00+00', -25000);
    PERFORM pg_temp.expect_row(
        'T06 - Negative debit accepted',
        ROW(-3004, -3001, '2026-01-02 10:00:00+00', -25000)::statement_entries,
        (SELECT e FROM statement_entries AS e WHERE entry_id = -3004)
    );

    PERFORM pg_temp.expect_violation(
        'T07 - Zero movement rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3005, -3001, '2026-01-03 09:00:00+00', 0)$sql$,
        '23514', 'statement_entries_amount_minor_nonzero'
    );

    PERFORM pg_temp.expect_violation(
        'T08 - Duplicate entry ID rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3001, -3001, '2026-01-03 09:00:00+00', 100)$sql$,
        '23505', 'statement_entries_pkey'
    );

    PERFORM pg_temp.expect_violation(
        'T09 - Nonexistent statement account rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3005, -3099, '2026-01-03 09:00:00+00', 100)$sql$,
        '23503', 'statement_entries_account_id_fkey'
    );

    PERFORM pg_temp.expect_violation(
        'T10 - NULL posting timestamp rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3005, -3001, NULL, 100)$sql$,
        '23502', 'statement_entries.posted_at'
    );

    PERFORM pg_temp.expect_violation(
        'T11 - NULL movement amount rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3005, -3001, '2026-01-03 09:00:00+00', NULL)$sql$,
        '23502', 'statement_entries.amount_minor'
    );

    PERFORM pg_temp.expect_violation(
        'T12 - NULL statement account ID rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (-3005, NULL, '2026-01-03 09:00:00+00', 100)$sql$,
        '23502', 'statement_entries.account_id'
    );

    PERFORM pg_temp.expect_violation(
        'T13 - NULL entry ID rejected',
        $sql$INSERT INTO statement_entries (entry_id, account_id, posted_at, amount_minor)
             VALUES (NULL, -3001, '2026-01-03 09:00:00+00', 100)$sql$,
        '23502', 'statement_entries.entry_id'
    );
END;
$$;

-- ============================================================
-- Balances
-- ============================================================
DO $$
BEGIN
    INSERT INTO balance_test (account_id, balance_minor) VALUES (-3002, 80000);
    PERFORM pg_temp.expect_row(
        'T14 - Positive balance accepted',
        ROW(-3002, 80000)::balance_test,
        (SELECT b FROM balance_test AS b WHERE account_id = -3002)
    );

    INSERT INTO balance_test (account_id, balance_minor) VALUES (-3003, 0);
    PERFORM pg_temp.expect_row(
        'T15 - Zero balance accepted',
        ROW(-3003, 0)::balance_test,
        (SELECT b FROM balance_test AS b WHERE account_id = -3003)
    );

    PERFORM pg_temp.expect_violation(
        'T16 - Negative balance rejected',
        $sql$INSERT INTO balance_test (account_id, balance_minor) VALUES (-3004, -1)$sql$,
        '23514', 'balance_test_balance_minor_nonnegative'
    );

    PERFORM pg_temp.expect_violation(
        'T17 - NULL balance rejected',
        $sql$INSERT INTO balance_test (account_id, balance_minor) VALUES (-3004, NULL)$sql$,
        '23502', 'balance_test.balance_minor'
    );

    PERFORM pg_temp.expect_violation(
        'T18 - Duplicate balance account ID rejected',
        $sql$INSERT INTO balance_test (account_id, balance_minor) VALUES (-3001, 0)$sql$,
        '23505', 'balance_test_pkey'
    );

    PERFORM pg_temp.expect_violation(
        'T19 - NULL balance account ID rejected',
        $sql$INSERT INTO balance_test (account_id, balance_minor) VALUES (NULL, 100000)$sql$,
        '23502', 'balance_test.account_id'
    );
END;
$$;

-- ============================================================
-- Debit attempts
-- ============================================================
DO $$
BEGIN
    INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
    VALUES ('issue3-approved', -3001, 80000, 'approved');
    PERFORM pg_temp.expect_row(
        'T20 - Approved debit accepted',
        ROW('issue3-approved', -3001, 80000, 'approved')::debit_attempts,
        (SELECT d FROM debit_attempts AS d WHERE request_id = 'issue3-approved')
    );

    INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
    VALUES ('issue3-rejected', -3001, 120000, 'rejected');
    PERFORM pg_temp.expect_row(
        'T21 - Rejected debit accepted',
        ROW('issue3-rejected', -3001, 120000, 'rejected')::debit_attempts,
        (SELECT d FROM debit_attempts AS d WHERE request_id = 'issue3-rejected')
    );

    PERFORM pg_temp.expect_violation(
        'T22 - Duplicate request ID rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-fixture', -3001, 100, 'approved')$sql$,
        '23505', 'debit_attempts_pkey'
    );

    PERFORM pg_temp.expect_violation(
        'T23 - Negative debit amount rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3001, -1, 'approved')$sql$,
        '23514', 'debit_attempts_amount_minor_positive'
    );

    PERFORM pg_temp.expect_violation(
        'T24 - Zero debit amount rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3001, 0, 'approved')$sql$,
        '23514', 'debit_attempts_amount_minor_positive'
    );

    PERFORM pg_temp.expect_violation(
        'T25 - Invalid debit outcome rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3001, 100, 'pending')$sql$,
        '23514', 'debit_attempts_outcome_valid'
    );

    PERFORM pg_temp.expect_violation(
        'T26 - Nonexistent balance account rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3098, 100, 'approved')$sql$,
        '23503', 'debit_attempts_account_id_fkey'
    );

    PERFORM pg_temp.expect_violation(
        'T27 - NULL request ID rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES (NULL, -3001, 100, 'approved')$sql$,
        '23502', 'debit_attempts.request_id'
    );

    PERFORM pg_temp.expect_violation(
        'T28 - NULL debit outcome rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3001, 100, NULL)$sql$,
        '23502', 'debit_attempts.outcome'
    );

    PERFORM pg_temp.expect_violation(
        'T29 - NULL debit amount rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', -3001, NULL, 'approved')$sql$,
        '23502', 'debit_attempts.amount_minor'
    );

    PERFORM pg_temp.expect_violation(
        'T30 - NULL debit account ID rejected',
        $sql$INSERT INTO debit_attempts (request_id, account_id, amount_minor, outcome)
             VALUES ('issue3-invalid', NULL, 100, 'approved')$sql$,
        '23502', 'debit_attempts.account_id'
    );
END;
$$;

-- ============================================================
-- Data independence
-- ============================================================
DO $$
DECLARE
    test_name CONSTANT TEXT := 'T31 - Concurrency reset preserves accounts and statement history';
    accounts_before accounts[];
    entries_before statement_entries[];
    accounts_after accounts[];
    entries_after statement_entries[];
    reset_balance BIGINT;
BEGIN
    -- Ordered arrays of complete rows capture every value, even for tied timestamps.
    accounts_before := ARRAY(SELECT a FROM accounts AS a ORDER BY account_id);
    entries_before := ARRAY(SELECT e FROM statement_entries AS e ORDER BY entry_id);

    -- Reset only the shared synthetic account, removing child rows first.
    DELETE FROM debit_attempts WHERE account_id = -3001;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'FAIL %: expected to remove fixture attempts, removed none', test_name;
    END IF;
    DELETE FROM balance_test WHERE account_id = -3001;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'FAIL %: expected to remove fixture balance, removed none', test_name;
    END IF;
    INSERT INTO balance_test (account_id, balance_minor) VALUES (-3001, 0);

    SELECT balance_minor INTO reset_balance FROM balance_test WHERE account_id = -3001;
    IF reset_balance IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'FAIL %: expected reset balance 0, got %', test_name, reset_balance;
    END IF;
    IF EXISTS (SELECT FROM debit_attempts WHERE account_id = -3001) THEN
        RAISE EXCEPTION 'FAIL %: expected no attempts after reset, found remaining attempts', test_name;
    END IF;

    accounts_after := ARRAY(SELECT a FROM accounts AS a ORDER BY account_id);
    entries_after := ARRAY(SELECT e FROM statement_entries AS e ORDER BY entry_id);
    IF accounts_after IS DISTINCT FROM accounts_before THEN
        RAISE EXCEPTION 'FAIL %: expected accounts %, got %', test_name, accounts_before, accounts_after;
    END IF;
    IF entries_after IS DISTINCT FROM entries_before THEN
        RAISE EXCEPTION 'FAIL %: expected history %, got %', test_name, entries_before, entries_after;
    END IF;

    PERFORM pg_temp.pass(test_name);
END;
$$;

-- Check every required identifier before announcing success.
DO $$
DECLARE
    missing_tests TEXT;
BEGIN
    SELECT string_agg(id, ', ' ORDER BY id) INTO missing_tests
    FROM (
        SELECT 'T' || lpad(n::TEXT, 2, '0') AS id FROM generate_series(1, 31) AS tests(n)
        EXCEPT
        SELECT test_id FROM pg_temp.passed_tests
    ) AS missing;

    IF missing_tests IS NOT NULL THEN
        RAISE EXCEPTION 'FAIL: expected passes for T01-T31, missing %', missing_tests;
    END IF;
    RAISE NOTICE 'All 31 constraint tests passed.';
END;
$$;

-- Undo all fixtures, the reset, the pass records and the helper definitions.
ROLLBACK;
